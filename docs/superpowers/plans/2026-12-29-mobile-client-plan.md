# Freefall Mobile Client Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a production-quality, strictly additive Flutter mobile client (`clients/mobile/`) supporting Android and iOS that speaks the real Freefall v1 WebSocket protocol without modifying protected upstream engine/protocol/CI files.

**Architecture:** MVVM + Repository layered Flutter 3.50 / Dart 3.14 app in `clients/mobile/` using `dart:io` `WebSocket` (zero extra networking deps) for v1 JSON envelopes and `>BdI` binary media frames, paired with minimal Kotlin (`AndroidKeyStore`, `MediaProjection` foreground service, `AudioRecord`/`AudioTrack`, opt-in `AccessibilityService`) and Swift (`Keychain`, `AVAudioEngine`, `ReplayKit` broadcast extension scaffold) platform channels.

**Tech Stack:** Flutter 3.50.0, Dart 3.14.0, Kotlin (Android API 26–36, OpenJDK 21), Swift (iOS project + ReplayKit scaffold), Python 3.12 (`clients/scripts/fake_brain.py` for real integration tests).

**Spec:** `docs/superpowers/specs/2026-12-29-mobile-client-design.md`

## Global Constraints
- Zero modifications to `src/freefall/`, `protocol/`, `app/`, `clients/core/`, `clients/windows/`, `clients/linux/`, `clients/brain/`, `pyproject.toml`, `Makefile`, or `.github/workflows/`.
- Real WebSocket communication using `protocol/freefall-protocol.v1.json`; no mock responses in app code.
- No hardcoded/embedded bearer tokens or signing keys; strict secret redaction in logs, diagnostics, and UI errors.
- `wss://` enforced by default; plain `ws://` allowed only for loopback or explicit user opt-in LAN override.
- `session.create.platform` must only be `"macos"`, `"windows"`, `"linux"`, or omitted (never `"android"` or `"ios"` on v1).
- Default mode is `dry-run` with `confirmations: true` and explicit disclosure acceptance before any frame/audio leaves the device.
- Portrait and landscape supported via `LayoutBuilder` (`600.0` breakpoint); no locked orientation.
- Do not claim iOS builds passed without macOS/Xcode verification.

## Review Focus
1. **Binary frame truncation / endianness**: `>BdI` frames shorter than 13 bytes, unknown `kind`, or non-aligned PCM16 payloads must be rejected safely with clear error events rather than crashing.
2. **Bearer token & secret leakage**: Tokens/keys appearing in WebSocket URLs, pairing URIs, error messages, or brain output must be redacted from logs and diagnostics.
3. **Plaintext `ws://` downgrade & invalid pairing URI**: Non-loopback `ws://` URIs must be blocked unless LAN override is enabled; malformed URIs or tokens `< 32` chars / containing spaces or non-ASCII must be rejected with actionable error text.
4. **Unexpected disconnect & confirmation timeout**: Dropping the WebSocket mid-stream or letting a `confirm.request` countdown expire must never auto-approve an action, must reset streaming/recording state cleanly, and must stop retrying after disconnect/cancellation.
5. **Re-sending `session.create` with invalid `platform` / unaccepted disclosure**: Screen capture and audio streaming must refuse to start if disclosure hasn't been accepted or microphone/MediaProjection permissions are denied.

---

### Task 1: Baseline & Scaffold `clients/mobile/`
**Files:**
- Create: `clients/mobile/` via `flutter create --org run.freefall --project-name freefall_mobile --platforms android,ios clients/mobile`
- Configure: `clients/mobile/pubspec.yaml`, `clients/mobile/analysis_options.yaml`
- [ ] Run baseline checks (`test_protocol_spec.py`, `test_server.py`, `test_serve_remote_token.py`, `test_serve_bind.py`, `test_serve_args.py`, `make ci-leaks`, `make ci-conflicts`).
- [ ] Scaffold Flutter Android + iOS project inside `clients/mobile/` with strict analysis options and clean metadata.
- [ ] Verify `flutter analyze` passes on fresh scaffold.

### Task 2: Domain Models & Security Utilities (`lib/domain/`)
**Files:**
- Create: `clients/mobile/lib/domain/models/app_models.dart`
- Create: `clients/mobile/lib/domain/security/redactor.dart`
- Create: `clients/mobile/lib/domain/security/pairing.dart`
- Test: `clients/mobile/test/unit/security_test.dart`
- [ ] Implement immutable models (`DeviceProfile`, `Conversation`, `ChatMessage`, `SessionSnapshot`, `SessionTask`, `ConfirmPrompt`, `DrivePrompt`, `SafetyLogEntry`, `DiagnosticsEntry`, `AppSettings`, `PlatformCapabilities`).
- [ ] Implement `Redactor.scrub(...)` and `PairingUriParser.parse(...)`, `TokenValidator.validate(...)`, `UrlPolicy.validate(...)`.
- [ ] Write and run unit tests covering redaction, short/space/non-ASCII tokens, `wss://` enforcement, loopback `ws://`, non-loopback `ws://` override, and valid/invalid pairing URIs.

