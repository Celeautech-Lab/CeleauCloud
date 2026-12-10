import 'package:material_ui/material_ui.dart';

import '../../services/family/password.dart';

/// A new password typed twice, inside a [Form].
class PasswordPair extends StatefulWidget {
  const PasswordPair({
    super.key,
    required this.controller,
    this.label = 'Password',
    this.differentFrom,
    this.onSubmitted,
  });

  /// Holds the password once the form is valid.
  final TextEditingController controller;
  final String label;

  /// A password that must not be chosen again.
  final String Function()? differentFrom;
  final VoidCallback? onSubmitted;

  @override
  State<PasswordPair> createState() => _PasswordPairState();
}

class _PasswordPairState extends State<PasswordPair> {
  bool _visible = false;

  Widget _field({
    TextEditingController? controller,
    required String label,
    required String? Function(String) validator,
    VoidCallback? onSubmitted,
  }) => TextFormField(
    controller: controller,
    obscureText: !_visible,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    decoration: InputDecoration(
      labelText: label,
      suffixIcon: IconButton(
        tooltip: _visible ? 'Hide password' : 'Show password',
        icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
        onPressed: () => setState(() => _visible = !_visible),
      ),
    ),
    validator: (v) => validator(v ?? ''),
    onFieldSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _field(
        controller: widget.controller,
        label: widget.label,
        validator: (v) =>
            passwordRule(v) ??
            (v == widget.differentFrom?.call() ? 'Choose a new password' : null),
      ),
      const SizedBox(height: 12),
      _field(
        label: 'Type it again',
        validator: (v) => v == widget.controller.text
            ? null
            : 'The two passwords do not match',
        onSubmitted: widget.onSubmitted,
      ),
    ],
  );
}
