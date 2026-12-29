import AVFoundation
import Flutter
import Security
import UIKit

/// Native iOS bridge for Keychain storage, microphone permissions, 24 kHz mono PCM16
/// audio streaming, and honest capability reporting.
///
/// NOTE: This file is written on Linux and MUST be compiled and verified in Xcode on macOS.
/// iOS does not permit third-party apps to read cross-app accessibility trees or inject
/// system-wide mouse/keyboard events; screen sharing requires the ReplayKit Broadcast Upload
/// Extension target configured with an App Group in Xcode.
public final class FreefallPlatformPlugin: NSObject, FlutterPlugin {
  private static let platformChannelName = "run.freefall.mobile/platform"
  private static let secureChannelName = "run.freefall.mobile/secure_storage"
  private static let audioChannelName = "run.freefall.mobile/audio_in"
  private static let screenChannelName = "run.freefall.mobile/screen_frames"
  private static let interruptionsChannelName = "run.freefall.mobile/audio_interruptions"
  private static let keychainService = "run.freefall.mobile.bearer"

  private var audioEngine: AVAudioEngine?
  private var playerNode: AVAudioPlayerNode?
  private var audioSink: FlutterEventSink?
  private var screenSink: FlutterEventSink?
  private var interruptionSink: FlutterEventSink?
  private var interruptionObserver: NSObjectProtocol?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = FreefallPlatformPlugin()
    let messenger = registrar.messenger()

    let platformChannel = FlutterMethodChannel(
      name: platformChannelName,
      binaryMessenger: messenger
    )
    registrar.addMethodCallDelegate(instance, channel: platformChannel)

    let secureChannel = FlutterMethodChannel(
      name: secureChannelName,
      binaryMessenger: messenger
    )
    secureChannel.setMethodCallHandler(instance.handleSecureStorage)

    FlutterEventChannel(name: audioChannelName, binaryMessenger: messenger)
      .setStreamHandler(ClosureStreamHandler(
        onListen: { instance.audioSink = $0 },
        onCancel: { instance.audioSink = nil }
      ))

    FlutterEventChannel(name: screenChannelName, binaryMessenger: messenger)
      .setStreamHandler(ClosureStreamHandler(
        onListen: { instance.screenSink = $0 },
        onCancel: { instance.screenSink = nil }
      ))

    FlutterEventChannel(name: interruptionsChannelName, binaryMessenger: messenger)
      .setStreamHandler(ClosureStreamHandler(
        onListen: { instance.interruptionSink = $0 },
        onCancel: { instance.interruptionSink = nil }
      ))

