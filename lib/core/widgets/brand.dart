import 'package:material_ui/material_ui.dart';

import '../constants.dart';

/// The CeleauTech logo, tinted with the current foreground color so the same
/// black PNG works in light and dark mode. When the asset is missing, a drawn
/// monogram is shown instead (the app never crashes on a missing logo).
class BrandLogo extends StatelessWidget {
  const BrandLogo.wide({super.key, this.height = 30}) : _wide = true;
  const BrandLogo.square({super.key, this.height = 40}) : _wide = false;

  final double height;
  final bool _wide;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return Semantics(
      label: AppInfo.name,
      image: true,
      child: Image.asset(
        _wide ? AppAssets.logoWide : AppAssets.logoSquare,
        height: height,
        color: color,
        colorBlendMode: BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _wide
            ? _WideFallback(height: height)
            : Monogram(size: height),
      ),
    );
  }
}

/// Fallback mark: a bold "C" with a slash, echoing the CeleauTech logo.
class Monogram extends StatelessWidget {
  const Monogram({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).colorScheme.onSurface;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _MonogramPainter(fg)),
    );
  }
}

class _MonogramPainter extends CustomPainter {
  _MonogramPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.2;
    final rect = Rect.fromLTWH(s * 0.14, s * 0.14, s * 0.72, s * 0.72);
    canvas.drawArc(rect, 0.55, 5.2, false, stroke);
    final slash = Paint()
      ..color = color
      ..strokeWidth = s * 0.11
      ..strokeCap = StrokeCap.butt;
    canvas.drawLine(Offset(s * 0.95, s * 0.02), Offset(s * 0.35, s * 0.98), slash);
  }

  @override
  bool shouldRepaint(_MonogramPainter old) => old.color != color;
}

class _WideFallback extends StatelessWidget {
  const _WideFallback({required this.height});
  final double height;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Monogram(size: height),
        SizedBox(width: height * 0.3),
        Text(
          'CELEAUTECH',
          style: TextStyle(
            fontSize: height * 0.5,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.5,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

/// Square logo + "CeleauCloud" word mark (app bars on small screens).
class BrandTitle extends StatelessWidget {
  const BrandTitle({super.key, this.subtitle});

  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const BrandLogo.square(height: 26),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            subtitle ?? AppInfo.name,
            overflow: TextOverflow.ellipsis,
            style: theme.appBarTheme.titleTextStyle,
          ),
        ),
      ],
    );
  }
}
