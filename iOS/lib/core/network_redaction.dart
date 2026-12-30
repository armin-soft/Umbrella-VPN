String redactNetworkSecrets(String input, {Iterable<String> knownSecrets = const <String>[]}) {
  String result = input.replaceAllMapped(
    RegExp(
      r'("(?:license-key|web-secret|private_key|private-key|lan-sharing-password|password|passwd|secret|token|access-token|refresh-token|api-key|api_key|authorization|cookie|uuid|psk|pre-shared-key)"\s*:\s*)"(?:\\.|[^"\\])*"',
      caseSensitive: false,
    ),
    (Match match) => '${match.group(1)}"[redacted]"',
  );
  result = result.replaceAllMapped(
    RegExp(
      r"'(?:license-key|web-secret|private_key|private-key|password|passwd|secret|token|access-token|refresh-token|api-key|api_key|authorization|cookie|uuid|psk|pre-shared-key)'\s*:\s*'(?:\\.|[^'\\])*'",
      caseSensitive: false,
    ),
    (Match match) => "'[redacted]'",
  );
  result = result.replaceAllMapped(
    RegExp(
      r"\b(password|passwd|secret|token|api[-_]?key|license[-_]?key|web[-_]?secret|private[-_]?key|uuid|psk)\s*[:=]\s*'(?:\\.|[^'\\])*'",
      caseSensitive: false,
    ),
    (Match match) => "${match.group(1)}='[redacted]'",
  );
  result = result.replaceAllMapped(
    RegExp(r'([a-z][a-z0-9+.-]*://)[^/@\s:]+:[^/@\s]+@',
        caseSensitive: false),
    (Match match) => '${match.group(1)}[redacted]@',
  );
  result = result.replaceAllMapped(
    RegExp(r'\b(Bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false),
    (Match match) => '${match.group(1)}[redacted]',
  );
  result = result.replaceAllMapped(
    RegExp(
      r'\b(password|passwd|secret|token|api[-_]?key|license[-_]?key|web[-_]?secret)\s*[:=]\s*[^\s,;\]]+',
      caseSensitive: false,
    ),
    (Match match) => '${match.group(1)}=[redacted]',
  );
  for (final String secret in knownSecrets) {
    if (secret.isNotEmpty) result = result.replaceAll(secret, '[redacted]');
  }
  return result;
}