### Task 3: Freefall Protocol v1 Codec & Envelope Layer (`lib/data/protocol/`)
**Files:**
- Create: `clients/mobile/lib/data/protocol/protocol_v1.dart`
- Test: `clients/mobile/test/unit/protocol_v1_test.dart`
- [ ] Implement `MediaFrame` binary `>BdI` encoder/decoder (kinds `1` screen_frame JPEG, `2` audio_in PCM16 24kHz mono, `3` voice_out PCM16 24kHz mono), strict envelope builder/parser, `SessionCreatePayload`, `ClientStatePayload`, `InputTextAppendPayload`, `InputNackPayload`, `ConfirmReplyPayload`, `DriveReplyPayload`, `FrameMetaPayload`, `AxElementsPayload`, and typed brain event classes.
- [ ] Write and run unit tests verifying byte-for-byte big-endian `>BdI` round-trip, truncated frame rejection, unknown kind rejection, platform enum guard (rejecting `android`/`ios`), and strict envelope parsing.

### Task 4: Services & Repositories (`lib/data/services/`, `lib/data/repositories/`)
**Files:**
- Create: `clients/mobile/lib/data/services/websocket_transport.dart`
- Create: `clients/mobile/lib/data/services/platform_bridge_service.dart`
- Create: `clients/mobile/lib/data/services/local_store_service.dart`
- Create: `clients/mobile/lib/data/repositories/session_repository.dart`
- Create: `clients/mobile/lib/data/repositories/device_repository.dart`
- Create: `clients/mobile/lib/data/repositories/conversation_repository.dart`
- Create: `clients/mobile/lib/data/repositories/settings_repository.dart`
- Test: `clients/mobile/test/unit/session_repository_test.dart`
- [ ] Implement `DartIoWebSocketTransport` using `dart:io` `WebSocket.connect` with `Authorization: Bearer <token>`, timeouts, close-code reporting, and clean cancellation.
- [ ] Implement `PlatformBridgeService` wrapping MethodChannels/EventChannels for secure storage, app data directory, clipboard, permissions, audio capture/playback, `MediaProjection` screen capture, and opt-in accessibility status/tree snapshot.
- [ ] Implement `SessionRepository` with state machine, streaming `say.partial`/`say` assembly, confirmation/drive prompt timers (always denying on expiry), emergency stop (`computer.input.nack`), idle session expiration, bounded redacted diagnostics ring buffer, and capped exponential-backoff reconnection.
- [ ] Implement local non-secret persistence for conversations, device profiles (tokens strictly in secure storage), and settings.
- [ ] Write and run unit tests with controllable fake transport verifying handshake, streaming, emergency stop, confirmation expiry (deny), reconnect backoff, idle expiry, and token-free persistence.

### Task 5: Kotlin Android Native Integrations (`android/`)
**Files:**
- Create: `clients/mobile/android/app/src/main/kotlin/run/freefall/mobile/SecureStorageHelper.kt`
- Create: `clients/mobile/android/app/src/main/kotlin/run/freefall/mobile/ScreenCaptureService.kt`
- Create: `clients/mobile/android/app/src/main/kotlin/run/freefall/mobile/AudioEngine.kt`
- Create: `clients/mobile/android/app/src/main/kotlin/run/freefall/mobile/FreefallAccessibilityService.kt`
- Modify: `clients/mobile/android/app/src/main/kotlin/run/freefall/mobile/MainActivity.kt`
- Modify: `clients/mobile/android/app/src/main/AndroidManifest.xml`
- Create: `clients/mobile/android/app/src/main/res/xml/freefall_accessibility_config.xml`
- [ ] Implement `AndroidKeyStore` AES-256-GCM secure storage.
- [ ] Implement `MediaProjection` foreground service with persistent notification, Stop action, background `HandlerThread` JPEG encoder, and configurable FPS/resolution cap.
- [ ] Implement 24 kHz mono PCM16 `AudioRecord` / `AudioTrack` engine with audio focus handling and clean stop/cancel.
- [ ] Implement opt-in `FreefallAccessibilityService` (disabled by default) redacting `isPassword` nodes and never injecting input unprompted.
- [ ] Configure manifest permissions, foreground service type `mediaProjection`/`microphone`, and `usesCleartextTraffic` policy notes.

