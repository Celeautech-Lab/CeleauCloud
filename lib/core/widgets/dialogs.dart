import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/ssh/ssh_errors.dart';
import '../theme/app_theme.dart';

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  IconData? icon,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: icon == null ? null : Icon(icon),
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Strict confirmation: the user must type [phrase] exactly.
Future<bool> typedConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String phrase,
  String confirmLabel = 'Confirm',
  Widget? details,
  TextCapitalization capitalization = TextCapitalization.characters,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _TypedConfirm(
      title: title,
      message: message,
      phrase: phrase,
      confirmLabel: confirmLabel,
      details: details,
      capitalization: capitalization,
    ),
  );
  return result ?? false;
}

class _TypedConfirm extends StatefulWidget {
  const _TypedConfirm({
    required this.title,
    required this.message,
    required this.phrase,
    required this.confirmLabel,
    required this.capitalization,
    this.details,
  });

  final String title;
  final String message;
  final String phrase;
  final String confirmLabel;
  final TextCapitalization capitalization;

  /// Shown between the message and the field to type in.
  final Widget? details;

  @override
  State<_TypedConfirm> createState() => _TypedConfirmState();
}

class _TypedConfirmState extends State<_TypedConfirm> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _matches => _controller.text == widget.phrase;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, size: 32),
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
         child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            if (widget.details != null) ...[
              const SizedBox(height: 12),
              widget.details!,
            ],
            const SizedBox(height: 16),
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Type '),
                  TextSpan(
                    text: widget.phrase,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const TextSpan(text: ' to confirm.'),
                ],
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: widget.capitalization,
              decoration: InputDecoration(hintText: widget.phrase),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (_matches) Navigator.pop(context, true);
              },
            ),
          ],
         ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _matches ? () => Navigator.pop(context, true) : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Asks for a single value. Returns null when cancelled.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? label,
  String? hint,
  String? helper,
  String initial = '',
  bool obscure = false,
  bool multiline = false,
  bool monospace = false,

  /// Visible but secret input (pasted private key): no suggestions and no
  /// keyboard learning. Implied by [obscure].
  bool sensitive = false,
  TextInputType? keyboardType,
  String? Function(String value)? validator,
  String confirmLabel = 'Save',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PromptDialog(
      title: title,
      label: label,
      hint: hint,
      helper: helper,
      initial: initial,
      obscure: obscure,
      multiline: multiline,
      monospace: monospace,
      sensitive: sensitive || obscure,
      keyboardType: keyboardType,
      validator: validator,
      confirmLabel: confirmLabel,
    ),
  );
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.label,
    required this.hint,
    required this.helper,
    required this.initial,
    required this.obscure,
    required this.multiline,
    required this.monospace,
    required this.sensitive,
    required this.keyboardType,
    required this.validator,
    required this.confirmLabel,
  });

  final String title;
  final String? label;
  final String? hint;
  final String? helper;
  final String initial;
  final bool obscure;
  final bool multiline;
  final bool monospace;
  final bool sensitive;
  final TextInputType? keyboardType;
  final String? Function(String value)? validator;
  final String confirmLabel;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;
  bool _visible = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text;
    final error = widget.validator?.call(value);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: widget.multiline ? 640 : 440,
          minWidth: 300,
        ),
        child: TextField(
          controller: _controller,
          autofocus: true,
          obscureText: widget.obscure && !_visible,
          autocorrect: false,
          enableSuggestions: !widget.sensitive,
          enableIMEPersonalizedLearning: !widget.sensitive,
          keyboardType: widget.multiline
              ? TextInputType.multiline
              : widget.keyboardType,
          minLines: widget.multiline ? 8 : 1,
          maxLines: widget.multiline ? 14 : 1,
          style: widget.monospace ? AppTheme.mono(context, size: 12) : null,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            helperText: widget.helper,
            helperMaxLines: 4,
            errorText: _error,
            errorMaxLines: 3,
            suffixIcon: widget.obscure
                ? IconButton(
                    tooltip: _visible ? 'Hide' : 'Show',
                    icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setState(() => _visible = !_visible),
                  )
                : null,
          ),
          onSubmitted: widget.multiline ? null : (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

void showSnack(BuildContext context, String message, {SnackBarAction? action}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: action,
        // A snack bar with an action would otherwise stay on screen for ever.
        persist: false,
        duration: Duration(seconds: action == null ? 4 : 8),
      ),
    );
}

/// Shows an error in plain language (with details for long messages).
Future<void> showErrorDialog(
  BuildContext context,
  Object error, {
  String title = 'Something went wrong',
}) {
  final text = describeError(error);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.error_outline, size: 32),
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 360),
        child: SingleChildScrollView(child: SelectableText(text)),
      ),
      actions: [
        TextButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: text)),
          child: const Text('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// Shows a block of (monospace) text with a copy button.
Future<void> showTextDialog(
  BuildContext context, {
  required String title,
  required String text,
  String? intro,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 420),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (intro != null) ...[Text(intro), const SizedBox(height: 12)],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SelectableText(
                  text,
                  style: AppTheme.mono(context, size: 12),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            showSnack(context, 'Copied to clipboard');
          },
          child: const Text('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// Runs [action] with a blocking progress dialog; shows errors in a dialog.
/// Returns the result, or null on failure.
Future<T?> runWithProgress<T>(
  BuildContext context,
  String message,
  Future<T> Function() action, {
  String errorTitle = 'Operation failed',
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 18),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    ),
  ).whenComplete(() => open = false));
  try {
    final result = await action();
    if (open) navigator.pop();
    return result;
  } catch (e) {
    if (open) navigator.pop();
    if (context.mounted) await showErrorDialog(context, e, title: errorTitle);
    return null;
  }
}
