import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/app_models.dart';

/// Strict Dart implementation of `protocol/freefall-protocol.v1.json`.
///
/// Envelope: `{type, id?, session?, ts?, data}` with no unknown fields.
/// Binary media header: struct `>BdI` (13 bytes big-endian):
/// - `kind` (uint8): 1=screen_frame JPEG, 2=audio_in PCM16 24kHz mono, 3=voice_out PCM16 24kHz mono
/// - `ts` (float64): seconds timestamp
/// - `seq` (uint32): frame/chunk sequence number
class ProtocolV1Exception implements Exception {
  const ProtocolV1Exception(this.message);

  final String message;

  @override
  String toString() => 'ProtocolV1Exception: $message';
}

enum MediaKind {
  screenFrame(1, 'screen_frame'),
  audioIn(2, 'audio_in'),
  voiceOut(3, 'voice_out');

  const MediaKind(this.code, this.nameWire);

  final int code;
  final String nameWire;

  static MediaKind fromCode(int code) {
    return MediaKind.values.firstWhere(
      (k) => k.code == code,
      orElse: () => throw ProtocolV1Exception('Unknown media kind: $code'),
    );
  }
}

class MediaFrame {
  const MediaFrame({
    required this.kind,
    required this.ts,
    required this.seq,
    required this.payload,
  });

  static const int headerBytes = 13;
  static const int audioSampleRateHz = 24000;
  static const int maxSeq = 0xFFFFFFFF;

  final MediaKind kind;
  final double ts;
  final int seq;
  final Uint8List payload;

  Uint8List encode() {
    if (seq < 0 || seq > maxSeq) {
      throw ProtocolV1Exception('Media seq out of uint32 range: $seq');
    }
    if (ts.isNaN || ts.isInfinite || ts < 0) {
      throw ProtocolV1Exception('Invalid media timestamp: $ts');
    }
    if (kind != MediaKind.screenFrame && payload.length.isOdd) {
      throw ProtocolV1Exception(
        'PCM16 payload length must be even, got ${payload.length}',
      );
    }
    final buffer = ByteData(headerBytes + payload.length);
    buffer.setUint8(0, kind.code);
    buffer.setFloat64(1, ts, Endian.big);
    buffer.setUint32(9, seq, Endian.big);
    final bytes = buffer.buffer.asUint8List();
    bytes.setRange(headerBytes, bytes.length, payload);
    return bytes;
  }

  static MediaFrame decode(Uint8List raw) {
    if (raw.length < headerBytes) {
      throw ProtocolV1Exception(
        'Binary media frame too short: ${raw.length} bytes (expected >= $headerBytes)',
      );
    }
    final header = ByteData.sublistView(raw, 0, headerBytes);
    final kind = MediaKind.fromCode(header.getUint8(0));
    final ts = header.getFloat64(1, Endian.big);
    final seq = header.getUint32(9, Endian.big);
    if (ts.isNaN || ts.isInfinite || ts < 0) {
      throw ProtocolV1Exception('Decoded invalid media timestamp: $ts');
    }
    final payload = Uint8List.sublistView(raw, headerBytes);
    if (kind != MediaKind.screenFrame && payload.length.isOdd) {
      throw ProtocolV1Exception(
        'Decoded PCM16 payload with odd byte length: ${payload.length}',
      );
    }
    return MediaFrame(kind: kind, ts: ts, seq: seq, payload: payload);
  }
}

class DisplayInfo {
  const DisplayInfo({
    required this.id,
    required this.widthPt,
    required this.heightPt,
    required this.scale,
    this.originX = 0,
    this.originY = 0,
  });

  final int id;
  final double widthPt;
  final double heightPt;
  final double scale;
  final double originX;
  final double originY;

  Map<String, Object?> toJson() => {
        'id': id,
        'width_pt': widthPt,
        'height_pt': heightPt,
        'scale': scale,
        'origin': [originX, originY],
      };
}

class ProtocolV1 {
  static const String version = '1';
  static const String endpointPath = '/v1/session';

  static const Set<String> knownCapabilities = {
    'ax.query',
    'ax.elements',
    'ax.hit',
    'live',
    'voice.out',
    'draw',
    'draw.visible',
    'routines',
    'say.stream',
    'drive.ask',
    'target.switch',
    'activity.log',
    'ax.focus',
  };

  static const Set<String> allowedPlatforms = {'macos', 'windows', 'linux'};

