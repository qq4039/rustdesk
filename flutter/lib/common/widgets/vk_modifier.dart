// Shared state between the virtual-key overlay and the canvas touch layer.
//
// When the user holds the virtual mouse-icon key, this state is raised. A
// tap on the remote canvas while the key is held is translated into a right
// mouse button click instead of the normal left click.
//
// NetEase UU tracks the *pointer id* of the finger that pressed the key
// (`VKWidget.k:I`, matched with `MotionEvent.getPointerId`) instead of a
// plain boolean. That distinction matters with several fingers on the
// screen: with a boolean, lifting *any* finger clears the modifier, so the
// second finger's tap on the canvas no longer produces a right click.
//
// We therefore keep the id of the pointer that holds the key and only clear
// the modifier when that very pointer goes up.

import 'dart:ui' show Offset;

/// Pointer id of the finger currently holding the virtual mouse-icon key.
/// -1 means no finger holds it.
int vkRightClickModifierPointer = -1;

/// True while the virtual "mouse icon" key is physically held down.
bool get vkRightClickModifierHeld => vkRightClickModifierPointer >= 0;

/// Raise the modifier for the finger with the given [pointer] id.
void vkHoldRightClickModifier(int pointer) {
  vkRightClickModifierPointer = pointer;
}

/// Clear the modifier, but only if the finger that raised it ([pointer]) is
/// the one that is being lifted. Any other finger leaving the screen must
/// not cancel the modifier.
void vkReleaseRightClickModifier(int pointer) {
  if (vkRightClickModifierPointer == pointer) {
    vkRightClickModifierPointer = -1;
  }
}

/// Clear the modifier unconditionally (e.g. when the overlay is disposed).
void vkResetRightClickModifier() {
  vkRightClickModifierPointer = -1;
}

/// Set when the overlay already sent a right click for the current tap, so
/// that the canvas tap handler knows to suppress the normal left click.
///
/// The overlay observes raw pointer events (a full-screen Listener) instead
/// of relying on the canvas' tap gesture recognizer: with one finger already
/// held on the mouse icon, the second finger's tap is not always recognised
/// as a tap by the canvas, which is why the right click never arrived.
bool vkRightClickConsumed = false;

/// Mark the current tap as already handled by a right click.
void vkConsumeRightClick() {
  vkRightClickConsumed = true;
}

/// Read and clear the "right click already sent" flag.
bool vkTakeRightClickConsumed() {
  final consumed = vkRightClickConsumed;
  vkRightClickConsumed = false;
  return consumed;
}

/// Hit test for the virtual keys.
///
/// The overlay publishes a function that tells whether a position is on top
/// of a virtual key. The canvas input layer uses it to ignore gestures that
/// start on a virtual key: dragging a key (repositioning it in edit mode, or
/// a press-and-drag mouse button) must not be mistaken for a canvas gesture.
///
/// The position is in the *local* coordinate space of the canvas (the same
/// space the canvas gesture layer reports its pointer events in), because the
/// overlay is laid out inside the canvas widget.
///
/// The function is set while the overlay is built and cleared when the
/// overlay is disabled or disposed, so it is null when there are no keys.
bool Function(Offset localPosition)? vkHitTestVirtualKey;

/// Hit test for the overlay's own UI (the floating edit toolbar, the
/// per-key adjustment panel and the virtual keys themselves).
///
/// The panel is drawn on top of the remote canvas, but the canvas gesture
/// layer is an *ancestor* of the overlay, so it still receives the pointer
/// events. Without this hit test, tapping a slider or a button of the
/// floating menu would also click the remote screen.
///
/// Same contract as [vkHitTestVirtualKey]: the position is in the canvas'
/// local coordinate space (the overlay is laid out inside the canvas widget,
/// so the two spaces are identical), and the function is null when the
/// overlay is disabled or has no floating menu.
bool Function(Offset localPosition)? vkHitTestOverlayUi;

// ---------------------------------------------------------------------------
// Held modifier keys
// ---------------------------------------------------------------------------

/// Labels of the virtual modifier keys (ctrl / shift / alt / meta) that are
/// currently held down.
///
/// The overlay keeps a real key-down event on the peer while the key is
/// held, so a following tap on the canvas becomes a *modified* click
/// (ctrl+click, shift+click, ...).
final Set<String> vkHeldModifierLabels = <String>{};

/// True while at least one virtual modifier key is held down.
bool get vkModifierHeld => vkHeldModifierLabels.isNotEmpty;

// ---------------------------------------------------------------------------
// Canvas click suppression
// ---------------------------------------------------------------------------

/// Set when the overlay already sent the click for the current tap, so the
/// canvas tap handler knows to suppress its own (left) click.
///
/// This is the generic counterpart of [vkRightClickConsumed]: it is used
/// when a virtual modifier key is held and the overlay itself moves the
/// mouse and sends the left click.
bool vkCanvasClickConsumed = false;

/// Mark the current tap as already handled by the overlay.
void vkConsumeCanvasClick() {
  vkCanvasClickConsumed = true;
}

/// Read and clear the "click already sent" flag.
bool vkTakeCanvasClickConsumed() {
  final consumed = vkCanvasClickConsumed;
  vkCanvasClickConsumed = false;
  return consumed;
}
