/// App-wide constants. Nothing here is user specific: every host, user, key and
/// path is configured in the app and stored on the device.
abstract final class AppInfo {
  static const name = 'CeleauCloud';
  static const version = '3.1.0';
  static const license = 'PolyForm Noncommercial License 1.0.0';
  static const licenseUrl =
      'https://polyformproject.org/licenses/noncommercial/1.0.0';
  static const copyright = 'Copyright (c) 2026 Antoine Navarro EI';

  /// Commercial use requires a written agreement (see LICENSE).
  static const commercialContact =
      'Antoine Navarro EI — celeautech.contact@gmail.com';
  /// GitHub repository checked for updates (`owner/name`).
  static const repository = 'Celeautech-Lab/CeleauCloud';
  static const sourceUrl = 'https://github.com/$repository';
}

abstract final class AppAssets {
  static const logoWide = 'assets/images/logo_wide.png';
  static const logoSquare = 'assets/images/logo_square.png';
}

/// Breakpoints of the adaptive layout (logical pixels).
abstract final class Breakpoints {
  /// From this width on, a NavigationRail replaces the bottom NavigationBar.
  static const rail = 800.0;

  /// From this width on, the rail shows its labels.
  static const extendedRail = 1200.0;

  /// From this width on, dashboard / control cards are laid out in two columns.
  static const twoColumns = 900.0;
}

abstract final class Timeouts {
  static const connect = Duration(seconds: 8);
  static const auth = Duration(seconds: 15);
  static const command = Duration(seconds: 30);
  static const stats = Duration(seconds: 20);
}

/// Monospace font stack used by terminals, logs and command output.
const monoFontFamily = 'monospace';
const monoFontFallback = <String>[
  'JetBrains Mono',
  'Cascadia Mono',
  'Consolas',
  'Menlo',
  'DejaVu Sans Mono',
  'Roboto Mono',
  'Courier New',
];
