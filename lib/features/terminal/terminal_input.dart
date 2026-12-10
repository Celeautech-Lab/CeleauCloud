/// How the consoles answer keys and clicks, the way Windows Terminal does.
/// Pure logic, tested without a screen.
library;

import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

enum TerminalKeyAction {
  /// Copy the selection to the clipboard (and drop the selection).
  copy,

  /// Paste the clipboard into the shell.
  paste,

  /// Not ours: the key goes to the shell as usual.
  none,
}

/// What a key press does in a console on Windows, Linux and Android (macOS
/// keeps Cmd+C / Cmd+V, where Ctrl+C is only ever the interrupt):
///
/// * Ctrl+C copies **when text is selected**; with nothing selected it is the
///   interrupt, sent to the shell. The interrupt is never lost: after the copy
///   the selection is gone, so the next Ctrl+C interrupts.
/// * Ctrl+Shift+C always copies and never reaches the shell.
/// * Ctrl+V and Ctrl+Shift+V always paste.
TerminalKeyAction terminalKeyAction({
  required LogicalKeyboardKey key,
  required bool control,
  required bool shift,
  required bool alt,
  required bool meta,
  required bool hasSelection,
}) {
  if (!control || alt || meta) return TerminalKeyAction.none;
  if (key == LogicalKeyboardKey.keyC) {
    return shift || hasSelection
        ? TerminalKeyAction.copy
        : TerminalKeyAction.none;
  }
  if (key == LogicalKeyboardKey.keyV) return TerminalKeyAction.paste;
  return TerminalKeyAction.none;
}

/// A right click: copies when text is selected, pastes otherwise.
TerminalKeyAction rightClickAction({required bool hasSelection}) =>
    hasSelection ? TerminalKeyAction.copy : TerminalKeyAction.paste;

/// Counts clicks that follow each other closely: 1 (single), 2 (double: a
/// word), 3 (triple: a line). A fourth click starts again at one.
class ClickCounter {
  ClickCounter({
    this.interval = const Duration(milliseconds: 500),
    this.slop = 8,
  });

  final Duration interval;

  /// How far the pointer may move between two clicks of a series (pixels).
  final double slop;

  int _count = 0;
  DateTime? _at;
  Offset? _where;

  int register(DateTime at, Offset where) {
    final close =
        _at != null &&
        at.difference(_at!) <= interval &&
        (where - _where!).distance <= slop;
    _count = close && _count < 3 ? _count + 1 : 1;
    _at = at;
    _where = where;
    return _count;
  }
}

/// The screen rows of the line holding [row], when a long line wraps over
/// several rows (a triple click takes the whole line, not one row of it).
({int top, int bottom}) lineRows(Buffer buffer, int row) {
  final last = buffer.lines.length - 1;
  var top = row.clamp(0, last);
  var bottom = top;
  while (top > 0 && buffer.lines[top].isWrapped) {
    top--;
  }
  while (bottom < last && buffer.lines[bottom + 1].isWrapped) {
    bottom++;
  }
  return (top: top, bottom: bottom);
}

/// Selects the whole line at [row] (see [lineRows]).
void selectLine(Terminal terminal, TerminalController controller, int row) {
  final rows = lineRows(terminal.buffer, row);
  controller.setSelection(
    terminal.buffer.createAnchor(0, rows.top),
    terminal.buffer.createAnchor(terminal.viewWidth, rows.bottom),
    mode: SelectionMode.line,
  );
}
