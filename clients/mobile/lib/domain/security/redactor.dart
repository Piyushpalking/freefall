/// Redacts bearer tokens, API keys, and sensitive query parameters before text
/// enters logs, diagnostics buffers, or user-visible error messages.
class Redactor {
  Redactor() : _extraSecrets = <String>{};

  final Set<String> _extraSecrets;

  static final List<RegExp> _patterns = [
    RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false),
    RegExp(r'([?&](?:token|key|api_key|access_token)=)[^&\s]+',
        caseSensitive: false),
    RegExp(r'\bsk-[A-Za-z0-9_\-]{12,}'),
    RegExp(r'\bAIza[0-9A-Za-z\-_]{20,}'),
    RegExp(r'\bgh[pousr]_[A-Za-z0-9]{20,}'),
    RegExp(r'\bxox[baprs]-[A-Za-z0-9\-]{12,}'),
    RegExp(r'\b(?:FREEFALL_MCP_TOKEN|FREEFALL_OWNER_TOKEN)=\S+'),
  ];

  /// Registers a runtime secret (for example the active device bearer token)
  /// so it is scrubbed even if echoed verbatim by a server or transport error.
  void registerSecret(String? secret) {
    if (secret != null && secret.trim().length >= 8) {
      _extraSecrets.add(secret.trim());
    }
  }

  void clearSecrets() {
    _extraSecrets.clear();
  }

  String scrub(String input) {
    var out = input;
    for (final secret in _extraSecrets) {
      if (secret.isNotEmpty) {
        out = out.replaceAll(secret, '[REDACTED]');
      }
    }
    out = out.replaceAllMapped(_patterns[0], (_) => 'Bearer [REDACTED]');
    out = out.replaceAllMapped(
      _patterns[1],
      (match) => '${match.group(1)}[REDACTED]',
    );
    for (var i = 2; i < _patterns.length; i++) {
      out = out.replaceAll(_patterns[i], '[REDACTED]');
    }
    return out;
  }
}
