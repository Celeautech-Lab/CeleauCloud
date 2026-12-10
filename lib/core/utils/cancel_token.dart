/// Thrown by transfers when the user pressed "Cancel".
class TransferCancelled implements Exception {
  const TransferCancelled();
  @override
  String toString() => 'Cancelled';
}

/// Cooperative cancellation flag shared with a running transfer.
class CancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  void onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void throwIfCancelled() {
    if (_cancelled) throw const TransferCancelled();
  }
}
