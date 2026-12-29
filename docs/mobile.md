# Freefall Mobile Client (Android & iOS)

`clients/mobile/` is the Flutter mobile client for Freefall. It is **strictly additive**: the Python engine (`src/freefall/`), wire protocol (`protocol/freefall-protocol.v1.json`), desktop clients (`app/`, `clients/windows/`, `clients/linux/`), and CI workflows are untouched.

See also:
- Architecture & design spec: [`docs/superpowers/specs/2026-12-29-mobile-client-design.md`](superpowers/specs/2026-12-29-mobile-client-design.md)
- Implementation plan: [`docs/superpowers/plans/2026-12-29-mobile-client-plan.md`](superpowers/plans/2026-12-29-mobile-client-plan.md)

---

## Architecture

- **Shared app layer (`clients/mobile/lib/`)**: Flutter 3.50 / Dart 3.14 MVVM + Repository architecture using `dart:io` `WebSocket` (zero third-party networking bloat) for Freefall protocol v1 JSON envelopes and 13-byte big-endian `>BdI` binary media frames.
- **Android native layer (`clients/mobile/android/`)**: Kotlin platform bridge providing:
  - `SecureStorageHelper.kt`: `AndroidKeyStore` AES-256-GCM encrypted token storage.
  - `ScreenCaptureService.kt`: `MediaProjection` foreground service with a persistent notification, Stop action, and background-thread JPEG encoder throttled to configured FPS/width/quality.
  - `AudioEngine.kt`: 24 kHz mono PCM16 `AudioRecord` / `AudioTrack` with `AudioManager` focus interruption handling.
  - `FreefallAccessibilityService.kt`: Optional, disabled-by-default read-only accessibility tree snapshot that strictly skips `isPassword` nodes.
- **iOS native layer (`clients/mobile/ios/`)**: Swift platform bridge (`FreefallPlatformPlugin.swift`) providing Keychain (`WhenUnlockedThisDeviceOnly`), `AVAudioEngine` 24 kHz mono PCM16 audio streaming with interruption handling, and `ReplayKit` Broadcast Upload Extension **scaffolding** (`ios/BroadcastExtension/SampleHandler.swift`).

---

## Feature & Platform Limitations Matrix

| Feature | Android | iOS |
| --- | --- | --- |
| Real v1 WebSocket (`wss://` + Bearer auth) | Implemented & tested | Implemented (Dart; Xcode build unverified on Linux) |
| Pairing URI import & manual setup | Implemented & tested | Implemented (Dart; Xcode build unverified on Linux) |
| Streaming chat (`say.partial` / `say`) | Implemented & tested | Implemented |
| Push-to-talk PCM16 24 kHz audio | Implemented (`AudioRecord`/`AudioTrack`) | Implemented (`AVAudioEngine`, uncompiled on Linux) |
| Screen sharing | Implemented (`MediaProjection` foreground service) | **Scaffold only** (`ReplayKit` extension needs Xcode target wiring & App Group signing) |
| Accessibility context | **Opt-in read-only** (password fields excluded) | **Not supported by iOS** |
| System-wide mouse/keyboard control | **Not supported** directly; runs only on a paired desktop host | **Not supported by iOS**; runs only on a paired desktop host |
| Remote API key editing on brain | **Not supported** by v1 protocol (keys stay on host per `SECURITY.md`) | **Not supported** by v1 protocol |

---

## Backend Setup (Remote Brain Access)

By default, `freefall serve` listens on loopback (`127.0.0.1:8765`) only. Never expose it directly to the public internet without TLS and authentication.

### Option 1: SSH Tunnel (Recommended for personal use)
On your mobile device or trusted LAN relay, forward port `8765` to the host running `freefall serve`:
```bash
freefall serve
# On client side: ws://127.0.0.1:8765/v1/session
```

### Option 2: `--allow-remote` behind TLS (`wss://`)
1. Generate a random token (32+ printable ASCII chars, no spaces):
   ```bash
   export FREEFALL_MCP_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
   ```
2. Start the Freefall engine bound for your private proxy/network:
   ```bash
   freefall serve --allow-remote --host 127.0.0.1 --port 8765
   # Or on a trusted LAN / Tailscale interface:
   freefall serve --allow-remote --host 0.0.0.0 --port 8765
   ```
3. Terminate TLS in front of port `8765` using **Caddy**, **Tailscale Serve**, or **Cloudflare Tunnel** so the mobile app connects over `wss://<your-host>/v1/session`.

---

## Device Pairing

No credentials are embedded in the mobile app. Open **Pair** in the app and either:
- **Paste a pairing URI**:
  ```text
  freefall://pair?url=wss%3A%2F%2Fyour-host.example%2Fv1%2Fsession&token=<FREEFALL_MCP_TOKEN>&name=My+Mac&platform=macos
  ```
