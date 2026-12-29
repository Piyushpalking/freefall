# Freefall Mobile Client — Architecture & Design Specification

**Date:** 2026-12-29  
**Status:** Approved architecture (Approach 1: Flutter + Option A: strictly additive)  
**Target Repository:** `walidboulanouar/freefall` (`v0.4.0`, commit `e264420`)  
**Target Directory:** `clients/mobile/`  

---

## 1. Intent & Constraints

Transform Freefall into a genuinely usable Android and iOS mobile client that speaks the real Freefall v1 WebSocket protocol to an existing Python brain (`src/freefall/`), while leaving every desktop client, the Python engine, the wire protocol schema, and all protected upstream areas untouched.

### Hard Constraints (from user request + `CONTRIBUTING.md`)
- **Zero edits** to `src/freefall/`, `protocol/freefall-protocol.v1.json`, `app/`, `clients/core/`, `clients/windows/`, `clients/linux/`, `clients/brain/`, `pyproject.toml`, `Makefile`, or `.github/workflows/`.
- Everything lives inside `clients/mobile/` (plus this spec and plan under `docs/superpowers/` and mobile docs under `docs/mobile.md`).
- **No mock responses** in app code: real WebSocket communication against `ws://` / `wss://` `/v1/session` using `protocol/freefall-protocol.v1.json`.
- **No embedded credentials**: bearer tokens are entered or imported via pairing URI and stored exclusively in platform secure storage (Android Keystore AES-GCM / iOS Keychain).
- **Exact truth on capabilities**: clearly separate implemented features, OS-restricted features, and Xcode-unverified iOS scaffolding.
- **No unnecessary dependencies**: rely on Flutter/Dart stdlib (`dart:io` `WebSocket`, `TypedData`, `dart:convert`) and minimal native Kotlin/Swift platform channels.

---

## 2. Existing Architecture Findings

From inspecting `walidboulanouar/freefall` (`v0.4.0`):

1. **Wire protocol (`protocol/freefall-protocol.v1.json`)**:
   - WebSocket endpoint: `/v1/session` (`ws://` on loopback or `wss://` via TLS proxy/tunnel).
   - Text frames: JSON envelope `{type, id?, session?, ts?, data}` with `additionalProperties: false`.
   - Binary frames: 13-byte big-endian header `>BdI` (`kind:uint8`, `ts:float64`, `seq:uint32`) followed by payload:
     - `1`: `screen_frame` (client→brain, JPEG)
     - `2`: `audio_in` (client→brain, PCM16 24 kHz mono little-endian)
     - `3`: `voice_out` (brain→client, PCM16 24 kHz mono little-endian)
   - Modes: `dry-run` (default), `background`, `drive`, `guide`.
   - `session.create.platform`: only `"macos"`, `"windows"`, `"linux"`, or omitted (brain assumes its own OS). Sending `"android"` or `"ios"` closes the socket with code `1008`.
   - `session.create.capabilities`: `say.stream`, `voice.out`, `live`, `ax.query`, `ax.elements`, `ax.hit`, `ax.focus`, `routines`, `drive.ask`, `target.switch`, `activity.log`, `draw`, `draw.visible`.
2. **Remote auth (`src/freefall/server/__init__.py`)**:
   - Loopback only by default.
   - Off-loopback requires `--allow-remote` (or `FREEFALL_ALLOW_REMOTE_WS=1`) AND `FREEFALL_MCP_TOKEN` (32+ printable ASCII chars, no spaces), verified via constant-time `Authorization: Bearer <token>` on WebSocket HTTP upgrade (HTTP 401 otherwise).
   - `origins=[None]` (native WebSocket clients omit `Origin`).
   - `FREEFALL_OWNER_TOKEN` uses HMAC-SHA256 challenge/response (`owner_nonce`/`owner_proof`). Without owner proof, clients cannot disable `confirmations`.
