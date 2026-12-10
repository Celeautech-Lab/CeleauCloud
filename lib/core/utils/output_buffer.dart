/// Accumulates streamed command output into display lines.
///
/// It understands what tools like `apt`, `snapraid` or `rsync --info=progress2`
/// print: carriage returns rewrite the current line (progress bars) and ANSI
/// escape sequences are removed. The number of kept lines is capped so that a
/// command printing for hours cannot exhaust memory.
class OutputBuffer {
  OutputBuffer({this.maxLines = 5000});

  final int maxLines;
  final List<String> _lines = <String>[];
  final StringBuffer _current = StringBuffer();
  bool _carriageReturn = false;
  int _droppedLines = 0;

  static final _ansi = RegExp(
    r'\x1B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\))',
  );

  /// Lines dropped from the top because of [maxLines].
  int get droppedLines => _droppedLines;

  /// Completed lines plus the line being written.
  List<String> get lines => [
    ..._lines,
    if (_current.isNotEmpty) _current.toString(),
  ];

  int get length => _lines.length + (_current.isNotEmpty ? 1 : 0);

  String get text => lines.join('\n');

  bool get isEmpty => _lines.isEmpty && _current.isEmpty;

  void add(String chunk) {
    final clean = chunk.replaceAll(_ansi, '');
    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      if (ch == '\n') {
        _pushLine();
      } else if (ch == '\r') {
        _carriageReturn = true;
      } else {
        if (_carriageReturn) {
          // A lone \r means "back to the start of the line": the next
          // characters overwrite it (progress output).
          _current.clear();
          _carriageReturn = false;
        }
        if (ch == '\b') {
          final s = _current.toString();
          _current
            ..clear()
            ..write(s.isEmpty ? '' : s.substring(0, s.length - 1));
        } else if (ch.codeUnitAt(0) >= 0x20 || ch == '\t') {
          _current.write(ch);
        }
      }
    }
  }

  /// Adds a full line of our own (status messages), on a fresh line.
  void addLine(String line) {
    if (_current.isNotEmpty) _pushLine();
    _lines.add(line);
    _trim();
  }

  void clear() {
    _lines.clear();
    _current.clear();
    _carriageReturn = false;
    _droppedLines = 0;
  }

  void _pushLine() {
    _lines.add(_current.toString());
    _current.clear();
    _carriageReturn = false;
    _trim();
  }

  void _trim() {
    final overflow = _lines.length - maxLines;
    if (overflow > 0) {
      _lines.removeRange(0, overflow);
      _droppedLines += overflow;
    }
  }
}
