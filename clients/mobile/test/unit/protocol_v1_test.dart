import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:freefall_mobile/data/protocol/protocol_v1.dart';
import 'package:freefall_mobile/domain/models/app_models.dart';

void main() {
  group('MediaFrame binary codec (>BdI)', () {
    test('round-trips big-endian 13-byte header and payload byte-for-byte', () {
      final payload = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);
      final frame = MediaFrame(
        kind: MediaKind.screenFrame,
        ts: 123.5,
        seq: 42,
        payload: payload,
      );
      final encoded = frame.encode();
      expect(encoded.length, 13 + payload.length);
      expect(encoded[0], 1);
      final header = ByteData.sublistView(encoded, 0, 13);
      expect(header.getFloat64(1, Endian.big), 123.5);
      expect(header.getUint32(9, Endian.big), 42);

      final decoded = MediaFrame.decode(encoded);
      expect(decoded.kind, MediaKind.screenFrame);
      expect(decoded.ts, 123.5);
      expect(decoded.seq, 42);
      expect(decoded.payload, payload);
    });

    test('rejects truncated frame, unknown kind, and odd-length PCM16 audio', () {
      expect(
        () => MediaFrame.decode(Uint8List(12)),
        throwsA(isA<ProtocolV1Exception>()),
      );
      final badKind = Uint8List(13)..[0] = 99;
      expect(
        () => MediaFrame.decode(badKind),
        throwsA(isA<ProtocolV1Exception>()),
      );
      final oddAudio = Uint8List(16)..[0] = MediaKind.voiceOut.code;
      expect(
        () => MediaFrame.decode(oddAudio),
        throwsA(isA<ProtocolV1Exception>()),
      );
    });
  });

  group('ProtocolV1 JSON envelopes', () {
    test('builds valid session.create without unknown fields and omits auto platform', () {
      final raw = ProtocolV1.sessionCreate(
        id: 'init-1',
        ts: 0.1,
        clientName: 'FreefallMobile/1.0',
        mode: FreefallMode.dryRun,
        modes: const [FreefallMode.dryRun, FreefallMode.guide],
        capabilities: const ['say.stream', 'voice.out', 'not.a.cap'],
        driveConsent: false,
        confirmations: true,
        captureMode: 'screen',
        platform: DesktopPlatform.auto,
      );
      final env = jsonDecode(raw) as Map<String, Object?>;
      expect(env['type'], 'session.create');
      final data = env['data'] as Map<String, Object?>;
      expect(data['mode'], 'dry-run');
      expect(data['modes'], ['dry-run', 'guide']);
      expect(data['capabilities'], ['say.stream', 'voice.out']);
      expect(data.containsKey('platform'), isFalse);
      expect(data['confirmations'], isTrue);
    });

    test('blocks drive mode without explicit drive_consent', () {
      expect(
        () => ProtocolV1.sessionCreate(
          id: 'init-2',
          ts: 0.1,
          clientName: 'FreefallMobile/1.0',
          mode: FreefallMode.drive,
          modes: const [FreefallMode.dryRun, FreefallMode.drive],
          capabilities: const ['say.stream'],
          driveConsent: false,
          confirmations: true,
          captureMode: 'screen',
          platform: DesktopPlatform.macos,
        ),
        throwsA(isA<ProtocolV1Exception>()),
      );
    });

    test('rejects unknown top-level envelope fields', () {
      expect(
        () => ProtocolV1.decodeEnvelope('{"type":"say","data":{},"extra":1}'),
        throwsA(isA<ProtocolV1Exception>()),
      );
    });
  });
}
