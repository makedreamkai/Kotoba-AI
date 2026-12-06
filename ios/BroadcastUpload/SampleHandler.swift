import CoreMedia
import Foundation
import Network
import ReplayKit

/// 屏幕直播扩展：只取其他应用播放的声音，转成 16kHz 单声道 16bit PCM 发给主应用。
/// 画面和麦克风的数据直接丢弃。
class SampleHandler: RPBroadcastSampleHandler {
  /// 要和 Runner/SystemAudioReceiver.swift 里的一致。
  private static let port: NWEndpoint.Port = 47831
  /// 主应用来不及收时最多积压这么多（约 5 秒），超出就丢掉，扩展的内存上限很低。
  private static let backlogLimit = 160_000

  private let queue = DispatchQueue(label: "kotoba.broadcast")
  private var connection: NWConnection?
  private var backlog = 0
  private var ended = false
  private var resampler = Resampler(target: 16000)

  override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
    let connection = NWConnection(host: "127.0.0.1", port: Self.port, using: .tcp)
    self.connection = connection
    connection.stateUpdateHandler = { [weak self] state in
      switch state {
      // 回环地址连不上时会停在 waiting：说明主应用没有在等声音
      case .waiting, .failed:
        self?.end("请先在 Kotoba-AI 的「手机声音转写」里点开始采集")
      default:
        break
      }
    }
    watch(connection)
    connection.start(queue: queue)
  }

  override func broadcastFinished() {
    queue.async {
      self.ended = true
      self.connection?.cancel()
      self.connection = nil
    }
  }

  override func processSampleBuffer(
    _ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType
  ) {
    guard sampleBufferType == .audioApp else { return }
    // 缓冲区只在这次回调里有效，先取出数据再换队列
    guard let input = MonoAudio(sampleBuffer) else { return }
    queue.async { [weak self] in
      self?.send(input)
    }
  }

  private func send(_ input: MonoAudio) {
    guard !ended, let connection = connection else { return }
    let data = resampler.convert(input)
    guard !data.isEmpty, backlog + data.count <= Self.backlogLimit else { return }
    backlog += data.count
    connection.send(
      content: data,
      completion: .contentProcessed { [weak self] error in
        guard let self = self else { return }
        self.backlog -= data.count
        if error != nil {
          self.end("Kotoba-AI 已结束采集")
        }
      })
  }

  /// 主应用暂停或结束时会断开连接，跟着结束直播。
  private func watch(_ connection: NWConnection) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 64) {
      [weak self] _, _, isComplete, error in
      if isComplete || error != nil {
        self?.end("Kotoba-AI 已结束采集")
      } else {
        self?.watch(connection)
      }
    }
  }

  private func end(_ reason: String) {
    guard !ended else { return }
    ended = true
    connection?.cancel()
    connection = nil
    finishBroadcastWithError(
      NSError(
        domain: "KotobaBroadcast", code: 1,
        userInfo: [NSLocalizedFailureReasonErrorKey: reason]))
  }
}

/// 一段声音混成单声道后的采样，取值 -1...1。
private struct MonoAudio {
  let rate: Double
  let samples: [Float]

  init?(_ buffer: CMSampleBuffer) {
    guard let description = CMSampleBufferGetFormatDescription(buffer),
      let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
      format.mFormatID == kAudioFormatLinearPCM,
      let block = CMSampleBufferGetDataBuffer(buffer)
    else { return nil }

    let frames = CMSampleBufferGetNumSamples(buffer)
    let channels = Int(format.mChannelsPerFrame)
    let width = Int(format.mBitsPerChannel) / 8
    let stride = Int(format.mBytesPerFrame)
    let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
    let isBigEndian = format.mFormatFlags & kAudioFormatFlagIsBigEndian != 0
    let isPlanar = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
    guard frames > 0, channels > 0, stride >= width,
      isFloat ? width == 4 : width == 2
    else { return nil }

    var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
    guard !bytes.isEmpty,
      CMBlockBufferCopyDataBytes(
        block, atOffset: 0, dataLength: bytes.count, destination: &bytes) == kCMBlockBufferNoErr
    else { return nil }
    // 分声道存放时，一个声道整段排完才是下一个声道
    let needed = frames * stride * (isPlanar ? channels : 1)
    guard bytes.count >= needed else { return nil }

    func value(at offset: Int) -> Float {
      var raw: UInt32 = 0
      for index in 0..<width {
        let shift = (isBigEndian ? width - 1 - index : index) * 8
        raw |= UInt32(bytes[offset + index]) << shift
      }
      if isFloat { return Float(bitPattern: raw) }
      return Float(Int16(bitPattern: UInt16(truncatingIfNeeded: raw))) / 32768
    }

    var mono = [Float](repeating: 0, count: frames)
    for frame in 0..<frames {
      var sum: Float = 0
      for channel in 0..<channels {
        let offset =
          isPlanar
          ? channel * frames * stride + frame * stride
          : frame * stride + channel * width
        sum += value(at: offset)
      }
      mono[frame] = sum / Float(channels)
    }

    rate = format.mSampleRate
    samples = mono
  }
}

/// 降采样：每个输出采样取它覆盖的输入采样的平均值。跨缓冲区保持相位。
private struct Resampler {
  let target: Double
  private var position = 0.0
  private var sum: Float = 0
  private var count = 0

  init(target: Double) {
    self.target = target
  }

  /// 返回小端 16bit PCM。
  mutating func convert(_ input: MonoAudio) -> Data {
    let step = input.rate / target
    guard step > 0 else { return Data() }
    var output = Data()
    output.reserveCapacity(Int(Double(input.samples.count) / step + 1) * 2)
    for sample in input.samples {
      sum += sample
      count += 1
      position += 1
      guard position >= step else { continue }
      let average = sum / Float(count)
      let clamped = Int16(max(-1, min(1, average)) * 32767)
      while position >= step {
        withUnsafeBytes(of: clamped.littleEndian) { output.append(contentsOf: $0) }
        position -= step
      }
      sum = 0
      count = 0
    }
    return output
  }
}
