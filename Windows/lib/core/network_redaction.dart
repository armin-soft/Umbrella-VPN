String redactNetworkSecrets(String input, {Iterable<String> knownSecrets = const <String>[]}) {
  String result = input.replaceAllMapped(
    RegExp(
      r'("(?:license-key|web-secret|private_key|private-key|lan-sharing-password|password)"\s*:\s*)"(?:\\.|[^"\\])*"',
      caseSensitive: false,
    ),
    (Match match) => '${match.group(1)}"[redacted]"',
  );
  for (final String secret in knownSecrets) {
    if (secret.isNotEmpty) result = result.replaceAll(secret, '[redacted]');
  }
  return result;
}
