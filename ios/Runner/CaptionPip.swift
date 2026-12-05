import AVFoundation
import AVKit
import Flutter
import UIKit

private struct Caption {
  let header: String
  let original: String
  let translation: String
}

private enum PipError: Error {
  case unavailable
}

/// iPhone 的悬浮字幕。系统画中画只能播放画面，所以把字幕画成一帧帧图像交给它。
final class CaptionPip: NSObject {
  private let size = CGSize(width: 640, height: 360)
  private var channel: FlutterMethodChannel?
  private var captions: [Caption] = []
  private var host: UIView?
  private var layer: AVSampleBufferDisplayLayer?
  private var controller: AVPictureInPictureController?
  private var timer: Timer?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "kotoba/background", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = channel
    // 回到 App 时收起悬浮窗
    NotificationCenter.default.addObserver(
      self, selector: #selector(appBecameActive),
      name: UIApplication.didBecomeActiveNotification, object: nil)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      switch call.method {
      case "start":
        try start()
      case "stop":
        stop()
      case "enterPip":
        try enter()
      case "captions":
        let items = call.arguments as? [[String: String]] ?? []
        captions = items.map {
          Caption(
            header: $0["header"] ?? "",
            original: $0["original"] ?? "",
            translation: $0["translation"] ?? "")
        }
        render()
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    } catch {
      result(FlutterError(code: "pip", message: "悬浮窗不可用", details: nil))
    }
  }

  /// 录音开始：准备好画中画，离开 App 时系统会自动弹出。
  private func start() throws {
    // 不支持画中画的设备照常后台录音
    guard AVPictureInPictureController.isPictureInPictureSupported(), controller == nil else {
      return
    }
    guard let window = keyWindow() else { throw PipError.unavailable }

    // 画面来源必须在窗口里，放在 Flutter 页面后面，用户看不到
    let width = window.bounds.width
    let view = UIView(
      frame: CGRect(x: 0, y: window.safeAreaInsets.top, width: width, height: width * 9 / 16))
    view.isUserInteractionEnabled = false
    let layer = AVSampleBufferDisplayLayer()
    layer.frame = view.bounds
    layer.videoGravity = .resizeAspect
    view.layer.addSublayer(layer)
    window.insertSubview(view, at: 0)

    let source = AVPictureInPictureController.ContentSource(
      sampleBufferDisplayLayer: layer, playbackDelegate: self)
    let controller = AVPictureInPictureController(contentSource: source)
    controller.delegate = self
    controller.requiresLinearPlayback = true
    controller.canStartPictureInPictureAutomaticallyFromInline = true

    self.host = view
    self.layer = layer
    self.controller = controller
    render()
    // 定时重画，切到后台后画面被系统丢弃时能补回来
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      self?.render()
    }
  }

  private func stop() {
    timer?.invalidate()
    timer = nil
    controller?.canStartPictureInPictureAutomaticallyFromInline = false
    controller?.stopPictureInPicture()
    controller = nil
    layer = nil
    host?.removeFromSuperview()
    host = nil
  }

  /// 用户点了悬浮窗按钮。刚开始录音时系统可能还没准备好，稍等再试一次。
  private func enter() throws {
    try start()
    guard let controller = controller else { throw PipError.unavailable }
    if controller.isPictureInPicturePossible {
      controller.startPictureInPicture()
    } else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        self?.controller?.startPictureInPicture()
      }
    }
  }

  @objc private func appBecameActive() {
    if controller?.isPictureInPictureActive == true {
      controller?.stopPictureInPicture()
    }
  }

  private func keyWindow() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first
  }

  // MARK: - 画字幕

  private func render() {
    guard let layer = layer, let frame = makeFrame() else { return }
    if layer.status == .failed {
      layer.flush()
    }
    layer.enqueue(frame)
  }

  private func makeFrame() -> CMSampleBuffer? {
    let attributes: [String: Any] = [
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]
    var created: CVPixelBuffer?
    CVPixelBufferCreate(
      kCFAllocatorDefault, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
      attributes as CFDictionary, &created)
    guard let pixels = created, draw(into: pixels) else { return nil }

    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescriptionOut: &format)
    guard let description = format else { return nil }

    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: 1),
      presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
      decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(
      allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescription: description,
      sampleTiming: &timing, sampleBufferOut: &sample)
    guard let frame = sample else { return nil }

    // 收到就显示，不按时间轴排队
    if let list = CMSampleBufferGetSampleAttachmentsArray(frame, createIfNecessary: true) {
      let first = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(
        first,
        Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
        Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    return frame
  }

  private func draw(into pixels: CVPixelBuffer) -> Bool {
    CVPixelBufferLockBaseAddress(pixels, [])
    defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
    guard
      let context = CGContext(
        data: CVPixelBufferGetBaseAddress(pixels),
        width: Int(size.width),
        height: Int(size.height),
        bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return false }

    // UIKit 的坐标原点在左上角
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    UIGraphicsPushContext(context)
    defer { UIGraphicsPopContext() }

    UIColor.black.setFill()
    context.fill(CGRect(origin: .zero, size: size))

    let padding: CGFloat = 20
    let width = size.width - padding * 2
    if captions.isEmpty {
      let waiting = text("等待说话…", 24, .regular, UIColor(white: 1, alpha: 0.55))
      waiting.draw(at: CGPoint(x: (size.width - waiting.size().width) / 2, y: size.height / 2 - 14))
      return true
    }

    // 从底部往上排，最新的一句在最下面
    var bottom = size.height - padding / 2
    for caption in captions.reversed() {
      let block = NSMutableAttributedString()
      func add(_ line: String, _ fontSize: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) {
        if line.isEmpty { return }
        if block.length > 0 { block.append(NSAttributedString(string: "\n")) }
        block.append(text(line, fontSize, weight, color))
      }
      add(caption.header, 18, .regular, UIColor(white: 1, alpha: 0.55))
      add(caption.original, 23, .regular, UIColor(white: 1, alpha: 0.72))
      add(caption.translation, 28, .semibold, .white)

      let height = ceil(
        block.boundingRect(
          with: CGSize(width: width, height: .greatestFiniteMagnitude),
          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        ).height)
      bottom -= height
      block.draw(
        with: CGRect(x: padding, y: bottom, width: width, height: height),
        options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
      bottom -= 14
      if bottom <= 0 { break }
    }
    return true
  }

  private func text(
    _ string: String, _ fontSize: CGFloat, _ weight: UIFont.Weight, _ color: UIColor
  ) -> NSAttributedString {
    NSAttributedString(
      string: string,
      attributes: [.font: UIFont.systemFont(ofSize: fontSize, weight: weight), .foregroundColor: color])
  }
}

extension CaptionPip: AVPictureInPictureControllerDelegate {
  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
      @escaping (Bool) -> Void
  ) {
    completionHandler(true)
  }
}

/// 字幕是“直播”画面：没有进度条，也不能暂停。
extension CaptionPip: AVPictureInPictureSampleBufferPlaybackDelegate {
  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool
  ) {}

  func pictureInPictureControllerTimeRangeForPlayback(
    _ pictureInPictureController: AVPictureInPictureController
  ) -> CMTimeRange {
    CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(
    _ pictureInPictureController: AVPictureInPictureController
  ) -> Bool {
    false
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    didTransitionToRenderSize newRenderSize: CMVideoDimensions
  ) {}

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    skipByInterval skipInterval: CMTime,
    completion completionHandler: @escaping () -> Void
  ) {
    completionHandler()
  }
}
