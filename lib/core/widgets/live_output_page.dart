import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/ssh/remote_command.dart';
import '../../services/ssh/ssh_errors.dart';
import '../theme/app_theme.dart';
import '../utils/output_buffer.dart';
import 'dialogs.dart';

enum _RunState { starting, running, succeeded, failed, cancelled }

/// Full-screen viewer for a long-running remote command (apt upgrade,
/// snapraid sync, USB copy...) with live output, elapsed time, exit status,
/// stop and copy.
///
/// Leaving the page does not stop the command: its output keeps being
/// drained in the background and [onFinished] still runs (activity log).
class LiveOutputPage extends StatefulWidget {
  const LiveOutputPage({
    super.key,
    required this.title,
    required this.start,
    this.subtitle,
    this.onFinished,
    this.stopWarning,
    this.onStop,
    this.leaveWarning,
  });

  final String title;
  final String? subtitle;
  final Future<LiveCommand> Function() start;

  /// Called once with the exit code (null if unknown) when the command ends.
  final void Function(int? exitCode, bool cancelled, Object? error)? onFinished;

  /// When set, stopping asks for confirmation with this message.
  final String? stopWarning;

  /// How to ask the command to end by itself; it is then followed until it
  /// does. Without it, stopping closes the channel.
  final Future<void> Function()? onStop;

  /// When set, leaving while the command runs asks for confirmation.
  final String? leaveWarning;

  static Future<void> open(
    BuildContext context, {
    required String title,
    required Future<LiveCommand> Function() start,
    String? subtitle,
    void Function(int? exitCode, bool cancelled, Object? error)? onFinished,
    String? stopWarning,
    Future<void> Function()? onStop,
    String? leaveWarning,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => LiveOutputPage(
          title: title,
          subtitle: subtitle,
          start: start,
          onFinished: onFinished,
          stopWarning: stopWarning,
          onStop: onStop,
          leaveWarning: leaveWarning,
        ),
      ),
    );
  }

  @override
  State<LiveOutputPage> createState() => _LiveOutputPageState();
}

class _LiveOutputPageState extends State<LiveOutputPage> {
  final _buffer = OutputBuffer();
  final _scroll = ScrollController();
  final _stopwatch = Stopwatch();
  LiveCommand? _command;
  _RunState _state = _RunState.starting;
  int? _exitCode;
  String? _error;
  bool _follow = true;
  Timer? _ticker;
  bool _dirty = false;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      if (_dirty || _state == _RunState.running) {
        _dirty = false;
        setState(() {});
        _scrollToEnd();
      }
    });
  }

  Future<void> _run() async {
    _stopwatch.start();
    try {
      final command = await widget.start();
      _command = command;
      if (mounted) setState(() => _state = _RunState.running);
      // Not cancelled in dispose(): the remote process must be able to keep
      // writing even if the user leaves this page.
      command.output.listen(
        (chunk) {
          _buffer.add(chunk);
          _dirty = true;
        },
        onError: (Object e) {
          _buffer.addLine('[stream error] ${describeError(e)}');
          _dirty = true;
        },
      );
      final code = await command.exitCode;
      _stopwatch.stop();
      _exitCode = code;
      final cancelled = command.cancelled || (_stopping && code != 0);
      _state = cancelled
          ? _RunState.cancelled
          : (code == 0 ? _RunState.succeeded : _RunState.failed);
      _buffer.addLine('');
      _buffer.addLine(
        cancelled
            ? '— Stopped by user —'
            : '— Finished with exit code ${code ?? 'unknown'} —',
      );
      widget.onFinished?.call(code, cancelled, null);
    } catch (e) {
      _stopwatch.stop();
      _state = _RunState.failed;
      _error = describeError(e);
      _buffer.addLine(_error!);
      widget.onFinished?.call(null, false, e);
    }
    _dirty = true;
    if (mounted) setState(() {});
  }

  void _scrollToEnd() {
    if (!_follow || !_scroll.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _stop() async {
    final command = _command;
    if (command == null) return;
    if (widget.stopWarning != null) {
      final ok = await confirmDialog(
        context,
        title: 'Stop the command?',
        message: widget.stopWarning!,
        confirmLabel: 'Stop',
        icon: Icons.stop_circle_outlined,
      );
      if (!ok) return;
    }
    final stop = widget.onStop;
    if (stop == null) {
      await command.cancel();
      return;
    }
    setState(() => _stopping = true);
    try {
      await stop();
    } catch (e) {
      _buffer.addLine('[not stopped] ${describeError(e)}');
      if (mounted) setState(() => _stopping = false);
    }
  }

  Future<void> _confirmLeave() async {
    final leave = await confirmDialog(
      context,
      title: 'Leave this page?',
      message: widget.leaveWarning!,
      confirmLabel: 'Leave',
      icon: Icons.logout,
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  String get _elapsed {
    final d = _stopwatch.elapsed;
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running = _state == _RunState.running || _state == _RunState.starting;
    final lines = _buffer.lines;
    final (statusIcon, statusText) = switch (_state) {
      _RunState.starting => (Icons.hourglass_top, 'Starting…'),
      _RunState.running => (Icons.sync, 'Running · $_elapsed'),
      _RunState.succeeded => (Icons.check_circle, 'Completed · $_elapsed'),
      _RunState.failed => (
        Icons.error,
        _error != null ? 'Failed' : 'Failed (exit code ${_exitCode ?? '?'}) · $_elapsed',
      ),
      _RunState.cancelled => (Icons.stop_circle, 'Stopped · $_elapsed'),
    };

    return PopScope(
      canPop: widget.leaveWarning == null || !running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmLeave());
      },
      child: Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title),
            if (widget.subtitle != null)
              Text(
                widget.subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _follow ? 'Auto-scroll on' : 'Auto-scroll off',
            icon: Icon(
              _follow ? Icons.vertical_align_bottom : Icons.pause_circle_outline,
            ),
            onPressed: () => setState(() => _follow = !_follow),
          ),
          IconButton(
            tooltip: 'Copy output',
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _buffer.text));
              showSnack(context, 'Output copied');
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                if (running)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(statusIcon, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    statusText,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (running)
                  OutlinedButton.icon(
                    onPressed: _command == null || _stopping ? null : _stop,
                    icon: const Icon(Icons.stop),
                    label: Text(_stopping ? 'Stopping…' : 'Stop'),
                  )
                else
                  FilledButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Close'),
                  ),
              ],
            ),
          ),
          if (_buffer.droppedLines > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '${_buffer.droppedLines} earlier lines hidden',
                style: theme.textTheme.bodySmall,
              ),
            ),
          Expanded(
            child: SelectionArea(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                itemCount: lines.length,
                itemBuilder: (context, i) => Text(
                  lines[i].isEmpty ? ' ' : lines[i],
                  style: AppTheme.mono(context, size: 12.5),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
