import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../domain/models/app_models.dart';

class CapturedScreenFrame {
  const CapturedScreenFrame({
    required this.jpeg,
    required this.width,
    required this.height,
    required this.capturedTs,
  });

  final Uint8List jpeg;
  final int width;
  final int height;
  final double capturedTs;
}

class PermissionSnapshot {
  const PermissionSnapshot({
    this.microphoneGranted = false,
    this.notificationsGranted = false,
    this.accessibilityEnabled = false,
    this.screenShareActive = false,
  });

  final bool microphoneGranted;
  final bool notificationsGranted;
  final bool accessibilityEnabled;
  final bool screenShareActive;
}

abstract interface class SecureStorageService {
  Future<void> write(String key, String value);
  Future<String?> read(String key);
  Future<void> delete(String key);
}

abstract interface class PlatformBridgeService {
  Future<PlatformCapabilities> getCapabilities();
  Future<PermissionSnapshot> getPermissionStatus();
  Future<bool> requestMicrophonePermission();
  Future<bool> requestNotificationPermission();
  Future<void> openAppSettings();
  Future<void> openAccessibilitySettings();
  Future<String?> getAppDataDirectory();
  Future<bool> startAudioRecording({int sampleRateHz = 24000});
  Future<void> stopAudioRecording();
  Stream<Uint8List> get audioInStream;
  Future<void> playVoiceOutChunk(Uint8List pcm16);
  Future<void> stopVoiceOut();
  Future<bool> startScreenShare({
    double fps = 1.0,
    int maxWidth = 1080,
    int jpegQuality = 65,
  });
  Future<void> stopScreenShare();
  Stream<CapturedScreenFrame> get screenFrameStream;
  Future<List<Map<String, Object?>>> snapshotAccessibilityElements();
  Stream<String> get audioInterruptionStream;
  Future<void> copyToClipboard(String text);
  Future<String?> readClipboard();
}

class MethodChannelSecureStorage implements SecureStorageService {
  static const MethodChannel _channel =
      MethodChannel('run.freefall.mobile/secure_storage');

  @override
  Future<void> write(String key, String value) async {
    await _channel.invokeMethod<void>('write', {'key': key, 'value': value});
  }

  @override
  Future<String?> read(String key) async {
    return _channel.invokeMethod<String>('read', {'key': key});
  }

  @override
  Future<void> delete(String key) async {
    await _channel.invokeMethod<void>('delete', {'key': key});
  }
}

class InMemorySecureStorage implements SecureStorageService {
  final Map<String, String> _data = {};

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

class MethodChannelPlatformBridge implements PlatformBridgeService {
  static const MethodChannel _method =
      MethodChannel('run.freefall.mobile/platform');
  static const EventChannel _audioChannel =
      EventChannel('run.freefall.mobile/audio_in');
  static const EventChannel _screenChannel =
      EventChannel('run.freefall.mobile/screen_frames');
  static const EventChannel _interruptionsChannel =
      EventChannel('run.freefall.mobile/audio_interruptions');

  Stream<Uint8List>? _audioStream;
  Stream<CapturedScreenFrame>? _screenStream;
  Stream<String>? _interruptionStream;

  @override
  Future<PlatformCapabilities> getCapabilities() async {
    try {
      final raw = await _method.invokeMapMethod<String, Object?>('getCapabilities');
      if (raw != null) {
        return PlatformCapabilities(
          platformName: raw['platformName'] as String? ?? Platform.operatingSystem,
          screenShareSupported: raw['screenShareSupported'] as bool? ?? false,
          screenShareNote: raw['screenShareNote'] as String? ?? '',
          accessibilitySupported: raw['accessibilitySupported'] as bool? ?? false,
          accessibilityNote: raw['accessibilityNote'] as String? ?? '',
          inputInjectionSupported:
              raw['inputInjectionSupported'] as bool? ?? false,
          inputInjectionNote: raw['inputInjectionNote'] as String? ??
              'Remote desktop input runs only on a paired desktop host.',
          voicePlaybackSupported:
              raw['voicePlaybackSupported'] as bool? ?? false,
          secureStorageLabel: raw['secureStorageLabel'] as String? ?? 'OS Keystore',
        );
      }
    } on MissingPluginException {
      // Fall back to accurate platform defaults when running in headless tests.
    }
    if (Platform.isAndroid) {
      return const PlatformCapabilities(
        platformName: 'Android',
        screenShareSupported: true,
        screenShareNote:
            'Uses Android MediaProjection with a visible foreground notification and Stop action.',
        accessibilitySupported: true,
        accessibilityNote:
            'Optional opt-in read-only AccessibilityService. Password fields are excluded.',
        inputInjectionSupported: false,
        inputInjectionNote:
            'Control actions execute on a paired desktop Freefall host after confirmation.',
        voicePlaybackSupported: true,
        secureStorageLabel: 'Android Keystore (AES-256-GCM)',
      );
    }
    if (Platform.isIOS) {
      return const PlatformCapabilities(
        platformName: 'iOS',
        screenShareSupported: false,
        screenShareNote:
            'ReplayKit BroadcastExtension scaffold is included; requires Xcode target wiring, App Group signing, and iOS device testing.',
        accessibilitySupported: false,
        accessibilityNote:
            'iOS does not allow third-party apps to read other apps\' accessibility trees.',
        inputInjectionSupported: false,
        inputInjectionNote:
            'iOS prohibits system-wide mouse/keyboard automation. Control runs on a paired desktop host.',
        voicePlaybackSupported: true,
        secureStorageLabel: 'iOS Keychain (WhenUnlockedThisDeviceOnly)',
      );
    }
    return PlatformCapabilities.fallback;
  }

