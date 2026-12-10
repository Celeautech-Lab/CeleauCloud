import 'dart:io';
import 'dart:math';

import 'package:celeau_cloud/core/theme/app_theme.dart';
import 'package:celeau_cloud/features/terminal/terminal_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// WCAG contrast ratio.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}

const _white = Color(0xFFFFFFFF);
const _black = Color(0xFF000000);

void main() {
  for (final theme in [AppTheme.light(), AppTheme.dark()]) {
    final scheme = theme.colorScheme;
    final name = scheme.brightness.name;
    final dark = scheme.brightness == Brightness.dark;

    test('$name: the two colors of the design', () {
      expect(scheme.surface, dark ? AppTheme.ink : AppTheme.paper);
      expect(scheme.onSurface, dark ? AppTheme.paper : AppTheme.ink);
      expect(theme.scaffoldBackgroundColor, scheme.surface);
      for (final color in [
        scheme.surface,
        scheme.onSurface,
        scheme.surfaceContainerLowest,
        scheme.surfaceBright,
        scheme.shadow,
      ]) {
        expect(color, isNot(_white));
        expect(color, isNot(_black));
      }
    });

    test('$name: text is readable on every surface', () {
      final surfaces = [
        scheme.surface,
        scheme.surfaceDim,
        scheme.surfaceBright,
        scheme.surfaceContainerLow,
        scheme.surfaceContainer,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
        scheme.primaryContainer,
      ];
      for (final surface in surfaces) {
        for (final text in [scheme.onSurface, scheme.onSurfaceVariant]) {
          expect(_contrast(text, surface), greaterThanOrEqualTo(4.5),
              reason: '$text on $surface');
        }
      }
      expect(_contrast(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      // Borders of fields and buttons.
      expect(_contrast(scheme.outline, scheme.surface), greaterThanOrEqualTo(3));
    });

    test('$name: terminal colors are readable', () {
      final t = terminalTheme(scheme);
      final colors = {
        'foreground': t.foreground,
        if (!dark) 'black': t.black,
        'white': t.white,
        'red': t.red,
        'green': t.green,
        'yellow': t.yellow,
        'blue': t.blue,
        'magenta': t.magenta,
        'cyan': t.cyan,
        'brightBlack': t.brightBlack,
        'brightRed': t.brightRed,
        'brightGreen': t.brightGreen,
        'brightYellow': t.brightYellow,
        'brightBlue': t.brightBlue,
        'brightMagenta': t.brightMagenta,
        'brightCyan': t.brightCyan,
        'brightWhite': t.brightWhite,
      };
      final weak = {
        for (final e in colors.entries)
          if (_contrast(e.value, t.background) < 4.5)
            e.key: _contrast(e.value, t.background).toStringAsFixed(2),
      };
      expect(weak, isEmpty);
    });
  }

  test('no hardcoded white or black in the app', () {
    final forbidden = RegExp(r'Colors\.(white|black)|0xFF(FFFFFF|000000)\b');
    final found = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final (i, line) in file.readAsLinesSync().indexed)
            if (forbidden.hasMatch(line)) '${file.path}:${i + 1}',
    ];
    expect(found, isEmpty);
  });
}