  static String encodeEnvelope({
    required String type,
    required Map<String, Object?> data,
    String? id,
    String? session,
    double? ts,
  }) {
    final map = <String, Object?>{
      'type': type,
      'data': data,
    };
    if (id != null && id.isNotEmpty) {
      map['id'] = id;
    }
    if (session != null && session.isNotEmpty) {
      map['session'] = session;
    }
    if (ts != null) {
      map['ts'] = ts;
    }
    return jsonEncode(map);
  }

  static String sessionCreate({
    required String id,
    required double ts,
    required String clientName,
    required FreefallMode mode,
    required List<FreefallMode> modes,
    required List<String> capabilities,
    required bool driveConsent,
    required bool confirmations,
    required String captureMode,
    required DesktopPlatform platform,
    List<DisplayInfo> displays = const [],
    String? targetApp,
    String inputBackend = 'none',
  }) {
    if (mode == FreefallMode.drive && !driveConsent) {
      throw const ProtocolV1Exception(
        'Drive mode requires explicit drive_consent=true.',
      );
    }
    final platformWire = platform.wireValue;
    if (platformWire != null && !allowedPlatforms.contains(platformWire)) {
      throw ProtocolV1Exception('Unsupported v1 platform: $platformWire');
    }
    final validCaps = capabilities.where(knownCapabilities.contains).toList();
    final data = <String, Object?>{
      'client': clientName.length > 128 ? clientName.substring(0, 128) : clientName,
      'displays': displays.map((d) => d.toJson()).toList(growable: false),
      'modes': modes.map((m) => m.wireValue).toList(growable: false),
      'mode': mode.wireValue,
      'input_backend': inputBackend.length > 64
          ? inputBackend.substring(0, 64)
          : inputBackend,
      'target_app': targetApp,
      'capabilities': validCaps,
      'drive_consent': driveConsent,
      'capture': captureMode == 'app' ? 'app' : 'screen',
      'confirmations': confirmations,
      'platform': ?platformWire,
    };
    return encodeEnvelope(type: 'session.create', id: id, ts: ts, data: data);
  }

  static String inputTextAppend({
    required String id,
    required String session,
    required double ts,
    required String text,
    bool spoken = false,
    bool replay = false,
    bool routineOnly = false,
  }) {
    if (spoken && replay) {
      throw const ProtocolV1Exception('spoken and replay cannot both be true.');
    }
    final data = <String, Object?>{
      'text': text,
      if (spoken) 'spoken': true,
      if (replay) 'replay': true,
      if (routineOnly) 'routine_only': true,
    };
    return encodeEnvelope(
      type: 'input.text.append',
      id: id,
      session: session,
      ts: ts,
      data: data,
    );
  }

  static String inputAudioEnd({
    required String id,
    required String session,
    required double ts,
  }) {
    return encodeEnvelope(
      type: 'input.audio.end',
      id: id,
      session: session,
      ts: ts,
      data: const {},
    );
  }

  static String inputNack({
    required String id,
    required String session,
    required double ts,
    required String scope,
    required List<String> cmdIds,
    List<String> released = const [],
  }) {
    if (!const {'user-input', 'escape', 'permission'}.contains(scope)) {
      throw ProtocolV1Exception('Invalid input.nack scope: $scope');
    }
    return encodeEnvelope(
      type: 'computer.input.nack',
      id: id,
      session: session,
      ts: ts,
      data: {
        'scope': scope,
        'cmd_ids': cmdIds,
        'released': released,
      },
    );
  }

  static String confirmReply({
    required String id,
    required String session,
    required double ts,
    required String confirmId,
    required bool approved,
  }) {
    return encodeEnvelope(
      type: 'confirm.reply',
      id: id,
      session: session,
      ts: ts,
      data: {
        'confirm_id': confirmId,
        'approved': approved,
      },
    );
  }

  static String driveReply({
    required String id,
    required String session,
    required double ts,
    required String requestId,
    required bool approved,
  }) {
    return encodeEnvelope(
      type: 'drive.reply',
      id: id,
      session: session,
      ts: ts,
      data: {
        'request_id': requestId,
        'approved': approved,
      },
    );
  }

  static String clientState({
    required String id,
    required String session,
    required double ts,
    required List<String> held,
    required double pointerX,
    required double pointerY,
    String? frontmostApp,
    bool? driveConsent,
  }) {
    return encodeEnvelope(
      type: 'client.state',
      id: id,
      session: session,
      ts: ts,
      data: {
        'held': held,
        'pointer': {'x': pointerX, 'y': pointerY},
        'frontmost_app': frontmostApp,
        'drive_consent': ?driveConsent,
      },
    );
  }