  @override
  Future<PermissionSnapshot> getPermissionStatus() async {
    try {
      final raw =
          await _method.invokeMapMethod<String, Object?>('getPermissionStatus');
      if (raw != null) {
        return PermissionSnapshot(
          microphoneGranted: raw['microphoneGranted'] as bool? ?? false,
          notificationsGranted: raw['notificationsGranted'] as bool? ?? false,
          accessibilityEnabled: raw['accessibilityEnabled'] as bool? ?? false,
          screenShareActive: raw['screenShareActive'] as bool? ?? false,
        );
      }
    } on MissingPluginException {
      return const PermissionSnapshot();
    }
    return const PermissionSnapshot();
  }

  @override
  Future<bool> requestMicrophonePermission() async {
    try {
      return await _method.invokeMethod<bool>('requestMicrophonePermission') ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> requestNotificationPermission() async {
    try {
      return await _method
              .invokeMethod<bool>('requestNotificationPermission') ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> openAppSettings() async {
    try {
      await _method.invokeMethod<void>('openAppSettings');
    } on MissingPluginException {
      // No-op in headless environment.
    }
  }

  @override
  Future<void> openAccessibilitySettings() async {
    try {
      await _method.invokeMethod<void>('openAccessibilitySettings');
    } on MissingPluginException {
      // No-op in headless environment.
    }
  }

  @override
  Future<String?> getAppDataDirectory() async {
    try {
      return await _method.invokeMethod<String>('getAppDataDirectory');
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> startAudioRecording({int sampleRateHz = 24000}) async {
    try {
      return await _method.invokeMethod<bool>(
            'startAudioRecording',
            {'sampleRateHz': sampleRateHz},
          ) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> stopAudioRecording() async {
    try {
      await _method.invokeMethod<void>('stopAudioRecording');
    } on MissingPluginException {
      // No-op.
    }
  }

  @override
  Stream<Uint8List> get audioInStream {
    return _audioStream ??= _audioChannel
        .receiveBroadcastStream()
        .where((event) => event is Uint8List)
        .cast<Uint8List>();
  }

  @override
  Future<void> playVoiceOutChunk(Uint8List pcm16) async {
    try {
      await _method.invokeMethod<void>('playVoiceOutChunk', {'pcm16': pcm16});
    } on MissingPluginException {
      // No-op.
    }
  }

  @override
  Future<void> stopVoiceOut() async {
    try {
      await _method.invokeMethod<void>('stopVoiceOut');
    } on MissingPluginException {
      // No-op.
    }
  }

  @override
  Future<bool> startScreenShare({
    double fps = 1.0,
    int maxWidth = 1080,
    int jpegQuality = 65,
  }) async {
    try {
      return await _method.invokeMethod<bool>(
            'startScreenShare',
            {
              'fps': fps,
              'maxWidth': maxWidth,
              'jpegQuality': jpegQuality,
            },
          ) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> stopScreenShare() async {
    try {
      await _method.invokeMethod<void>('stopScreenShare');
    } on MissingPluginException {
      // No-op.
    }
  }

  @override
  Stream<CapturedScreenFrame> get screenFrameStream {
    return _screenStream ??= _screenChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) {
          final map = Map<Object?, Object?>.from(event as Map);
          return CapturedScreenFrame(
            jpeg: map['jpeg'] as Uint8List? ?? Uint8List(0),
            width: (map['width'] as num?)?.toInt() ?? 0,
            height: (map['height'] as num?)?.toInt() ?? 0,
            capturedTs: (map['capturedTs'] as num?)?.toDouble() ??
                DateTime.now().millisecondsSinceEpoch / 1000.0,
          );
        })
        .where((frame) => frame.jpeg.isNotEmpty);
  }

  @override
  Future<List<Map<String, Object?>>> snapshotAccessibilityElements() async {
    try {
      final raw = await _method
          .invokeListMethod<Map<Object?, Object?>>('snapshotAccessibility');
      if (raw == null) return const [];
      return raw
          .map((item) => item.map((k, v) => MapEntry(k.toString(), v)))
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Stream<String> get audioInterruptionStream {
    return _interruptionStream ??= _interruptionsChannel
        .receiveBroadcastStream()
        .where((event) => event is String)
        .cast<String>();
  }

  @override
  Future<void> copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
  }

  @override
  Future<String?> readClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }
}
