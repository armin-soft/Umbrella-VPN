String displayOwnCoreOutput(String text, {required String engineId}) {
  if (engineId.isEmpty) return text;
  final pattern = RegExp(
    '\\b${RegExp.escape(engineId)}(?:[-_]?(?:core(?:engine)?|cli))?'
    r'(?:\.(?:dll|exe))?\b',
    caseSensitive: false,
  );
  return text.replaceAll(pattern, 'UmbrellaCore');
}
