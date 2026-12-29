import 'package:flutter_test/flutter_test.dart';
import 'package:freefall_mobile/domain/models/app_models.dart';
import 'package:freefall_mobile/domain/security/pairing.dart';
import 'package:freefall_mobile/domain/security/redactor.dart';

void main() {
  const validToken = 't0k3n-Qx9Lm4Tz7Wq2Zr8Vb5Nc1Kd6Ae3Hf';

  group('Redactor', () {
    test('scrubs bearer headers, API keys, query tokens, and registered secrets', () {
      final redactor = Redactor()..registerSecret(validToken);
      const raw = 'Authorization: Bearer abcDEF123_-. '
          'url=wss://host/v1/session?token=secretValue '
          'openai=sk-1234567890abcdef1234 '
          'gemini=AIzaSyA12345678901234567890 '
          'gh=ghp_1234567890abcdefghij1234 '
          'raw=$validToken';

      final scrubbed = redactor.scrub(raw);
      expect(scrubbed, isNot(contains('abcDEF123_-.')));
      expect(scrubbed, isNot(contains('secretValue')));
      expect(scrubbed, isNot(contains('sk-1234567890abcdef1234')));
      expect(scrubbed, isNot(contains('AIzaSyA12345678901234567890')));
      expect(scrubbed, isNot(contains('ghp_1234567890abcdefghij1234')));
      expect(scrubbed, isNot(contains(validToken)));
      expect(scrubbed, contains('[REDACTED]'));
    });
  });

  group('TokenValidator', () {
    test('accepts valid 32+ printable ASCII token without spaces', () {
      expect(TokenValidator.validate(validToken), isNull);
    });

    test('rejects short, spaced, and non-ASCII tokens matching server rules', () {
      expect(TokenValidator.validate(''), isNotNull);
      expect(TokenValidator.validate('x' * 31), isNotNull);
      expect(TokenValidator.validate('${'x' * 20} ${'y' * 20}'), isNotNull);
      expect(TokenValidator.validate('${'x' * 31}é'), isNotNull);
      expect(TokenValidator.validate('', required: false), isNull);
    });
  });

  group('UrlPolicy', () {
    test('allows wss:// and appends default /v1/session path', () {
      final res = UrlPolicy.validate('wss://freefall.example.com');
      expect(res.isOk, isTrue);
      expect(res.value.toString(), 'wss://freefall.example.com/v1/session');
    });

    test('allows loopback ws:// for SSH tunnels and local testing', () {
      expect(UrlPolicy.validate('ws://127.0.0.1:8765').isOk, isTrue);
      expect(UrlPolicy.validate('ws://localhost:8765/v1/session').isOk, isTrue);
    });

    test('blocks non-loopback ws:// unless explicitly allowed', () {
      final blocked = UrlPolicy.validate('ws://192.168.1.40:8765/v1/session');
      expect(blocked.isOk, isFalse);

      final allowed = UrlPolicy.validate(
        'ws://192.168.1.40:8765/v1/session',
        allowInsecureLan: true,
      );
      expect(allowed.isOk, isTrue);
    });

    test('rejects credentials in userInfo and tokens in query string', () {
      expect(
        UrlPolicy.validate('wss://user:pass@freefall.example.com/v1/session').isOk,
        isFalse,
      );
      expect(
        UrlPolicy.validate('wss://freefall.example.com/v1/session?token=abc').isOk,
        isFalse,
      );
    });
  });

  group('PairingUriParser', () {
    test('parses valid freefall://pair URI', () {
      final uri = 'freefall://pair'
          '?url=${Uri.encodeQueryComponent('wss://mac.example/v1/session')}'
          '&token=$validToken'
          '&name=Studio+Mac'
          '&platform=macos';
      final parsed = PairingUriParser.parse(uri);
      expect(parsed.isOk, isTrue);
      expect(parsed.value!.name, 'Studio Mac');
      expect(parsed.value!.url, 'wss://mac.example/v1/session');
      expect(parsed.value!.token, validToken);
      expect(parsed.value!.platform, DesktopPlatform.macos);
    });

    test('rejects bad scheme, insecure remote ws://, and unsupported platform', () {
      expect(PairingUriParser.parse('https://example.com').isOk, isFalse);
      expect(
        PairingUriParser.parse(
          'freefall://pair?url=ws%3A%2F%2F10.0.0.5%3A8765&token=$validToken',
        ).isOk,
        isFalse,
      );
      expect(
        PairingUriParser.parse(
          'freefall://pair?url=wss%3A%2F%2Fhost%2Fv1%2Fsession&token=$validToken&platform=android',
        ).isOk,
        isFalse,
      );
    });
  });
}