- **Enter manually**: WebSocket URL (`wss://...`), `FREEFALL_MCP_TOKEN`, display name, and optional desktop platform hint (`macos`, `windows`, `linux`, or engine default).

Security enforcement:
- `wss://` is required for non-loopback hosts by default.
- Plain `ws://` is allowed on loopback (`127.0.0.1`, `::1`, `localhost`) or only after explicitly enabling **Allow insecure LAN (ws://)**.
- Tokens in URL query parameters or `user:pass@` userinfo are rejected.
- Bearer tokens are stored exclusively in Android Keystore / iOS Keychain and redacted from logs and diagnostic exports.

---

## Build & Test Instructions

### Prerequisites
- Flutter 3.50+ / Dart 3.14+
- Android: OpenJDK 17/21 and Android SDK (API 26–36)
- iOS: macOS with Xcode and CocoaPods (required to compile, sign, and wire the ReplayKit extension)

### Run Tests & Analysis
```bash
cd clients/mobile
flutter pub get
flutter analyze
flutter test
```

The integration test (`test/integration/brain_integration_test.dart`) spawns the real Freefall Python brain (`clients/scripts/fake_brain.py`) and a real `freefall.server.serve(..., allow_remote=True)` instance over loopback to test both protocol messaging and HTTP 401 bearer enforcement. Ensure `.venv` exists at the repo root (`make venv`).

### Android Builds
```bash
cd clients/mobile
flutter build apk --debug
flutter build apk --release
flutter build appbundle --release
```
> **Note:** Local release builds use Flutter's default debug signing configuration so no signing keys or keystores are committed to git. For Play Store distribution, supply release signing locally via `key.properties` / CI secrets (never commit them).

### iOS Setup (requires macOS + Xcode)
1. Run `flutter build ios --no-codesign` from `clients/mobile/`.
2. Open `clients/mobile/ios/Runner.xcworkspace` in Xcode.
3. Configure your Team / signing bundle IDs.
4. To enable ReplayKit screen sharing:
   - Add a **Broadcast Upload Extension** target named `BroadcastExtension`.
   - Attach `ios/BroadcastExtension/SampleHandler.swift` and `ios/BroadcastExtension/Info.plist`.
   - Enable a shared App Group (`group.run.freefall.mobile`) on both `Runner` and `BroadcastExtension`.
   - Wire `RPSystemBroadcastPickerView` into `FreefallPlatformPlugin.swift` to read `latest_frame.jpg` from the App Group container.

---

## Permissions

- **Microphone (`RECORD_AUDIO` / `NSMicrophoneUsageDescription`)**: requested only when using push-to-talk voice input.
- **Notifications (`POST_NOTIFICATIONS`, Android 13+)**: displays the ongoing foreground notification with a **Stop** action during screen sharing.
- **Screen Capture (`MediaProjection`, Android)**: system-prompted each session, visible recording indicator, immediate Stop control.
- **Accessibility (`FreefallAccessibilityService`, Android)**: optional, disabled by default, requires explicit in-app consent AND manual enabling in Android Settings; password nodes are excluded.
- **Local Network (`NSLocalNetworkUsageDescription`, iOS)**: required to reach engines on your local network or Tailscale/VPN.

---

## Troubleshooting

- **HTTP 401 on connect**: Verify `FREEFALL_MCP_TOKEN` matches the paired token exactly (32+ printable ASCII characters, no spaces) and the server was launched with `--allow-remote`.
- **Non-loopback `ws://` blocked**: Use `wss://` behind a TLS proxy/tunnel, or toggle **Allow insecure LAN (ws://)** only on a trusted private network.
- **Close code `1008` ("invalid session.create")**: Check that the target platform hint is `macos`, `windows`, `linux`, or omitted (`Engine default`).
- **Voice returns `speech_fallback`**: Server STT is unavailable or unconfigured on the host; type your message in Chat or configure STT on the host engine.
- **Screen sharing does nothing on iOS**: ReplayKit requires Xcode extension target wiring and App Group signing on macOS (see iOS Setup above).

---

## Proposed Minimal Protocol Extension (Not Yet Implemented)

Under the strictly additive Option A constraint, the following improvements require explicit maintainer authorization to touch `src/freefall/`, `protocol/freefall-protocol.v1.json`, and contract tests:

1. **Per-device pairing & revocable tokens**: Replace single shared `FREEFALL_MCP_TOKEN` with short-lived one-time pairing codes issuing revocable per-device tokens.
2. **Mobile platform enum values**: Add `"android"` and `"ios"` to `PLATFORMS` (`src/freefall/platforms.py`) and `SessionCreate.platform`.
3. **Optional text-only chat capability**: Allow phones that are not sharing their screen to chat without entering the desktop screen-capture planner loop.
