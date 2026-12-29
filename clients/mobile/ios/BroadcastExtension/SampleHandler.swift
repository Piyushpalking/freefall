import CoreImage
import ReplayKit
import UIKit

/// ReplayKit Broadcast Upload Extension scaffold for Freefall iOS.
///
/// STATUS: SCAFFOLD ONLY (not yet compiled or wired into Xcode project targets).
/// To activate on macOS with Xcode:
/// 1. Add a "Broadcast Upload Extension" target named "BroadcastExtension".
/// 2. Enable the same App Group capability (e.g. `group.run.freefall.mobile`) on both
///    `Runner` and `BroadcastExtension`.
/// 3. Attach this `SampleHandler.swift` and `Info.plist` to that target.
/// 4. Add an `RPSystemBroadcastPickerView` trigger inside `FreefallPlatformPlugin.swift`
///    and read JPEG frames written into the shared App Group container.
final class SampleHandler: RPBroadcastSampleHandler {
  private let context = CIContext()
  private var lastFrameTime: CFTimeInterval = 0
  private let minInterval: CFTimeInterval = 1.0
  private let appGroupIdentifier = "group.run.freefall.mobile"

  override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
    lastFrameTime = 0
  }

  override func broadcastPaused() {}

  override func broadcastResumed() {}

  override func broadcastFinished() {}

  override func processSampleBuffer(
    _ sampleBuffer: CMSampleBuffer,
    with sampleBufferType: RPSampleBufferType
  ) {
    guard sampleBufferType == .video else { return }
    let now = CACurrentMediaTime()
    guard now - lastFrameTime >= minInterval else { return }
    lastFrameTime = now

    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
          let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
          ) else {
      return
    }

    let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
    guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }
    let uiImage = UIImage(cgImage: cgImage)
    guard let jpegData = uiImage.jpegData(compressionQuality: 0.65) else { return }

    let frameURL = groupURL.appendingPathComponent("latest_frame.jpg")
    try? jpegData.write(to: frameURL, options: .atomic)
  }
}
