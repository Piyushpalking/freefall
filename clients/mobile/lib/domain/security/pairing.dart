import '../models/app_models.dart';

class ValidationResult<T> {
  const ValidationResult.ok(this.value) : error = null;
  const ValidationResult.err(this.error) : value = null;

  final T? value;
  final String? error;

  bool get isOk => error == null && value != null;
}

class ParsedPairingData {
  const ParsedPairingData({
    required this.name,
    required this.url,
    required this.token,
    this.platform = DesktopPlatform.auto,
    this.allowInsecureLan = false,
  });

  final String name;
  final String url;
  final String token;
  final DesktopPlatform platform;
  final bool allowInsecureLan;
}

/// Validates bearer tokens using the exact same rules as
/// `src/freefall/server/__init__.py:bearer_token()`.
class TokenValidator {
  static const int minLength = 32;

  static String? validate(String token, {bool required = true}) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      return required
          ? 'Bearer token is required for remote Freefall connections.'
          : null;
    }
    if (trimmed.length < minLength) {
      return 'Token must be at least $minLength characters (matching FREEFALL_MCP_TOKEN).';
    }
    for (final codeUnit in trimmed.codeUnits) {
      if (codeUnit < 0x21 || codeUnit > 0x7E) {
        return 'Token must contain only printable ASCII characters with no spaces.';
      }
    }
    return null;
  }
}

/// Enforces `wss://` transport security by default while allowing loopback
/// `ws://` (SSH tunnel / local dev) and explicit user opt-in LAN overrides.
class UrlPolicy {
  static bool isLoopbackHost(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '127.0.0.1' ||
        normalized == '::1' ||
        normalized == '[::1]') {
      return true;
    }
    return normalized.startsWith('127.');
  }

  static ValidationResult<Uri> validate(
    String rawUrl, {
    bool allowInsecureLan = false,
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return const ValidationResult.err('Server WebSocket URL is required.');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return const ValidationResult.err(
        'Enter a valid WebSocket URL (for example wss://host.example/v1/session).',
      );
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'wss' && scheme != 'ws') {
      return const ValidationResult.err(
        'URL scheme must be wss:// (recommended) or ws:// for loopback/LAN.',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      return const ValidationResult.err(
        'Do not embed credentials in the WebSocket URL; use the token field instead.',
      );
    }
    if (uri.queryParameters.keys.any(
      (k) => const {'token', 'key', 'api_key', 'access_token'}
          .contains(k.toLowerCase()),
    )) {
      return const ValidationResult.err(
        'Do not pass tokens in URL query parameters; use Authorization: Bearer.',
      );
    }

    final loopback = isLoopbackHost(uri.host);
    if (scheme == 'ws' && !loopback && !allowInsecureLan) {
      return const ValidationResult.err(
        'Non-loopback ws:// is blocked by default. Use wss:// (TLS proxy or Tailscale) '
        'or explicitly enable "Allow insecure LAN (ws://)".',
      );
    }

    final path = uri.path.isEmpty || uri.path == '/'
        ? '/v1/session'
        : uri.path;
    final normalized = uri.replace(path: path);
    return ValidationResult.ok(normalized);
  }
}

/// Parses user-supplied `freefall://pair?...` URIs without network calls.
///
/// Expected format:
/// `freefall://pair?url=wss%3A%2F%2Fhost%2Fv1%2Fsession&token=<32+ascii>&name=My+Mac&platform=macos`
class PairingUriParser {
  static ValidationResult<ParsedPairingData> parse(
    String rawUri, {
    bool allowInsecureLan = false,
  }) {
    final trimmed = rawUri.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'freefall' ||
        uri.host.toLowerCase() != 'pair') {
      return const ValidationResult.err(
        'Pairing URI must start with freefall://pair?url=...&token=...',
      );
    }

    final targetUrl = uri.queryParameters['url'] ?? '';
    final token = uri.queryParameters['token'] ?? '';
    final name = (uri.queryParameters['name'] ?? '').trim();
    final platformWire = uri.queryParameters['platform'];
    final rawAllowLan = uri.queryParameters['allow_insecure_lan'];
    final effectiveAllowLan = allowInsecureLan || rawAllowLan == '1';

    final urlCheck = UrlPolicy.validate(
      targetUrl,
      allowInsecureLan: effectiveAllowLan,
    );
    if (!urlCheck.isOk) {
      return ValidationResult.err(urlCheck.error);
    }

    final normalizedUrl = urlCheck.value!;
    final tokenRequired = !UrlPolicy.isLoopbackHost(normalizedUrl.host);
    final tokenError = TokenValidator.validate(token, required: tokenRequired);
    if (tokenError != null) {
      return ValidationResult.err(tokenError);
    }

    if (platformWire != null &&
        platformWire.isNotEmpty &&
        !const {'macos', 'windows', 'linux'}.contains(platformWire)) {
      return ValidationResult.err(
        'Unsupported desktop platform "$platformWire" for Freefall protocol v1.',
      );
    }

    return ValidationResult.ok(
      ParsedPairingData(
        name: name.isEmpty ? normalizedUrl.host : name,
        url: normalizedUrl.toString(),
        token: token.trim(),
        platform: DesktopPlatform.fromWire(platformWire),
        allowInsecureLan: effectiveAllowLan,
      ),
    );
  }
}
