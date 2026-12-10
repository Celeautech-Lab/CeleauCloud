/// Returns an error message, or null when [name] is a valid file name.
String? validateFileName(String name) {
  final n = name.trim();
  if (n.isEmpty) return 'The name cannot be empty';
  if (n == '.' || n == '..') return 'Invalid name';
  if (n.contains('/') || n.contains(r'\')) return r'The name cannot contain "/" or "\"';
  if (n.contains('\u0000')) return 'Invalid character';
  if (n.length > 255) return 'The name is too long';
  return null;
}

/// [name], or "name (1).ext", "name (2).ext"... whichever is not in [taken].
String uniqueFileName(Set<String> taken, String name) {
  if (!taken.contains(name)) return name;
  final dot = name.lastIndexOf('.');
  final hasExt = dot > 0 && dot < name.length - 1;
  final base = hasExt ? name.substring(0, dot) : name;
  final ext = hasExt ? name.substring(dot) : '';
  for (var i = 1; ; i++) {
    final candidate = '$base ($i)$ext';
    if (!taken.contains(candidate)) return candidate;
  }
}