3. **Security boundary limitation (Option A)**:
   - Freefall v1 has **no** built-in per-device asymmetric pairing, per-device token revocation, QR challenge-response handshake, or TLS termination inside `freefall serve`.
   - Freefall v1 also does **not** expose remote mutation of provider API keys or server model config over the WebSocket protocol (by design in `SECURITY.md`, keys stay on the host).
   - **Documented mitigation in Option A**:
     - Mobile enforces `wss://` by default (loopback `ws://` allowed; non-loopback `ws://` blocked unless user explicitly enables a dev/LAN override with a persistent warning banner).
     - Mobile imports pairing URIs (`freefall://pair?url=...&token=...&name=...&platform=...`) or manual entry, validating token rules against `server.bearer_token()`.
     - TLS termination is documented using Caddy, Tailscale, Cloudflare Tunnel, or SSH port forwarding.
     - See Section 8 for the minimal optional protocol extension proposal if maintainers later authorize native mobile pairing.

---

## 3. Technology Choice & Approaches Considered

| Approach | Summary | Decision |
| --- | --- | --- |
| **1. Flutter 3.50 + Kotlin/Swift channels** | Single Dart codebase for protocol v1, state, chat, pairing, settings, tests; native Kotlin/Swift for Keystore/Keychain, `MediaProjection`, `AudioRecord`/`AudioTrack`, opt-in Android `AccessibilityService`, iOS `ReplayKit` extension scaffolding. | **Selected.** Matches installed Linux toolchain (`Flutter 3.50.0`, `Dart 3.14.0`, `Android SDK 34–36`, `OpenJDK 21`), avoids duplicating protocol/safety logic, builds/verifies real Android APK/AAB here. |
| **2. Native SwiftUI + Kotlin/Compose** | Two separate clients mirroring `app/` (Swift). | Rejected: doubles protocol/UI/test code and SwiftUI cannot be compiled or tested on this Linux host. |
| **3. React Native / Expo** | JS bridge + Metro bundler. | Rejected: introduces an unneeded JS runtime and weaker binary `>BdI` WebSocket framing. |

---

## 4. Layered Architecture (`clients/mobile/`)

Following MVVM + Repository separation:

```text
clients/mobile/
├── pubspec.yaml                  # Flutter SDK only (zero bloat, zero embedded secrets)
├── analysis_options.yaml         # Strict Dart lints
├── lib/
│   ├── main.dart                 # Dependency wiring & app entry
│   ├── domain/
│   │   ├── models/               # Immutable domain models (DeviceProfile, Conversation, ChatMessage, SessionSnapshot, ConfirmPrompt, DiagnosticsEvent, AppSettings, PlatformCapabilities)
│   │   └── security/             # Redactor (strips tokens/API keys), PairingUriParser, UrlPolicy, TokenValidator
│   ├── data/
│   │   ├── protocol/             # FreefallProtocolV1 (envelope, events, binary >BdI MediaFrame codec)
│   │   ├── services/             # WebSocketTransport, SecureStorageService, LocalStoreService, PlatformBridgeService
│   │   └── repositories/         # SessionRepository (reconnect/backoff/timeout/cancel), ConversationRepository, DeviceRepository, SettingsRepository
│   └── ui/
│       ├── core/                 # Theme (light/dark), adaptive shell (NavigationBar / NavigationRail), MarkdownMessageView, StatusPill, ConfirmBanner, EmergencyStopButton
│       └── features/
│           ├── onboarding/       # Welcome, disclosure & consent
│           ├── pairing/          # Device list, pairing URI/manual entry, transport warning
│           ├── chat/             # Streaming chat, markdown/code blocks, copy/retry/stop, composer
│           ├── voice/            # Push-to-talk, recording state, STT/TTS status, interruption handling
│           ├── session/          # Active session, mode selector, task list, confirm/drive cards, safety feed, emergency stop
│           ├── screen_share/     # MediaProjection controls (Android), ReplayKit guide (iOS), FPS throttle, live indicator
│           ├── history/          # Conversation search, switch, rename, delete
│           ├── models/           # Brain-reported provider/decider/STT/local status & remote platform hint
│           ├── settings/         # Theme, language, voice, idle timeout, privacy/accessibility opt-in, permissions, reset, about
│           └── diagnostics/      # Connection state, RTT, capabilities, redacted event log, copy report
├── android/                      # Full Kotlin Gradle project (minSdk 26, targetSdk 36)
│   └── app/src/main/kotlin/run/freefall/mobile/
│       ├── MainActivity.kt               # MethodChannel/EventChannel registration
│       ├── SecureStorageHelper.kt        # AndroidKeyStore AES-256-GCM encrypted prefs
│       ├── ScreenCaptureService.kt       # MediaProjection foreground service + Stop action + JPEG ImageReader
│       ├── AudioEngine.kt                # AudioRecord (24kHz mono PCM16) + AudioTrack playback + audio focus
│       └── FreefallAccessibilityService.kt # Opt-in read-only tree snapshot with isPassword redaction
├── ios/                          # Generated Xcode project + Swift platform bridge + ReplayKit scaffolding
│   ├── Runner/
│   │   ├── AppDelegate.swift
│   │   ├── FreefallPlatformPlugin.swift  # Keychain, AVAudioEngine 24kHz PCM16, permissions, ReplayKit status
│   │   └── Info.plist                    # Honest usage descriptions
│   └── BroadcastExtension/
│       ├── SampleHandler.swift           # ReplayKit broadcast extension scaffold (frame handoff via App Group)
│       └── Info.plist                    # RPBroadcastSampleHandler extension metadata
└── test/
    ├── unit/                     # Protocol codec, envelope validation, redactor, pairing URI, URL policy, repositories, reconnection, session state
    ├── integration/              # Real loopback WebSocket tests against Freefall's Python brain (clients/scripts/fake_brain.py)
    └── widget/                   # Onboarding, navigation, chat streaming, confirmation card, settings, error/empty states, responsive phone/tablet layouts
```