  static String frameMeta({
    required String id,
    required String session,
    required double ts,
    required int seq,
    required int width,
    required int height,
    required int displayId,
    required double scale,
    double? capturedTs,
  }) {
    if (seq < 0 || seq > MediaFrame.maxSeq) {
      throw ProtocolV1Exception('FrameMeta seq out of range: $seq');
    }
    return encodeEnvelope(
      type: 'media.frame.meta',
      id: id,
      session: session,
      ts: ts,
      data: {
        'seq': seq,
        'width': width,
        'height': height,
        'display': displayId,
        'scale': scale,
        'captured': ?capturedTs,
      },
    );
  }

  static String axElements({
    required String id,
    required String session,
    required double ts,
    required String table,
    required int frameSeq,
    required int frameWidth,
    required int frameHeight,
    required List<Map<String, Object?>> elements,
    String? app,
    bool truncated = false,
  }) {
    return encodeEnvelope(
      type: 'ax.elements',
      id: id,
      session: session,
      ts: ts,
      data: {
        'table': table,
        'frame_seq': frameSeq,
        'frame': {'w': frameWidth, 'h': frameHeight},
        'app': ?app,
        'elements': elements,
        'truncated': truncated,
      },
    );
  }

  static String axResult({
    required String id,
    required String session,
    required double ts,
    required String queryId,
    required List<Map<String, Object?>> elements,
    String? app,
  }) {
    return encodeEnvelope(
      type: 'ax.result',
      id: id,
      session: session,
      ts: ts,
      data: {
        'query_id': queryId,
        'app': app,
        'elements': elements,
      },
    );
  }

  static String commandResults({
    required String id,
    required String session,
    required double ts,
    required List<Map<String, Object?>> results,
  }) {
    return encodeEnvelope(
      type: 'computer.command.results',
      id: id,
      session: session,
      ts: ts,
      data: {'results': results},
    );
  }

  static String liveStart({
    required String id,
    required String session,
    required double ts,
    String? provider,
    bool? speak,
  }) {
    return encodeEnvelope(
      type: 'live.start',
      id: id,
      session: session,
      ts: ts,
      data: {
        'provider': ?provider,
        'speak': ?speak,
      },
    );
  }

  static String liveStop({
    required String id,
    required String session,
    required double ts,
  }) {
    return encodeEnvelope(
      type: 'live.stop',
      id: id,
      session: session,
      ts: ts,
      data: const {},
    );
  }

  static String taskAction({
    required String type,
    required String id,
    required String session,
    required double ts,
    required Object taskId,
  }) {
    if (!const {'task.activate', 'task.dismiss', 'task.finish'}
        .contains(type)) {
      throw ProtocolV1Exception('Invalid task action event: $type');
    }
    return encodeEnvelope(
      type: type,
      id: id,
      session: session,
      ts: ts,
      data: {'task_id': taskId},
    );
  }

  static BrainEnvelope decodeEnvelope(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw ProtocolV1Exception('Invalid JSON envelope: ${e.message}');
    }
    if (decoded is! Map) {
      throw const ProtocolV1Exception('Envelope must be a JSON object.');
    }
    final map = Map<String, Object?>.from(decoded);
    const allowedEnvelopeKeys = {'type', 'id', 'session', 'ts', 'data'};
    for (final key in map.keys) {
      if (!allowedEnvelopeKeys.contains(key)) {
        throw ProtocolV1Exception('Unknown envelope field: $key');
      }
    }
    final type = map['type'];
    final data = map['data'];
    if (type is! String || type.isEmpty) {
      throw const ProtocolV1Exception('Envelope missing string "type".');
    }
    if (data is! Map) {
      throw const ProtocolV1Exception('Envelope missing object "data".');
    }
    return BrainEnvelope(
      type: type,
      id: map['id'] is String ? map['id'] as String : null,
      session: map['session'] is String ? map['session'] as String : null,
      ts: map['ts'] is num ? (map['ts'] as num).toDouble() : null,
      data: Map<String, Object?>.from(data),
    );
  }
}

class BrainEnvelope {
  const BrainEnvelope({
    required this.type,
    required this.data,
    this.id,
    this.session,
    this.ts,
  });

  final String type;
  final String? id;
  final String? session;
  final double? ts;
  final Map<String, Object?> data;
}
