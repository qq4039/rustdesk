import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';

import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/input_model.dart';

import './gestures.dart';
import './vk_modifier.dart';

/// The levels of the v2 single finger interaction.
///
/// The level is resolved from the delay between the finger going down and
/// the finger starting to slide:
///   * slide right away               -> drag the screen (pan the canvas)
///   * press, then slide              -> hold the left mouse button and drag
///   * press, wait, then slide        -> move the mouse cursor
///   * long press (finger still)      -> hold the left mouse button; from
///                                        then on the finger only moves the
///                                        cursor, the left button stays down
///   * tap (no slide at all)          -> left mouse click
///
/// Declared at the top level because Dart does not allow enums inside a
/// class.
enum OneFingerGesture {
  none,
  dragScreen,
  dragWithButton,
  moveMouse,
  // The finger was held still long enough for the long press threshold: the
  // left mouse button is held down and the finger only moves the cursor
  // from now on.
  leftButtonHold,
}

class RawKeyFocusScope extends StatelessWidget {
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final InputModel inputModel;
  final Widget child;

  RawKeyFocusScope({
    this.focusNode,
    this.onFocusChange,
    required this.inputModel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // https://github.com/flutter/flutter/issues/154053
    final useRawKeyEvents = isLinux && !isWeb;
    // FIXME: On Windows, `AltGr` will generate `Alt` and `Control` key events,
    // while `Alt` and `Control` are separated key events for en-US input method.
    return FocusScope(
        autofocus: true,
        child: Focus(
            autofocus: true,
            canRequestFocus: true,
            focusNode: focusNode,
            onFocusChange: onFocusChange,
            onKey: useRawKeyEvents
                ? (FocusNode data, RawKeyEvent event) =>
                    inputModel.handleRawKeyEvent(event)
                : null,
            onKeyEvent: useRawKeyEvents
                ? null
                : (FocusNode node, KeyEvent event) =>
                    inputModel.handleKeyEvent(event),
            child: child));
  }
}

// For virtual mouse when using the mouse mode on mobile.
// Special hold-drag mode: one finger holds a button (left/right button), another finger pans.
// This flag is to override the scale gesture to a pan gesture.
bool isSpecialHoldDragActive = false;
// Cache the last focal point to calculate deltas in special hold-drag mode.
Offset _lastSpecialHoldDragFocalPoint = Offset.zero;

class RawTouchGestureDetectorRegion extends StatefulWidget {
  final Widget child;
  final FFI ffi;
  final bool isCamera;
  late final InputModel inputModel = ffi.inputModel;
  late final FfiModel ffiModel = ffi.ffiModel;

  RawTouchGestureDetectorRegion({
    required this.child,
    required this.ffi,
    this.isCamera = false,
  });

