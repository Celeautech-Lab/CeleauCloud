import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/cloud/cloud_backend.dart';
import 'cloud_tiles.dart';

/// Data dragged with the mouse. Touch screens keep scrolling and long press
/// for the selection.
class MouseDraggable<T extends Object> extends Draggable<T> {
  MouseDraggable({
    super.key,
    required T data,
    required IconData icon,
    required String label,
    required super.child,
  }) : super(
         data: data,
         maxSimultaneousDrags: 1,
         dragAnchorStrategy: pointerDragAnchorStrategy,
         feedback: _Feedback(icon: icon, label: label),
       );

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => _MouseDragRecognizer()..onStart = onStart;
}

/// Cloud items being dragged.
class DraggableItems extends MouseDraggable<List<FbItem>> {
  DraggableItems({super.key, required List<FbItem> items, required super.child})
    : super(
        data: items,
        icon: iconForItem(items.first),
        label: items.length == 1 ? items.first.name : '${items.length} items',
      );
}

class _Feedback extends StatelessWidget {
  const _Feedback({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 4,
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 8),
            Text(label),
          ],
        ),
      ),
    );
  }
}

/// A click that moves by a few pixels stays a click.
class _MouseDragRecognizer extends MultiDragGestureRecognizer {
  _MouseDragRecognizer()
    : super(
        debugOwner: null,
        supportedDevices: const {PointerDeviceKind.mouse},
        allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
      );

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _MouseDragState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'mouse drag';
}

class _MouseDragState extends MultiDragPointerState {
  _MouseDragState(super.initialPosition, super.kind, super.gestureSettings);

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > 8) resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    starter(initialPosition);
  }
}

/// Moves dragged items into [folder] when dropped on [child].
class FolderDropTarget extends StatelessWidget {
  const FolderDropTarget({
    super.key,
    required this.folder,
    required this.onDrop,
    required this.child,
  });

  final String folder;
  final void Function(List<FbItem> items, String folder) onDrop;
  final Widget child;

  bool _accepts(List<FbItem> items) => items.every(
    (i) =>
        fbPath.dirname(i.path) != folder &&
        i.path != folder &&
        !fbPath.isWithin(i.path, folder),
  );

  @override
  Widget build(BuildContext context) => DragTarget<List<FbItem>>(
    onWillAcceptWithDetails: (d) => _accepts(d.data),
    onAcceptWithDetails: (d) => onDrop(d.data, folder),
    builder: (context, over, _) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: over.isEmpty
            ? null
            : Border.all(color: Theme.of(context).colorScheme.onSurface, width: 3),
      ),
      child: child,
    ),
  );
}