### Task 6: Swift iOS Native Bridge & ReplayKit Scaffolding (`ios/`)
**Files:**
- Create: `clients/mobile/ios/Runner/FreefallPlatformPlugin.swift`
- Modify: `clients/mobile/ios/Runner/AppDelegate.swift`
- Modify: `clients/mobile/ios/Runner/Info.plist`
- Create: `clients/mobile/ios/BroadcastExtension/SampleHandler.swift`
- Create: `clients/mobile/ios/BroadcastExtension/Info.plist`
- [ ] Implement Keychain storage (`WhenUnlockedThisDeviceOnly`), `AVAudioEngine` 24 kHz mono PCM16 audio capture/playback with `AVAudioSession` interruption handling, microphone permission checks, clipboard, and App Group `ReplayKit` status check.
- [ ] Add clearly marked `ReplayKit` Broadcast Upload Extension scaffold documenting required Xcode target/App Group wiring (cannot be compiled on Linux).
- [ ] Explicitly report `accessibilitySupported: false` and `inputInjectionSupported: false`.

### Task 7: Responsive Material 3 UI Layer (`lib/ui/`)
**Files:**
- Create: `clients/mobile/lib/ui/core/theme.dart`
- Create: `clients/mobile/lib/ui/core/markdown_view.dart`
- Create: `clients/mobile/lib/ui/core/widgets.dart`
- Create: `clients/mobile/lib/ui/core/app_shell.dart`
- Create: `clients/mobile/lib/ui/features/onboarding/onboarding_screen.dart`
- Create: `clients/mobile/lib/ui/features/pairing/pairing_screen.dart`
- Create: `clients/mobile/lib/ui/features/chat/chat_screen.dart`
- Create: `clients/mobile/lib/ui/features/voice/voice_screen.dart`
- Create: `clients/mobile/lib/ui/features/session/active_session_screen.dart`
- Create: `clients/mobile/lib/ui/features/screen_share/screen_share_screen.dart`
- Create: `clients/mobile/lib/ui/features/history/history_screen.dart`
- Create: `clients/mobile/lib/ui/features/models/models_screen.dart`
- Create: `clients/mobile/lib/ui/features/settings/settings_screen.dart`
- Create: `clients/mobile/lib/ui/features/diagnostics/diagnostics_screen.dart`
- Modify: `clients/mobile/lib/main.dart`
- [ ] Implement minimalist, high-contrast light & dark Material 3 themes with accessible typography and safe-area handling.
- [ ] Implement adaptive navigation shell (`NavigationBar` on `<= 600px`, `NavigationRail` on `> 600px`), persistent connection pill, and quick-access Emergency Stop control.
- [ ] Implement all 10 screens with real ViewModel/Repository state, loading/error/empty states, confirmation/drive countdown banners, streaming markdown/code rendering with copy button, and honest platform capability disclosures.

### Task 8: Real Brain Integration Tests & Widget Tests
**Files:**
- Create: `clients/mobile/test/integration/brain_integration_test.dart`
- Create: `clients/mobile/test/widget/app_widget_test.dart`
- [ ] Run real `clients/scripts/fake_brain.py` over loopback in Dart integration test; verify `session.create`/`session.created`, `media.frame.meta` + JPEG binary frame `kind=1`, `input.text.append` → `say`/`say.partial`, `computer.input.nack`, and close/error handling. Also test real bearer-token enforcement (401 on wrong token, 101 on valid token) using `freefall.server.serve`.
- [ ] Write widget tests for onboarding disclosure gate, pairing validation errors, adaptive navigation (phone `390x844` and tablet `1024x768`), streaming chat UI, confirmation prompt card, emergency stop button, settings theme toggle, and diagnostics screen.

### Task 9: Verification, Android Builds & Documentation
**Files:**
- Create: `docs/mobile.md`
- [ ] Run `flutter analyze` and `flutter test` in `clients/mobile/`.
- [ ] Build `flutter build apk --debug`, `flutter build apk --release`, and `flutter build appbundle --release` (unsigned, no committed signing keys).
- [ ] Re-run baseline Python protocol/server tests + `make ci-leaks` + `make ci-conflicts`.
- [ ] Verify `git status` and `git diff --stat` show zero changes to protected upstream files.
- [ ] Write `docs/mobile.md` covering architecture, installation, Android & iOS build steps, TLS/remote brain setup, pairing, API/protocol notes, permissions, platform limitations, troubleshooting, and protocol extension request.