  @override
  State<RawTouchGestureDetectorRegion> createState() =>
      _RawTouchGestureDetectorRegionState();
}

/// touchMode only:
///   LongPress -> right click
///   OneFingerPan -> start/end -> left down start/end
///   onDoubleTapDown -> move to
///   onLongPressDown => move to
///
/// mouseMode only:
///   DoubleFiner -> right click
///   HoldDrag -> left drag
class _RawTouchGestureDetectorRegionState
    extends State<RawTouchGestureDetectorRegion> {
  Offset _cacheLongPressPosition = Offset(0, 0);
  // Timestamp of the last long press event.
  int _cacheLongPressPositionTs = 0;
  double _mouseScrollIntegral = 0; // mouse scroll speed controller
  double _scale = 1;

  // Workaround tap down event when two fingers are used to scale(mobile)
  TapDownDetails? _lastTapDownDetails;

  PointerDeviceKind? lastDeviceKind;

  // For touch mode, onDoubleTap
  // `onDoubleTap()` does not provide the position of the tap event.
  Offset _lastPosOfDoubleTapDown = Offset.zero;
  bool _touchModePanStarted = false;

  // v2 redefines the single finger interaction into a ladder of levels,
  // decided by the delay between the finger going down and the finger
  // starting to slide:
  //   * slide right away               -> drag the screen (pan the canvas)
  //   * press, then slide              -> hold the left mouse button and drag
  //   * press, wait, then slide        -> move the mouse cursor
  //   * long press (finger still)      -> hold the left mouse button and
  //                                        follow the finger with the cursor
  //   * tap (no slide at all)          -> left mouse click
  //
  // The two thresholds come from the timing UU uses:
  //   * 100 ms  - Flutter's kPressTimeout, i.e. when a press is recognised.
  //               A slide that starts before that is a plain slide.
  //   * 300 ms  - UU's "click time" window (`LYa/a.e()`, also used by its tap
  //               detector `LWa/b`). A slide that starts after that window is
  //               no longer a click, it moves the mouse instead.
  //
  // The long press (left mouse button) is driven by the ladder's own timer
  // (`kLongPressMs`), not by Flutter's long press recogniser: the recogniser
  // fires after 500ms, which is too early for the "press, wait, slide" level
  // (move the mouse) to be reachable. The raw pointer events keep working
  // regardless of the gesture arena, so the finger can still move the cursor
  // while the left button is held.
  //
  // The enum itself lives at the top level of the file: Dart does not allow
  // an enum to be declared inside a class.
  static const int kPressDelayMs = 100; // Flutter kPressTimeout
  static const int kClickTimeMs = 300; // UU's click time window
  // How long the finger has to rest before it counts as a long press
  // (=> hold the left mouse button). It is longer than kClickTimeMs, so
  // "press, wait, slide" (move the mouse) works for waits between 300ms and
  // kLongPressMs.
  static const int kLongPressMs = 800;
  // How far the finger has to travel before it counts as "the finger started
  // to slide". Small enough to detect the very beginning of the slide, big
  // enough that a resting finger does not trigger it by jitter.
  static const double kMoveStartSlop = 8.0;

  // Raw pointer bookkeeping. The tap recogniser cannot be used for this: when
  // the finger starts sliding the tap gesture is rejected by the arena, so its
  // onTapDown never fires and the elapsed time would always look like
  // "held long enough".
  //
  // All timestamps come from `PointerEvent.timeStamp`, the engine's monotonic
  // clock, so they are directly comparable with each other.
  int? _oneFingerPointer;
  int? _oneFingerDownMs;
  int? _oneFingerSlideMs;
  Offset? _oneFingerDownPos;
  // The finger slid during this gesture, so it must not end up as a click.
  // The flag is kept until the next pointer down, because the tap callback
  // may be invoked after the pointer up event was dispatched.
  bool _oneFingerSuppressTap = false;
  // The left mouse button is currently held down by the "drag with button"
  // level, so it has to be released when the gesture ends.
  bool _oneFingerMouseDown = false;
  // The arena long press recogniser won the gesture arena (after 500ms), so
  // the tap recogniser was rejected and no click will be sent by the arena.
  // The click has to be sent by the ladder instead.
  bool _oneFingerArenaLongPress = false;
  // The left mouse button is currently held down by the long press level.
  // It stays down while the finger moves (a left button drag) and is
  // released when the finger is lifted.
  bool _oneFingerLeftHoldDown = false;
  // The pending "press the left button" operation. The release has to wait
  // for it, otherwise the peer could receive the "up" before the "down".
  Future<void>? _oneFingerLeftHoldPress;
  // Fires when the finger has been resting for the long press duration.
  // The arena long press recogniser fires after 500ms, which is too early:
  // the "press, wait, slide" level (move the mouse) needs a longer delay
  // than that to be distinguishable from a long press. This timer therefore
  // decides when the left mouse button is pressed.
  Timer? _oneFingerLongPressTimer;
  // The gesture the current one finger interaction resolved to.
  OneFingerGesture _oneFingerGesture = OneFingerGesture.none;
  // All pointers currently on the screen. More than one means a multi finger
  // gesture, which cancels the single finger handling.
  final Set<int> _activePointers = <int>{};
  Offset _doubleFinerTapPosition = Offset.zero;

  // For mouse mode, we need to block the events when the cursor is in a blocked area.
  // So we need to cache the last tap down position.
  Offset? _lastTapDownPositionForMouseMode;
  // Cache global position for onTap (which lacks position info).
  Offset? _lastTapDownGlobalPosition;
  // Position of the last tap-down in canvas-local coordinates. `onTap()` does
  // not report a position, and the overlay hit test needs one to tell whether
  // the tap started on the floating menu.
  Offset? _lastTapDownLocalPosition;

  FFI get ffi => widget.ffi;
  FfiModel get ffiModel => widget.ffiModel;
  InputModel get inputModel => widget.inputModel;
  bool get handleTouch => (isDesktop || isWebDesktop) || ffiModel.touchMode;
  SessionID get sessionId => ffi.sessionId;
  bool get canvasLocked => isMobile && ffi.canvasModel.locked;

  @override
  Widget build(BuildContext context) {
    // v2 handles the single finger interaction from the raw pointer events
    // instead of the gesture arena:
    //   * the arena cannot tell us how long the finger rested before it
    //     started to slide (the tap recogniser is rejected as soon as the
    //     finger moves, so its onTapDown never fires);
    //   * the long press recogniser wins the arena after 500ms and would
    //     swallow all further pan updates, which is exactly what the
    //     "press, wait, then slide" level needs.
    // Raw pointer events are delivered no matter who wins the arena, so the
    // four levels can be decided reliably here.
    return Listener(
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: (e) {
        if (!isMobile) {
          // Desktop keeps the original gesture-arena driven behaviour.
          return;
        }
        // A pointer that goes down on a virtual key belongs to the overlay,
        // not to the canvas: dragging a key must not pan the remote screen.
        final hitTestKey = vkHitTestVirtualKey;
        if (hitTestKey != null && hitTestKey(e.localPosition)) {
          return;
        }
        // The floating edit menu (toolbar, adjustment panel, overflow menu)
        // is part of the overlay as well. Tapping or dragging it must never
        // start a canvas gesture: no screen pan, no mouse drag, no click.
        if (_isOnOverlayUi(e.localPosition)) {
          return;
        }
        _activePointers.add(e.pointer);
        // `Set` has no `size` getter (that is a `List` property); the number
        // of elements is `length`.
        if (_activePointers.length > 1) {
          // A second finger: this is a multi finger gesture. Give up the
          // single finger handling (and release the mouse button if we
          // already pressed it).
          _abortOneFingerGesture();
          return;
        }
        _oneFingerPointer = e.pointer;
        // e.timeStamp is a monotonic engine clock, consistent for all pointer
        // events of the same gesture.
        _oneFingerDownMs = e.timeStamp.inMilliseconds;
        _oneFingerSlideMs = null;
        _oneFingerDownPos = e.localPosition;
        _oneFingerGesture = OneFingerGesture.none;
        _oneFingerSuppressTap = false;
        // A new gesture starts: nothing may leak into it. In particular the
        // long press state of the previous gesture must not survive, otherwise
        // the next plain tap would send a second click.
        _oneFingerArenaLongPress = false;
        _armLongPressTimer();
      },
      onPointerMove: (e) {
        if (e.pointer != _oneFingerPointer) {
          return;
        }
        if (_oneFingerGesture == OneFingerGesture.leftButtonHold) {
          // The long press already won: the left mouse button is held down
          // and the finger only moves the cursor from now on. The level must
          // not be resolved again.
          _oneFingerSlideMs ??= e.timeStamp.inMilliseconds;
          _oneFingerSuppressTap = true;
          _onOneFingerSlide(e);
          return;
        }
        if (_oneFingerSlideMs != null) {
          _onOneFingerSlide(e);
          return;
        }
        final downPos = _oneFingerDownPos;
        if (downPos == null) {
          return;
        }
        if ((e.localPosition - downPos).distance <= kMoveStartSlop) {
          // Still within the slop: the finger has not started to slide yet.
          return;
        }
        _oneFingerSlideMs = e.timeStamp.inMilliseconds;
        final downMs = _oneFingerDownMs ?? _oneFingerSlideMs!;
        final heldMs = _oneFingerSlideMs! - downMs;
        if (heldMs < kPressDelayMs) {
          // Slid right away: drag the screen.
          _oneFingerGesture = OneFingerGesture.dragScreen;
        } else if (heldMs <= kClickTimeMs) {
          // Pressed, then slid: hold the left mouse button and drag.
          _oneFingerGesture = OneFingerGesture.dragWithButton;
        } else {
          // Pressed, waited, then slid: move the mouse cursor.
          _oneFingerGesture = OneFingerGesture.moveMouse;
        }
        // The finger slid, so this gesture must not end up as a click.
        _oneFingerSuppressTap = true;
        _startOneFingerGesture(e);
      },
      onPointerUp: (e) {
        _activePointers.remove(e.pointer);
        if (e.pointer != _oneFingerPointer) {
          return;
        }
        _endOneFingerGesture();
      },
      onPointerCancel: (e) {
        _activePointers.remove(e.pointer);
        if (e.pointer != _oneFingerPointer) {
          return;
        }
        _abortOneFingerGesture();
      },
      child: RawGestureDetector(
        child: widget.child,
        gestures: makeGestures(context),
      ),
    );
  }

  // The finger started to slide: start the action of the resolved level.
  Future<void> _startOneFingerGesture(PointerMoveEvent e) async {
    switch (_oneFingerGesture) {
      case OneFingerGesture.dragScreen:
        // Dragging the screen only pans the canvas, nothing to start.
        break;
      case OneFingerGesture.dragWithButton:
        // Press and hold the left mouse button, then drag with it.
        if (handleTouch) {
          // Put the remote cursor where the finger went down first, so the
          // drag starts from the pressed position.
          final downPos = _oneFingerDownPos;
          if (downPos != null) {
            await ffi.cursorModel.move(downPos.dx, downPos.dy);
          }
        }
        await inputModel.sendMouse('down', MouseButtons.left);
        _oneFingerMouseDown = true;
        break;
      case OneFingerGesture.leftButtonHold:
        // The left button is already held down (the long press started it).
        break;
      case OneFingerGesture.moveMouse:
      case OneFingerGesture.none:
        break;
    }
  }

  // The finger is sliding: apply the action of the resolved level.
  Future<void> _onOneFingerSlide(PointerMoveEvent e) async {
    switch (_oneFingerGesture) {
      case OneFingerGesture.dragScreen:
        if (canvasLocked) {
          return;
        }
        ffi.canvasModel.panX(e.delta.dx);
        ffi.canvasModel.panY(e.delta.dy);
        break;
      case OneFingerGesture.dragWithButton:
      case OneFingerGesture.moveMouse:
      case OneFingerGesture.leftButtonHold:
        if (handleTouch) {
          // Touch mode: the remote cursor follows the finger.
          await ffi.cursorModel.move(e.localPosition.dx, e.localPosition.dy);
        } else {
          // Mouse mode: move the remote cursor relatively.
          await ffi.cursorModel.updatePan(e.delta, e.localPosition, false);
        }
        break;
      case OneFingerGesture.none:
        break;
    }
  }

  // The finger was lifted: finish the action of the resolved level.
  Future<void> _endOneFingerGesture() async {
    if (_oneFingerMouseDown) {
      _oneFingerMouseDown = false;
      await inputModel.sendMouse('up', MouseButtons.left);
    }
    // The long press level holds the left mouse button down: release it.
    await _releaseLeftButton();
    // A press that was held long enough for the arena long press recogniser to
    // win never reaches the tap callback, so the click is sent here. This is
    // the case for a press between 500ms (arena long press) and 800ms (the
    // ladder's long press threshold): it is still a plain click.
    if (_oneFingerArenaLongPress &&
        _oneFingerGesture == OneFingerGesture.none &&
        !_oneFingerSuppressTap) {
      _oneFingerSuppressTap = true;
      // A virtual modifier key was held: the overlay already moved the mouse
      // and sent the click. Do not send a second one.
      if (!vkTakeCanvasClickConsumed()) {
        await _sendOneFingerClick();
      }
    }
    _resetOneFingerGesture();
  }

  // A plain single finger tap: left mouse click at the tap position.
  Future<void> _sendOneFingerClick() async {
    final downPos = _oneFingerDownPos;
    // A virtual modifier key (ctrl / shift / alt / meta) is held: the click
    // has to carry the modifier flags, so it is sent as one down+up pair
    // after moving the remote cursor to the tapped position.
    if (vkModifierHeld) {
      if (handleTouch && downPos != null) {
        await ffi.cursorModel.move(downPos.dx, downPos.dy);
      }
      await inputModel.tap(MouseButtons.left);
      return;
    }
    if (handleTouch) {
      if (downPos != null) {
        await ffi.cursorModel.move(downPos.dx, downPos.dy);
      }
      await inputModel.tapDown(MouseButtons.left);
      await inputModel.tapUp(MouseButtons.left);
    } else {
      await inputModel.tap(MouseButtons.left);
    }
  }

  // The gesture was cancelled (second finger, or the pointer was cancelled).
  Future<void> _abortOneFingerGesture() async {
    if (_oneFingerMouseDown) {
      _oneFingerMouseDown = false;
      await inputModel.sendMouse('up', MouseButtons.left);
    }
    // The long press level holds the left mouse button down: release it.
    await _releaseLeftButton();
    // A multi finger gesture must never end up as a click.
    _oneFingerSuppressTap = true;
    _resetOneFingerGesture();
  }

  void _resetOneFingerGesture() {
    _oneFingerPointer = null;
    _oneFingerDownMs = null;
    _oneFingerSlideMs = null;
    _oneFingerDownPos = null;
    _oneFingerGesture = OneFingerGesture.none;
    _oneFingerLongPressTimer?.cancel();
    _oneFingerLongPressTimer = null;
    _oneFingerLeftHoldPress = null;
  }

  // Arms the long press fallback timer. When it fires and the finger has not
  // moved at all, the left mouse button is pressed and held down.
  //
  // Flutter's long press recogniser does the same thing, but it can lose the
  // gesture arena (another recogniser may win it), in which case no long
  // press is reported at all. This timer works independently of the arena.
  void _armLongPressTimer() {
    _oneFingerLongPressTimer?.cancel();
    _oneFingerLongPressTimer = Timer(
        const Duration(milliseconds: kLongPressMs), _onLongPressTimeout);
  }

  void _onLongPressTimeout() {
    _oneFingerLongPressTimer = null;
    if (!isMobile) {
      return;
    }
    // Only the tracked pointer, and only when nothing else happened yet.
    if (_oneFingerPointer == null ||
        _oneFingerGesture != OneFingerGesture.none ||
        _oneFingerSlideMs != null) {
      return;
    }
    _beginLeftButtonHold();
  }

  // Press and hold the left mouse button. The finger may keep moving
  // afterwards: it then drags with the left button held (the cursor follows
  // the finger), and the button is released when the finger is lifted.
  Future<void> _beginLeftButtonHold() async {
    if (_oneFingerLeftHoldDown) {
      return;
    }
    final downPos = _oneFingerDownPos;
    if (downPos == null) {
      return;
    }
    // The long press is a level of its own: the left button is held down
    // and the finger only moves the cursor from now on.
    _oneFingerGesture = OneFingerGesture.leftButtonHold;
    // A long press must never end up as a left click.
    _oneFingerSuppressTap = true;
    _oneFingerLeftHoldDown = true;
    // The press future is stored before the first await, so that a release
    // that happens in the meantime still waits for the "down".
    _oneFingerLeftHoldPress = _pressLeftButton(downPos);
    await _oneFingerLeftHoldPress;
  }

  // Moves the remote cursor to the pressed position and presses the left
  // mouse button down.
  Future<void> _pressLeftButton(Offset downPos) async {
    // Put the remote cursor where the finger went down first, so the drag
    // starts from the pressed position.
    if (handleTouch) {
      await ffi.cursorModel.move(downPos.dx, downPos.dy);
    }
    await inputModel.sendMouse('down', MouseButtons.left);
  }

  // Release the left mouse button (if it is held down).
  Future<void> _releaseLeftButton() async {
    if (!_oneFingerLeftHoldDown) {
      return;
    }
    _oneFingerLeftHoldDown = false;
    final press = _oneFingerLeftHoldPress;
    _oneFingerLeftHoldPress = null;
    if (press != null) {
      // Make sure the "down" reached the peer before the "up".
      await press;
    }
    await inputModel.sendMouse('up', MouseButtons.left);
  }

  bool isNotTouchBasedDevice() {
    return !kTouchBasedDeviceKinds.contains(lastDeviceKind);
  }

  /// True when [localPosition] lies on the virtual-key overlay's own UI: a
  /// virtual key, the floating edit toolbar, the per-key adjustment panel or
  /// the overflow menu.
  ///
  /// The overlay is drawn on top of the remote canvas, but this gesture layer
  /// is an *ancestor* of the overlay and still receives its pointer events.
  /// Without this hit test, tapping a button of the floating menu also clicks
  /// the remote screen.
  bool _isOnOverlayUi(Offset localPosition) {
    final hitTest = vkHitTestOverlayUi;
    if (hitTest == null) return false;
    return hitTest(localPosition);
  }

  // Mobile, mouse mode.
  // Check if should block the mouse tap event (`_lastTapDownPositionForMouseMode`).
  bool shouldBlockMouseModeEvent() {
    return _lastTapDownPositionForMouseMode != null &&
        ffi.cursorModel.shouldBlock(_lastTapDownPositionForMouseMode!.dx,
            _lastTapDownPositionForMouseMode!.dy);
  }

  onTapDown(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    _lastTapDownGlobalPosition = d.globalPosition;
    _lastTapDownLocalPosition = d.localPosition;
    if (isNotTouchBasedDevice()) {
      return;
    }
    // The tap belongs to the virtual-key overlay (floating menu or a virtual
    // key): it must not click the remote screen.
    if (_isOnOverlayUi(d.localPosition)) {
      _lastTapDownDetails = null;
      return;
    }
    if (handleTouch) {
      _lastPosOfDoubleTapDown = d.localPosition;
      // Desktop or mobile "Touch mode"
      _lastTapDownDetails = d;
    } else {
      _lastTapDownPositionForMouseMode = d.localPosition;
    }
  }

  onTapUp(TapUpDetails d) async {
    // The finger slid during this gesture: the single finger ladder already
    // performed the action (drag the screen / drag with button / move the
    // mouse), so this must not become a click.
    if (_oneFingerSuppressTap) {
      _lastTapDownDetails = null;
      return;
    }
    final TapDownDetails? lastTapDownDetails = _lastTapDownDetails;
    _lastTapDownDetails = null;
    if (isNotTouchBasedDevice()) {
      return;
    }
    // The tap belongs to the virtual-key overlay: ignore it completely.
    final downLocal = _lastTapDownLocalPosition;
    if (_isOnOverlayUi(d.localPosition) ||
        (downLocal != null && _isOnOverlayUi(downLocal))) {
      return;
    }
    // Filter duplicate touch tap events on iOS (Magic Mouse issue).
    if (inputModel.shouldIgnoreTouchTap(d.globalPosition)) {
      return;
    }
    // The virtual-key overlay already sent a right click for this tap
    // (mouse-icon held + tap on the canvas). Suppress the normal left click.
    if (vkTakeRightClickConsumed()) {
      return;
    }
    // The overlay already sent the click for this tap (a virtual modifier key
    // was held). Suppress the normal left click.
    if (vkTakeCanvasClickConsumed()) {
      return;
    }
    // A virtual modifier key (ctrl / shift / alt / meta) is held: the tap
    // becomes a left click that carries the modifier. Move the mouse to the
    // tapped position first, so the click lands where the user tapped.
    if (vkModifierHeld) {
      if (handleTouch) {
        await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
      }
      await inputModel.tap(MouseButtons.left);
      return;
    }
    // Virtual-key mouse-icon modifier held: tap = right click. onTap() below
    // is told to suppress its left click, so this fires exactly once.
    if (vkRightClickModifierHeld) {
      if (handleTouch) {
        await ffi.cursorModel
            .move(d.localPosition.dx, d.localPosition.dy);
      }
      await inputModel.tap(MouseButtons.right);
      return;
    }
    if (handleTouch) {
      final isMoved =
          await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
      if (isMoved) {
        // If pan already handled 'down', don't send it again.
        if (lastTapDownDetails != null && !_touchModePanStarted) {
          await inputModel.tapDown(MouseButtons.left);
        }
        await inputModel.tapUp(MouseButtons.left);
      }
    }
  }

  onTap() async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    // The finger slid during this gesture: not a click.
    if (_oneFingerSuppressTap) {
      return;
    }
    // The tap belongs to the virtual-key overlay: ignore it.
    final downLocal = _lastTapDownLocalPosition;
    if (downLocal != null && _isOnOverlayUi(downLocal)) {
      return;
    }
    // Filter duplicate touch tap events on iOS (Magic Mouse issue).
    final lastPos = _lastTapDownGlobalPosition;
    if (lastPos != null && inputModel.shouldIgnoreTouchTap(lastPos)) {
      return;
    }
    // The virtual-key overlay already sent a right click for this tap
    // (mouse-icon held + tap on the canvas). Suppress the normal left click.
    if (vkTakeRightClickConsumed()) {
      return;
    }
    // The overlay already sent the click (a virtual modifier key was held).
    if (vkTakeCanvasClickConsumed()) {
      return;
    }
    // A virtual modifier key is held: the click was already sent by onTapUp;
    // just suppress the normal left click here (mouse mode).
    if (vkModifierHeld) {
      return;
    }
    // Virtual-key mouse-icon modifier held: the right click was already sent
    // by onTapUp; just suppress the normal left click here (mouse mode).
    if (vkRightClickModifierHeld) {
      return;
    }
    if (!handleTouch) {
      // Cannot use `_lastTapDownDetails` because Flutter calls `onTapUp` before `onTap`, clearing the cached details.
      // Using `_lastTapDownPositionForMouseMode` instead.
      if (shouldBlockMouseModeEvent()) {
        return;
      }
      // Mobile, "Mouse mode"
      await inputModel.tap(MouseButtons.left);
    }
  }