---

## 5. Feature Honesty Matrix (Android vs iOS)

| Feature | Android | iOS |
| --- | --- | --- |
| Real v1 WebSocket (`wss://` + Bearer auth) | Implemented & tested | Implemented (Dart; Xcode build unverified on Linux) |
| Pairing URI paste/import + manual entry | Implemented & tested | Implemented (Dart; Xcode build unverified on Linux) |
| Secure credential storage | AndroidKeyStore AES-256-GCM | iOS Keychain (`WhenUnlockedThisDeviceOnly`) |
| Streaming chat (`say.partial` / `say`) | Implemented & tested | Implemented (Dart) |
| Push-to-talk PCM16 24kHz `audio_in` | Implemented (`AudioRecord`) | Implemented (`AVAudioEngine`, uncompiled on Linux) |
| Streaming PCM16 24kHz `voice_out` | Implemented (`AudioTrack`) | Implemented (`AVAudioEngine`, uncompiled on Linux) |
| Screen sharing | Implemented (`MediaProjection` foreground service + Stop button + persistent notification) | **Scaffold only**: `ReplayKit` `BroadcastExtension` written; requires Xcode target wiring, App Group signing & physical iOS device testing |
| Accessibility context | **Opt-in only** (`FreefallAccessibilityService`, disabled by default, password fields redacted) | **Not supported by iOS** (OS prohibits cross-app accessibility reads) |
| System-wide mouse/keyboard control | **Not supported** directly on Android; executed only on a paired desktop Freefall host with confirmation cards + emergency stop | **Not supported by iOS**; executed only on a paired desktop Freefall host with confirmation cards + emergency stop |
| Remote API key editing on brain | **Not supported by v1 protocol** (by `SECURITY.md` design; keys live on host) | **Not supported by v1 protocol** |
| Local build verification in this VM | Full Gradle APK/AAB + `flutter test` + `flutter analyze` | **Unverified** (requires macOS + Xcode) |

---

## 6. Security & Privacy Guarantees

