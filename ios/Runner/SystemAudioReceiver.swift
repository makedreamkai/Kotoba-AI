import AVFoundation
import Flutter
import Network
import ReplayKit
import UIKit

private enum ReceiverError: Error {
  case noExtension
  case noPicker
}

/// 接收屏幕直播扩展传来的手机播放声音（16kHz 单声道 16bit PCM）。主应用不开麦克风。
///
/// 扩展和主应用是两个进程，这里用只监听本机回环地址的 TCP 连接传数据，不需要 App Group。
/// 端口要和 BroadcastUpload/SampleHandler.swift 里的一致。
final class SystemAudioReceiver: NSObject, FlutterStreamHandler {
  private static let port: NWEndpoint.Port = 47831

  private var sink: FlutterEventSink?
  private var listener: NWListener?
  private var connection: NWConnection?
  /// TCP 可能把一个采样拆成两包，多出来的那个字节留到下次
  private var leftover = Data()
  private var silence: AVAudioPlayer?
  private var picker: RPSystemBroadcastPickerView?

  func register(with messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "kotoba/system_audio", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        self?.handle(call, result: result)
      }
    FlutterEventChannel(name: "kotoba/system_audio/data", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      switch call.method {
      case "authorize":
        // 用户在系统面板里开始直播就是授权
        result(true)
      case "start":
        try start(result)
      case "stop":
        stop()
        result(nil)
      case "showPicker":
        try showPicker()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(FlutterError(code: "system_audio", message: "无法采集手机声音", details: "\(error)"))
    }
  }

  private func start(_ result: @escaping FlutterResult) throws {
    stop()
    try keepAlive()

    let parameters = NWParameters.tcp
    parameters.allowLocalEndpointReuse = true
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: Self.port)
    let listener = try NWListener(using: parameters)
    self.listener = listener

    var reply: FlutterResult? = result
    listener.stateUpdateHandler = { [weak self] state in
      switch state {
      case .ready:
        reply?(nil)
        reply = nil
      case .failed(let error):
        self?.stop()
        reply?(FlutterError(code: "system_audio", message: "无法采集手机声音", details: "\(error)"))
        reply = nil
      case .cancelled:
        reply?(FlutterError(code: "system_audio", message: "采集已取消", details: nil))
        reply = nil
      default:
        break
      }
    }
    listener.newConnectionHandler = { [weak self] connection in
      self?.accept(connection)
    }
    // 回调都放在主队列，和 Flutter 通道在同一个线程
    listener.start(queue: .main)
  }

  private func accept(_ incoming: NWConnection) {
    connection?.cancel()
    connection = incoming
    leftover = Data()
    incoming.start(queue: .main)
    receive(from: incoming)
  }

  private func receive(from source: NWConnection) {
    source.receive(minimumIncompleteLength: 1, maximumLength: 32000) {
      [weak self] data, _, isComplete, error in
      guard let self = self, source === self.connection else { return }
      if let data = data, !data.isEmpty {
        self.forward(data)
      }
      if isComplete || error != nil {
        self.connection = nil
        source.cancel()
        // 用户在系统里停止了直播
        self.sink?(FlutterError(code: "stopped", message: "屏幕直播已停止", details: nil))
        return
      }
      self.receive(from: source)
    }
  }

  private func forward(_ data: Data) {
    var chunk = leftover
    chunk.append(data)
    let even = chunk.count - chunk.count % 2
    leftover = Data(chunk.suffix(chunk.count - even))
    if even > 0 {
      sink?(FlutterStandardTypedData(bytes: Data(chunk.prefix(even))))
    }
  }

  private func stop() {
    listener?.cancel()
    listener = nil
    // 断开连接后扩展会自己结束直播
    connection?.cancel()
    connection = nil
    leftover = Data()
    if silence != nil {
      silence?.stop()
      silence = nil
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  /// 切到视频应用后主应用会被挂起。循环播放一段无声音频让它保持运行；
  /// 用 mixWithOthers，不打断其他应用正在播放的声音。
  private func keepAlive() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try session.setActive(true)
    let player = try AVAudioPlayer(data: Self.silentWav())
    player.numberOfLoops = -1
    player.play()
    silence = player
  }

  /// 一秒钟的 8kHz 单声道无声 WAV。
  private static func silentWav() -> Data {
    let rate: UInt32 = 8000
    let bytes: UInt32 = rate * 2
    var data = Data()
    func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
    func number<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    text("RIFF")
    number(36 + bytes)
    text("WAVE")
    text("fmt ")
    number(UInt32(16))
    number(UInt16(1))
    number(UInt16(1))
    number(rate)
    number(rate * 2)
    number(UInt16(2))
    number(UInt16(16))
    text("data")
    number(bytes)
    data.append(Data(count: Int(bytes)))
    return data
  }

  /// 弹出系统的屏幕直播面板，并预先选中本应用的扩展。
  private func showPicker() throws {
    // 侧载签名时可能改包名，所以从安装包里实际带的扩展读取标识
    guard let identifier = Self.extensionIdentifier() else { throw ReceiverError.noExtension }
    let view = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
    view.preferredExtension = identifier
    view.showsMicrophoneButton = false
    guard let button = view.subviews.compactMap({ $0 as? UIButton }).first else {
      throw ReceiverError.noPicker
    }
    picker = view
    button.sendActions(for: .touchUpInside)
  }

  private static func extensionIdentifier() -> String? {
    guard let folder = Bundle.main.builtInPlugInsURL,
      let items = try? FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil)
    else { return nil }
    return items.filter { $0.pathExtension == "appex" }
      .compactMap { Bundle(url: $0) }
      .first {
        let info = $0.infoDictionary?["NSExtension"] as? [String: Any]
        return info?["NSExtensionPointIdentifier"] as? String
          == "com.apple.broadcast-services-upload"
      }?
      .bundleIdentifier
  }
}