  onDoubleTapDown(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    if (handleTouch) {
      _lastPosOfDoubleTapDown = d.localPosition;
      await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
    } else {
      _lastTapDownPositionForMouseMode = d.localPosition;
    }
  }

  onDoubleTap() async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(_lastPosOfDoubleTapDown)) {
      return;
    }
    if (ffiModel.touchMode && ffi.cursorModel.lastIsBlocked) {
      return;
    }
    if (handleTouch &&
        !ffi.cursorModel.isInRemoteRect(_lastPosOfDoubleTapDown)) {
      return;
    }
    // Check if the position is in a blocked area when using the mouse mode.
    if (!handleTouch) {
      if (shouldBlockMouseModeEvent()) {
        return;
      }
    }
    await inputModel.tap(MouseButtons.left);
    await inputModel.tap(MouseButtons.left);
  }

  onLongPressDown(LongPressDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    // v2, mobile: a long press holds the LEFT mouse button down. The finger
    // may keep moving afterwards: it then drags with the left button held
    // (the cursor follows the finger), and the button is released when the
    // finger is lifted.
    //
    // The left button is NOT started here: Flutter's long press recogniser
    // fires after 500 ms, which is too early for the "press, wait, slide"
    // level (move the mouse) to be reachable. The left button is started by
    // the ladder's own timer instead (see `_armLongPressTimer`), which runs
    // after `kLongPressMs`.
    //
    // What the arena recogniser does do is win the gesture arena, which
    // rejects the tap recogniser. So a press that is held long enough and
    // released without moving never reaches the tap callback, and the click
    // has to be sent by the ladder instead.
    if (isMobile) {
      // Remember it: the tap recogniser has been rejected by the arena, so
      // the click has to be sent by the ladder when the finger is lifted.
      _oneFingerArenaLongPress = true;
      return;
    }
    if (handleTouch) {
      _lastPosOfDoubleTapDown = d.localPosition;
      _cacheLongPressPosition = d.localPosition;
      if (!ffi.cursorModel.isInRemoteRect(d.localPosition)) {
        return;
      }
      _cacheLongPressPositionTs = DateTime.now().millisecondsSinceEpoch;
      if (ffiModel.isPeerMobile) {
        await ffi.cursorModel
            .move(_cacheLongPressPosition.dx, _cacheLongPressPosition.dy);
        await inputModel.tapDown(MouseButtons.left);
      }
    } else {
      _lastTapDownPositionForMouseMode = d.localPosition;
    }
  }

  onLongPressUp() async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    // v2, mobile: no left button is pressed by the long press, so no mouse
    // up must be sent either.
    if (isMobile) {
      return;
    }
    if (handleTouch) {
      await inputModel.tapUp(MouseButtons.left);
    }
  }

  // for mobiles
  onLongPress() async {
    // v2: single-finger long press no longer simulates a right click.
    // Kept as a no-op so the gesture arena behavior is unchanged.
    return;
  }

  onLongPressMoveUpdate(LongPressMoveUpdateDetails d) async {
    if (!ffiModel.isPeerMobile || isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    if (handleTouch) {
      if (!ffi.cursorModel.isInRemoteRect(d.localPosition)) {
        return;
      }
      await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
    }
  }

  onDoubleFinerTapDown(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    _doubleFinerTapPosition = d.localPosition;
    // ignore for desktop and mobile
  }

  onDoubleFinerTap(TapDownDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(_doubleFinerTapPosition)) {
      return;
    }

    // mobile mouse mode or desktop touch screen
    final isMobileMouseMode = isMobile && !ffiModel.touchMode;
    // We can't use `d.localPosition` here because it's always (0, 0) on desktop.
    final isDesktopInRemoteRect = (isDesktop || isWebDesktop) &&
        ffi.cursorModel.isInRemoteRect(_doubleFinerTapPosition);
    if (isMobileMouseMode || isDesktopInRemoteRect) {
      await inputModel.tap(MouseButtons.right);
    }
  }

  onHoldDragStart(DragStartDetails d) async {
    lastDeviceKind = d.kind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    if (!handleTouch) {
      if (isSpecialHoldDragActive) return;
      await inputModel.sendMouse('down', MouseButtons.left);
    }
  }

  onHoldDragUpdate(DragUpdateDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    if (!handleTouch) {
      if (isSpecialHoldDragActive) return;
      await ffi.cursorModel.updatePan(d.delta, d.localPosition, handleTouch);
    }
  }

  onHoldDragEnd(DragEndDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    if (!handleTouch) {
      await inputModel.sendMouse('up', MouseButtons.left);
    }
  }

  // v2: the single finger interaction on mobile is fully driven by the raw
  // pointer events in `build()` (see `_startOneFingerGesture` /
  // `_onOneFingerSlide`), so the gesture arena based one finger pan is not
  // used on mobile anymore. It is kept for desktop, where the arena
  // behaviour is unchanged.
  onOneFingerPanStart(BuildContext context, DragStartDetails d) async {
    if (isMobile) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    final TapDownDetails? lastTapDownDetails = _lastTapDownDetails;
    _lastTapDownDetails = null;
    lastDeviceKind = d.kind ?? lastDeviceKind;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (handleTouch) {
      if (lastTapDownDetails != null) {
        await ffi.cursorModel.move(lastTapDownDetails.localPosition.dx,
            lastTapDownDetails.localPosition.dy);
      }
      if (ffi.cursorModel.shouldBlock(d.localPosition.dx, d.localPosition.dy)) {
        return;
      }
      if (!ffi.cursorModel.isInRemoteRect(d.localPosition)) {
        return;
      }

      _touchModePanStarted = true;
      if (isDesktop || isWebDesktop) {
        ffi.cursorModel.trySetRemoteWindowCoords();
      }

      // Workaround for the issue that the first pan event is sent a long time after the start event.
      // If the time interval between the start event and the first pan event is less than 500ms,
      // we consider to use the long press position as the start position.
      //
      // TODO: We should find a better way to send the first pan event as soon as possible.
      if (DateTime.now().millisecondsSinceEpoch - _cacheLongPressPositionTs <
          500) {
        await ffi.cursorModel
            .move(_cacheLongPressPosition.dx, _cacheLongPressPosition.dy);
      }
      // In relative mouse mode, skip mouse down - only send movement via sendMobileRelativeMouseMove
      if (!inputModel.relativeMouseMode.value) {
        await inputModel.sendMouse('down', MouseButtons.left);
      }
      await ffi.cursorModel.move(d.localPosition.dx, d.localPosition.dy);
    } else {
      final offset = ffi.cursorModel.offset;
      final cursorX = offset.dx;
      final cursorY = offset.dy;
      final visible =
          ffi.cursorModel.getVisibleRect().inflate(1); // extend edges
      final size = MediaQueryData.fromView(View.of(context)).size;
      if (!visible.contains(Offset(cursorX, cursorY))) {
        await ffi.cursorModel.move(size.width / 2, size.height / 2);
      }
    }
  }

  onOneFingerPanUpdate(DragUpdateDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.localPosition)) {
      return;
    }
    if (ffi.cursorModel.shouldBlock(d.localPosition.dx, d.localPosition.dy)) {
      return;
    }
    // v2, mobile: handled by the raw pointer events in `build()`.
    if (isMobile) {
      return;
    }
    if (handleTouch && !_touchModePanStarted) {
      return;
    }
    // In relative mouse mode, send delta directly without position tracking.
    if (inputModel.relativeMouseMode.value) {
      await inputModel.sendMobileRelativeMouseMove(d.delta.dx, d.delta.dy);
    } else {
      await ffi.cursorModel.updatePan(d.delta, d.localPosition, handleTouch);
    }
  }

  onOneFingerPanEnd(DragEndDetails d) async {
    _touchModePanStarted = false;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (isDesktop || isWebDesktop) {
      ffi.cursorModel.clearRemoteWindowCoords();
    }
    // v2, mobile: handled by the raw pointer events in `build()`.
    if (isMobile) {
      return;
    }
    if (handleTouch) {
      // In relative mouse mode, skip mouse up - matches the skipped mouse down in onOneFingerPanStart
      if (!inputModel.relativeMouseMode.value) {
        await inputModel.sendMouse('up', MouseButtons.left);
      }
    }
  }

  // Reset `_touchModePanStarted` if the one-finger pan gesture is cancelled
  // or rejected by the gesture arena. Without this, the flag can remain
  // stuck in the "started" state and cause issues such as the Magic Mouse
  // double-click problem on iPad with magic mouse.
  onOneFingerPanCancel() {
    _touchModePanStarted = false;
  }

  // scale + pan event
  onTwoFingerScaleStart(ScaleStartDetails d) {
    _lastTapDownDetails = null;
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.focalPoint)) {
      return;
    }
    if (isSpecialHoldDragActive) {
      // Initialize the last focal point to calculate deltas manually.
      _lastSpecialHoldDragFocalPoint = d.focalPoint;
    }
  }

  onTwoFingerScaleUpdate(ScaleUpdateDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(d.focalPoint)) {
      return;
    }

    // If in special drag mode, perform a pan instead of a scale.
    if (isSpecialHoldDragActive) {
      // Calculate delta manually to avoid the jumpy behavior.
      final delta = d.focalPoint - _lastSpecialHoldDragFocalPoint;
      _lastSpecialHoldDragFocalPoint = d.focalPoint;
      await ffi.cursorModel.updatePan(delta * 2.0, d.focalPoint, handleTouch);
      return;
    }

    if (canvasLocked) return;

    if ((isDesktop || isWebDesktop)) {
      final scale = ((d.scale - _scale) * 1000).toInt();
      _scale = d.scale;

      if (scale != 0) {
        if (widget.isCamera) return;
        await bind.sessionSendPointer(
            sessionId: sessionId,
            msg: json.encode(
                PointerEventToRust(kPointerEventKindTouch, 'scale', scale)
                    .toJson()));
      }
    } else {
      // mobile
      ffi.canvasModel.updateScale(d.scale / _scale, d.focalPoint);
      _scale = d.scale;
      // v2: two-finger drag no longer pans the screen; single-finger drag
      // does that now (onOneFingerPanUpdate). Pinch zoom stays unchanged.
    }
  }

  onTwoFingerScaleEnd(ScaleEndDetails d) async {
    if (isNotTouchBasedDevice()) {
      return;
    }
    if (_isOnOverlayUi(_lastPosOfDoubleTapDown)) {
      return;
    }
    if ((isDesktop || isWebDesktop)) {
      if (widget.isCamera) return;
      await bind.sessionSendPointer(
          sessionId: sessionId,
          msg: json.encode(
              PointerEventToRust(kPointerEventKindTouch, 'scale', 0).toJson()));
    } else {
      // mobile
      _scale = 1;
      // No idea why we need to set the view style to "" here.
      // bind.sessionSetViewStyle(sessionId: sessionId, value: "");
    }
    if (!isSpecialHoldDragActive) {
      await inputModel.sendMouse('up', MouseButtons.left);
    }
  }

  get onHoldDragCancel => null;
  get onThreeFingerVerticalDragUpdate => ffi.ffiModel.isPeerAndroid
      ? null
      : (d) {
          _mouseScrollIntegral += d.delta.dy / 4;
          if (_mouseScrollIntegral > 1) {
            inputModel.scroll(1);
            _mouseScrollIntegral = 0;
          } else if (_mouseScrollIntegral < -1) {
            inputModel.scroll(-1);
            _mouseScrollIntegral = 0;
          }
        };

  makeGestures(BuildContext context) {
    return <Type, GestureRecognizerFactory>{
      // Official
      TapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(), (instance) {
        instance
          ..onTapDown = onTapDown
          ..onTapUp = onTapUp
          ..onTap = onTap;
      }),
      DoubleTapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
              () => DoubleTapGestureRecognizer(), (instance) {
        instance
          ..onDoubleTapDown = onDoubleTapDown
          ..onDoubleTap = onDoubleTap;
      }),
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(), (instance) {
        instance
          ..onLongPressDown = onLongPressDown
          ..onLongPressUp = onLongPressUp
          ..onLongPress = onLongPress
          ..onLongPressMoveUpdate = onLongPressMoveUpdate;
      }),
      // Customized
      HoldTapMoveGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<HoldTapMoveGestureRecognizer>(
              () => HoldTapMoveGestureRecognizer(),
              (instance) => instance
                ..onHoldDragStart = onHoldDragStart
                ..onHoldDragUpdate = onHoldDragUpdate
                ..onHoldDragCancel = onHoldDragCancel
                ..onHoldDragEnd = onHoldDragEnd),
      DoubleFinerTapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<DoubleFinerTapGestureRecognizer>(
              () => DoubleFinerTapGestureRecognizer(), (instance) {
        instance
          ..onDoubleFinerTap = onDoubleFinerTap
          ..onDoubleFinerTapDown = onDoubleFinerTapDown;
      }),
      CustomTouchGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<CustomTouchGestureRecognizer>(
              () => CustomTouchGestureRecognizer(), (instance) {
        instance.onOneFingerPanStart =
            (DragStartDetails d) => onOneFingerPanStart(context, d);
        instance
          ..onOneFingerPanUpdate = onOneFingerPanUpdate
          ..onOneFingerPanEnd = onOneFingerPanEnd
          ..onOneFingerPanCancel = onOneFingerPanCancel
          ..onTwoFingerScaleStart = onTwoFingerScaleStart
          ..onTwoFingerScaleUpdate = onTwoFingerScaleUpdate
          ..onTwoFingerScaleEnd = onTwoFingerScaleEnd
          ..onThreeFingerVerticalDragUpdate = onThreeFingerVerticalDragUpdate;
      }),
    };
  }
}