    instance.observeAudioInterruptions()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getCapabilities":
      result([
        "platformName": "iOS \(UIDevice.current.systemVersion)",
        "screenShareSupported": false,
        "screenShareNote": "ReplayKit BroadcastExtension scaffold included. Wire the extension target and App Group in Xcode on macOS to enable screen sharing.",
        "accessibilitySupported": false,
        "accessibilityNote": "iOS prohibits third-party apps from reading other apps' accessibility trees.",
        "inputInjectionSupported": false,
        "inputInjectionNote": "iOS prohibits system-wide mouse and keyboard automation. Control actions run only on a paired desktop Freefall host.",
        "voicePlaybackSupported": true,
        "secureStorageLabel": "iOS Keychain (WhenUnlockedThisDeviceOnly)",
      ])
    case "getPermissionStatus":
      let micGranted = AVAudioApplication.shared.recordPermission == .granted
      result([
        "microphoneGranted": micGranted,
        "notificationsGranted": false,
        "accessibilityEnabled": false,
        "screenShareActive": false,
      ])
    case "requestMicrophonePermission":
      AVAudioApplication.requestRecordPermission { granted in
        DispatchQueue.main.async { result(granted) }
      }
    case "requestNotificationPermission":
      result(false)
    case "openAppSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
      result(nil)
    case "openAccessibilitySettings":
      result(nil)
    case "getAppDataDirectory":
      let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      if let dir = dir {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        result(dir.path)
      } else {
        result(nil)
      }
    case "startAudioRecording":
      result(startAudioRecording())
    case "stopAudioRecording":
      stopAudioRecording()
      result(nil)
    case "playVoiceOutChunk":
      if let args = call.arguments as? [String: Any],
         let typed = args["pcm16"] as? FlutterStandardTypedData {
        playVoiceOutChunk(typed.data)
      }
      result(nil)
    case "stopVoiceOut":
      playerNode?.stop()
      result(nil)
    case "startScreenShare":
      // ReplayKit system broadcast must be triggered via RPSystemBroadcastPickerView
      // after wiring the BroadcastExtension target and App Group in Xcode.
      result(false)
    case "stopScreenShare":
      result(nil)
    case "snapshotAccessibility":
      result([[String: Any?]]())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handleSecureStorage(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    guard let key = args?["key"] as? String, !key.isEmpty else {
      result(FlutterError(code: "bad_args", message: "key is required", details: nil))
      return
    }
    switch call.method {
    case "write":
      guard let value = args?["value"] as? String,
            let data = value.data(using: .utf8) else {
        result(FlutterError(code: "bad_args", message: "value is required", details: nil))
        return
      }
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Self.keychainService,
        kSecAttrAccount as String: key,
      ]
      SecItemDelete(query as CFDictionary)
      var attributes = query
      attributes[kSecValueData as String] = data
      attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      let status = SecItemAdd(attributes as CFDictionary, nil)
      if status == errSecSuccess {
        result(nil)
      } else {
        result(FlutterError(code: "keychain_error", message: "Keychain write failed (\(status))", details: nil))
      }
    case "read":
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Self.keychainService,
        kSecAttrAccount as String: key,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
      ]
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecSuccess, let data = item as? Data,
         let value = String(data: data, encoding: .utf8) {
        result(value)
      } else {
        result(nil)
      }
    case "delete":
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Self.keychainService,
        kSecAttrAccount as String: key,
      ]
      SecItemDelete(query as CFDictionary)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startAudioRecording() -> Bool {
    guard AVAudioApplication.shared.recordPermission == .granted else { return false }
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
      try session.setActive(true)
    } catch {
      return false
    }
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let targetFormat = AVAudioFormat(
      commonFormat: .pcmFormatInt16,
      sampleRate: 24000,
      channels: 1,
      interleaved: true
    )!
    let hwFormat = input.outputFormat(forBus: 0)
    guard let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else { return false }

    input.installTap(onBus: 0, bufferSize: 2400, format: hwFormat) { [weak self] buffer, _ in
      let ratio = targetFormat.sampleRate / hwFormat.sampleRate
      let frameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 16)
      guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frameCapacity) else { return }
      var inputProvided = false
      var error: NSError?
      converter.convert(to: outBuf, error: &error) { _, outStatus in
        if inputProvided {
          outStatus.pointee = .noDataNow
          return nil
        }
        inputProvided = true
        outStatus.pointee = .haveData
        return buffer
      }
      if error == nil, let channelData = outBuf.int16ChannelData {
        let byteCount = Int(outBuf.frameLength) * MemoryLayout<Int16>.size
        if byteCount > 0 {
          let data = Data(bytes: channelData[0], count: byteCount)
          DispatchQueue.main.async {
            self?.audioSink?(FlutterStandardTypedData(bytes: data))
          }
        }
      }
    }

    do {
      try engine.start()
      audioEngine = engine
      return true
    } catch {
      return false
    }
  }

  private func stopAudioRecording() {
    audioEngine?.inputNode.removeTap(onBus: 0)
    audioEngine?.stop()
    audioEngine = nil
  }

  private func playVoiceOutChunk(_ data: Data) {
    if data.count < 2 { return }
    if audioEngine == nil {
      let engine = AVAudioEngine()
      let player = AVAudioPlayerNode()
      engine.attach(player)
      let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: true)!
      engine.connect(player, to: engine.mainMixerNode, format: format)
      try? engine.start()
      player.play()
      audioEngine = engine
      playerNode = player
    }
    guard let player = playerNode,
          let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: true) else {
      return
    }
    let frameCount = AVAudioFrameCount(data.count / 2)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
    buffer.frameLength = frameCount
    data.withUnsafeBytes { raw in
      if let src = raw.baseAddress, let dst = buffer.int16ChannelData?[0] {
        memcpy(dst, src, Int(frameCount) * 2)
      }
    }
    player.scheduleBuffer(buffer, completionHandler: nil)
    if !player.isPlaying {
      player.play()
    }
  }

  private func observeAudioInterruptions() {
    interruptionObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      guard let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
      if type == .began {
        self?.interruptionSink?("began")
      } else {
        self?.interruptionSink?("ended")
      }
    }
  }

  deinit {
    if let observer = interruptionObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }
}

private final class ClosureStreamHandler: NSObject, FlutterStreamHandler {
  private let onListenCallback: (FlutterEventSink?) -> Void
  private let onCancelCallback: () -> Void

  init(onListen: @escaping (FlutterEventSink?) -> Void, onCancel: @escaping () -> Void) {
    self.onListenCallback = onListen
    self.onCancelCallback = onCancel
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    onListenCallback(events)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    onCancelCallback()
    return nil
  }
}