1. **No hardcoded secrets** — zero tokens or keys in source, tests, or assets.
2. **Strict redaction** — `Redactor` masks `Bearer <token>`, `sk-...`, `AIza...`, `ghp_...`, `xox...`, and any registered active device token before any log, diagnostic buffer entry, or UI error string is stored or displayed.
3. **Transport safety** — `wss://` enforced by default; plain `ws://` permitted for loopback (`127.0.0.1`, `::1`, `localhost`) or explicit user opt-in for trusted LAN with a visible insecure-transport warning.
4. **Safe defaults** — `mode = dry-run`, `confirmations = true`, disclosure accepted once before sending any screen frame or audio.
5. **Confirmations & emergency stop** — `confirm.request` and `drive.request` render clear countdown cards (defaulting to **deny** on timeout); Emergency Stop sends `computer.input.nack` (`scope: "escape"`) and immediately halts local capture and audio.
6. **Password field exclusion** — Android `FreefallAccessibilityService` drops text/content of any `isPassword` node and never transmits password values.
7. **Foreground transparency** — Android `MediaProjection` always runs with an ongoing foreground notification showing a **Stop** action; microphone capture shows an active recording indicator at all times.
8. **Session expiration** — configurable idle disconnect timeout (default 30 min) closes the WebSocket and clears active transient state.

---

## 7. Performance Targets

- **Startup**: no blocking network I/O on first frame; load local non-secret store asynchronously.
- **Screen frames**: JPEG compression off the UI thread (`ScreenCaptureService` background `HandlerThread`), configurable FPS (default `1.0` fps, range `0.25–3.0`) and max dimension (`1280px`) to save battery and bandwidth.
- **Audio**: fixed-size PCM16 chunks (`2400` samples / `100 ms` @ 24 kHz mono) streamed without retaining full session audio in RAM.
- **Chat rendering**: `ListView.builder` with incremental updates; bounded diagnostics ring buffer (`200` entries).
- **Lifecycle**: gracefully pauses capture/audio on app backgrounding when not explicitly in active screen-share foreground service mode, and reconnects with capped exponential backoff (`1s → 2s → 4s → 8s → 16s → 30s`) on transient drops.

---

## 8. Protocol Limitation & Optional Future Extension Proposal

Under Option A, the following capabilities cannot be completed purely client-side and would require explicit maintainer authorization to modify `src/freefall/`, `protocol/freefall-protocol.v1.json`, and client contract tests:

1. **Per-device asymmetric pairing & revocation**: Replace single shared `FREEFALL_MCP_TOKEN` with short-lived one-time pairing codes issuing revocable per-device tokens.
2. **Native mobile platform enum values**: Add `"android"` and `"ios"` to `PLATFORMS` in `src/freefall/platforms.py` and `SessionCreate.platform` so a brain running natively or dedicated to mobile sessions knows the platform without relying on omission.
3. **Optional text-only chat mode**: Today `input.text.append` enters the desktop screen-agent planner loop; adding a lightweight chat-only capability would avoid unnecessary frame requests on phones not sharing their screen.

None of these are implemented in this task in order to honor the strictly additive constraint.

---

## 9. Verification Strategy

1. **Baseline (before edits)**: run existing Python protocol/server tests (`tests/test_protocol_spec.py`, `tests/test_server.py`, `tests/test_serve_remote_token.py`, `tests/test_serve_bind.py`, `tests/test_serve_args.py`) plus `make ci-leaks` and `make ci-conflicts`.
2. **Mobile static analysis**: `flutter analyze` with zero errors/warnings.
3. **Mobile unit & widget tests**: `flutter test test/unit test/widget`.
4. **Real brain integration test**: `flutter test test/integration` connecting via real WebSocket to `clients/scripts/fake_brain.py` (no mocks) — verifying `session.create`/`session.created`, `media.frame.meta` + JPEG binary `kind=1`, `input.text.append` → streaming `say.partial`/`say`, `computer.input.nack` emergency stop, and HTTP 401 rejection on bad bearer token.
5. **Android builds**:
   - `flutter build apk --debug`
   - `flutter build apk --release`
   - `flutter build appbundle --release`
   (Unsigned release artifact verification; no signing keys or keystores committed.)
6. **iOS**: generate `ios/` project, add Swift platform bridge & `ReplayKit` extension files, and explicitly mark iOS compilation/signing as **not verified** (no macOS/Xcode in this environment).
7. **Post-implementation regression**: verify `git status` / `git diff` confirms zero modifications to protected upstream files, and re-run baseline Python protocol/server + leak/conflict checks.