class RawPointerMouseRegion extends StatelessWidget {
  final InputModel inputModel;
  final Widget child;
  final MouseCursor? cursor;
  final PointerEnterEventListener? onEnter;
  final PointerExitEventListener? onExit;
  final PointerDownEventListener? onPointerDown;
  final PointerUpEventListener? onPointerUp;

  RawPointerMouseRegion({
    this.onEnter,
    this.onExit,
    this.cursor,
    this.onPointerDown,
    this.onPointerUp,
    required this.inputModel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerHover: inputModel.onPointHoverImage,
      onPointerDown: (evt) {
        onPointerDown?.call(evt);
        inputModel.onPointDownImage(evt);
      },
      onPointerUp: (evt) {
        onPointerUp?.call(evt);
        inputModel.onPointUpImage(evt);
      },
      onPointerMove: inputModel.onPointMoveImage,
      onPointerSignal: inputModel.onPointerSignalImage,
      onPointerPanZoomStart: inputModel.onPointerPanZoomStart,
      onPointerPanZoomUpdate: inputModel.onPointerPanZoomUpdate,
      onPointerPanZoomEnd: inputModel.onPointerPanZoomEnd,
      child: MouseRegion(
        cursor: inputModel.isViewOnly
            ? MouseCursor.defer
            : (cursor ?? MouseCursor.defer),
        onEnter: onEnter,
        onExit: onExit,
        child: child,
      ),
    );
  }
}

class CameraRawPointerMouseRegion extends StatelessWidget {
  final InputModel inputModel;
  final Widget child;
  final PointerEnterEventListener? onEnter;
  final PointerExitEventListener? onExit;
  final PointerDownEventListener? onPointerDown;
  final PointerUpEventListener? onPointerUp;

  CameraRawPointerMouseRegion({
    this.onEnter,
    this.onExit,
    this.onPointerDown,
    this.onPointerUp,
    required this.inputModel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerHover: (evt) {
        final offset = evt.position;
        double x = offset.dx;
        double y = max(0.0, offset.dy);
        inputModel.handlePointerDevicePos(
            kPointerEventKindMouse, x, y, true, kMouseEventTypeDefault);
      },
      onPointerDown: (evt) {
        onPointerDown?.call(evt);
      },
      onPointerUp: (evt) {
        onPointerUp?.call(evt);
      },
      child: MouseRegion(
        cursor: MouseCursor.defer,
        onEnter: onEnter,
        onExit: onExit,
        child: child,
      ),
    );
  }
}
