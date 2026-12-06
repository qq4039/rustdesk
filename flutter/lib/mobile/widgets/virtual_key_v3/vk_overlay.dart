// Virtual key overlay for the mobile (AArch64 Android) remote page.
//
// Renders a UU-compatible VK plan on top of the remote canvas and turns touch
// gestures into RustDesk input events via [VKDispatcher]. Long-press a key to
// enter "edit mode" where keys can be dragged to a new position and the whole
// plan can be exported / imported / reset.

import 'package:flutter/material.dart';

import '../../../common.dart';
import '../../../common/widgets/vk_modifier.dart';
import '../../../common/widgets/vk_plan_io.dart';
import '../../../models/input_model.dart';
import 'vk_catalog.dart';
import 'vk_default_plan.dart';
import 'vk_dispatcher.dart';
import 'vk_model.dart';
import 'vk_settings_page.dart';
import 'vk_store.dart';

/// Maximum movement (logical pixels) that still counts as a tap when the
/// mouse-icon modifier is held.
const double kRightClickSlop = 24.0;

/// Controller holding the active plan and edit state. Kept outside the widget
/// so it survives rebuilds of the remote page.
class VKOverlayController {
  VKPlan plan;
  bool enabled;
  bool editing = false;
  final VKStore store;

  VKOverlayController({
    required this.plan,
    required this.enabled,
    required this.store,
  });

  static Future<VKOverlayController> load() async {
    final store = VKStore();
    await store.init();
    final plan = await store.loadPlan();
    final enabled = store.loadEnabled();
    return VKOverlayController(plan: plan, enabled: enabled, store: store);
  }

  void toggleEnabled() {
    enabled = !enabled;
    store.saveEnabled(enabled);
  }

  Future<void> savePlan() => store.savePlan(plan);

  Future<void> replacePlan(VKPlan newPlan) async {
    plan = newPlan;
    await store.savePlan(plan);
  }
}

/// Per-key gesture state for a single pointer.
class _KeyPointerState {
  bool dragging = false;
  double lastScrollY = 0;
  Offset lastDragPos = Offset.zero;
}

/// The overlay widget. Mount it as the last child of the remote-page Stack so
/// it receives touch events before the underlying canvas gestures.
class VKOverlay extends StatefulWidget {
  final VKOverlayController controller;
  final InputModel inputModel;

  /// Moves the remote mouse to the given position before a synthetic right
  /// click is sent.
  ///
  /// The position is relative to the canvas (the same space the gesture
  /// region's tap handler uses). When this is not set, the right click is
  /// sent at the current mouse position.
  final Future<bool> Function(Offset localPosition)? moveMouseTo;

  /// Optional callback used by the 键盘输入 function key to open the soft
  /// keyboard. Wired by remote_page.dart in v3.
  final VoidCallback? onKeyboardInput;

  const VKOverlay({
    super.key,
    required this.controller,
    required this.inputModel,
    this.moveMouseTo,
    this.onKeyboardInput,
  });

  @override
  State<VKOverlay> createState() => _VKOverlayState();
}

class _VKOverlayState extends State<VKOverlay> {
  late VKDispatcher _dispatcher;
  final _KeyPointerState _drag = _KeyPointerState();
  final _KeyPointerState _scroll = _KeyPointerState();

  // The finger currently holding the Ctrl key, and the pending down/restore
  // pair. Using raw pointer events here (instead of GestureDetector) keeps the
  // hold out of the gesture arena, so a long hold never turns into edit mode
  // and never cancels the key-up. The restore callback is stored before the
  // first await so a quick tap can never release before the down went out.
  int? _ctrlHoldPointer;
  Future<void>? _ctrlHoldPress;
  void Function()? _ctrlRestore;

  /// Global position where each active pointer went down. Used to tell a
  /// second finger that tapped the canvas apart from the finger that holds
  /// the mouse-icon key.
  final Map<int, Offset> _pointerDownPositions = {};

  /// Local position (relative to the canvas) where each active pointer went
  /// down. Needed to move the mouse to the tap position before a right
  /// click.
  final Map<int, Offset> _pointerDownLocalPositions = {};

  VKOverlayController get ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    _dispatcher = VKDispatcher(widget.inputModel);
  }

  @override
  void dispose() {
    _releaseAll();
    ctrl.editing = false;
    vkHitTestVirtualKey = null;
    super.dispose();
  }

  void _releaseAll() {
    if (_drag.dragging) {
      // Best-effort: release the primary mouse button if a drag was active.
      _dispatcher.up('MOUSE_PRIMARY');
      _drag.dragging = false;
    }
    if (vkRightClickModifierHeld) {
      vkResetRightClickModifier();
    }
    if (_ctrlHoldPointer != null) {
      _releaseCtrlHold();
    }
  }

  // ---- ctrl hold ----------------------------------------------------------

  void _beginCtrlHold(int pointer) {
    if (_ctrlHoldPointer != null) return; // already held by another finger
    _ctrlHoldPointer = pointer;
    final press = _dispatcher.ctrlDown();
    // Store the future before awaiting: a release that lands in the meantime
    // must still wait for the "down" before sending the "up".
    _ctrlHoldPress = press.then((restore) => _ctrlRestore = restore);
  }

  Future<void> _releaseCtrlHold() async {
    final pointer = _ctrlHoldPointer;
    if (pointer == null) return;
    _ctrlHoldPointer = null;
    final press = _ctrlHoldPress;
    _ctrlHoldPress = null;
    if (press != null) {
      await press;
    }
    final restore = _ctrlRestore;
    _ctrlRestore = null;
    if (restore != null) {
      await _dispatcher.ctrlUp(restore);
    }
  }

  // ---- editing ------------------------------------------------------------

  void _toggleEdit() => setState(() => ctrl.editing = !ctrl.editing);

  void _onDragUpdate(VirtualKey key, DragUpdateDetails d, Size canvas) {
    if (!ctrl.editing) return;
    final idx = ctrl.plan.virtualKeys.indexOf(key);
    if (idx < 0) return;
    final newX = (key.icon.position.relX + d.delta.dx / canvas.width * 100)
        .clamp(0.0, 100.0);
    final newY = (key.icon.position.relY + d.delta.dy / canvas.height * 100)
        .clamp(0.0, 100.0);
    final updated = key.copyWith(
      icon: VKIcon(
        position: VKPosition(
          relX: newX,
          relY: newY,
          layout: key.icon.position.layout,
        ),
        radius: key.icon.radius,
        visibility: key.icon.visibility,
      ),
    );
    setState(() => ctrl.plan.virtualKeys[idx] = updated);
  }

  // ---- scroll -------------------------------------------------------------

  void _scrollMove(Offset pos, VirtualKey key) {
    final delta = pos.dy - _scroll.lastScrollY;
    _scroll.lastScrollY = pos.dy;
    if (delta.abs() < 4) return;
    _dispatcher.scroll(delta < 0, sensitivity: key.extra.sensitivity);
  }

  // ---- joystick -----------------------------------------------------------

  /// Which direction key is currently held by the joystick, if any.
  String? _joystickHeld;

  void _joystickMove(Offset local, double radius, bool arrows) {
    final dx = local.dx;
    final dy = local.dy;
    final threshold = radius * 0.35;
    final horizontal = dx.abs() > threshold ? (dx > 0 ? 1 : -1) : 0;
    final vertical = dy.abs() > threshold ? (dy > 0 ? 1 : -1) : 0;
    var next = '';
    if (horizontal > 0) next += arrows ? 'DPAD_RIGHT' : 'D';
    if (horizontal < 0) next += arrows ? 'DPAD_LEFT' : 'A';
    if (vertical > 0) next += arrows ? 'DPAD_DOWN' : 'S';
    if (vertical < 0) next += arrows ? 'DPAD_UP' : 'W';

    if (next == _joystickHeld) return;
    final old = _joystickHeld;
    _joystickHeld = next.isEmpty ? null : next;
    if (old != null) _dispatcher.up(old);
    if (_joystickHeld != null) _dispatcher.down(_joystickHeld!);
  }

  void _joystickRelease() {
    final held = _joystickHeld;
    _joystickHeld = null;
    if (held != null) _dispatcher.up(held);
  }

  Widget _buildJoystick(VirtualKey key, double radius) {
    final arrows = key.label == 'W+A+S+D+ARROWS';
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _joystickMove(e.localPosition, radius, arrows),
      onPointerMove: (e) => _joystickMove(e.localPosition, radius, arrows),
      onPointerUp: (_) => _joystickRelease(),
      onPointerCancel: (_) => _joystickRelease(),
      child: _buildJoystickVisual(key, radius, arrows),
    );
  }

  Widget _buildJoystickVisual(VirtualKey key, double radius, bool arrows) {
    return Container(
      width: radius * 2,
      height: radius * 2,
      decoration: const BoxDecoration(
        color: Color(0x1F000000),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.radio_button_unchecked,
              color: Colors.white24, size: radius * 1.4),
          Container(
            width: radius * 0.7,
            height: radius * 0.7,
            decoration: const BoxDecoration(
                color: Colors.black38, shape: BoxShape.circle),
          ),
          if (!arrows) ...[
            Positioned(top: radius * 0.12, child: _joystickLabel('W')),
            Positioned(left: radius * 0.18, child: _joystickLabel('A')),
            Positioned(right: radius * 0.18, child: _joystickLabel('D')),
            Positioned(bottom: radius * 0.12, child: _joystickLabel('S')),
          ],
          if (arrows) ...[
            Positioned(
                top: radius * 0.12,
                child: _joystickArrow(Icons.arrow_upward)),
            Positioned(
                left: radius * 0.18,
                child: _joystickArrow(Icons.arrow_back)),
            Positioned(
                right: radius * 0.18,
                child: _joystickArrow(Icons.arrow_forward)),
            Positioned(
                bottom: radius * 0.12,
                child: _joystickArrow(Icons.arrow_downward)),
          ],
        ],
      ),
    );
  }

  Widget _joystickLabel(String text) =>
      Text(text, style: const TextStyle(color: Colors.white70, fontSize: 11));

  Widget _joystickArrow(IconData icon) =>
      Icon(icon, color: Colors.white70, size: 16);

  // ---- function keys ------------------------------------------------------

  Future<void> _handleFunctionKey(VirtualKey key) async {
    switch (key.label) {
      case 'FUNC:HIDE_ALL':
        // Toggle visibility of every other key; keep this key visible so the
        // user can tap it again to restore the layout.
        final keys = List<VirtualKey>.from(ctrl.plan.virtualKeys);
        final hide = keys.any((k) =>
            k.label != 'FUNC:HIDE_ALL' && k.icon.visibility);
        for (var i = 0; i < keys.length; i++) {
          if (keys[i].label == 'FUNC:HIDE_ALL') continue;
          final k = keys[i];
          keys[i] = k.copyWith(
            icon: VKIcon(
              position: k.icon.position,
              radius: k.icon.radius,
              visibility: !hide,
            ),
          );
        }
        await ctrl.replacePlan(VKPlan(
            configInfo: ctrl.plan.configInfo, virtualKeys: keys));
        setState(() {});
        break;
      case 'FUNC:ZOOM':
        showToast('双指缩放已开启（按住此键时）');
        break;
      case 'FUNC:WHEEL_FOLDER':
        await _dispatcher.scroll(true);
        break;
      case 'FUNC:LIST_FOLDER':
        break;
      case 'FUNC:KEYBOARD_INPUT':
        widget.onKeyboardInput?.call();
        break;
    }
  }

  // ---- build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (!ctrl.enabled) {
      vkHitTestVirtualKey = null;
      return const Offstage();
    }
    return LayoutBuilder(builder: (context, constraints) {
      final canvas = Size(constraints.maxWidth, constraints.maxHeight);
      final children = <Widget>[];

      // Publish the key hit areas so that the canvas' single finger gesture
      // handling can ignore pointers that start on a virtual key.
      final keyAreas = <(Offset, double)>[];
      for (final key in ctrl.plan.virtualKeys) {
        if (!key.icon.visibility) continue;
        final cx = canvas.width * key.icon.position.relX / 100;
        final cy = canvas.height * key.icon.position.relY / 100;
        final radius = key.icon.radius;
        keyAreas.add((Offset(cx, cy), radius));
        children.add(Positioned(
          left: cx - radius,
          top: cy - radius,
          width: radius * 2,
          height: radius * 2,
          child: _buildKey(key, radius, canvas),
        ));
      }

      // The overlay is placed inside the canvas widget, so its local
      // coordinates match the canvas' ones.
      vkHitTestVirtualKey = (Offset position) {
        for (final area in keyAreas) {
          if ((position - area.$1).distance <= area.$2) {
            return true;
          }
        }
        return false;
      };

      if (ctrl.editing) {
        children.add(Positioned(
          top: 8,
          left: 8,
          right: 8,
          child: _buildEditBar(context),
        ));
      }

      // Full-screen raw pointer observer: detects the second finger's tap on
      // the canvas while the mouse-icon key is held, which the canvas' tap
      // recogniser does not report reliably in that situation.
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerCancel,
        child: Stack(children: children),
      );
    });
  }

  // ---- pointer tracking / right click -------------------------------------

  void _onPointerDown(PointerDownEvent e) {
    _pointerDownPositions[e.pointer] = e.position;
    _pointerDownLocalPositions[e.pointer] = e.localPosition;
  }

  void _onPointerCancel(PointerCancelEvent e) {
    _pointerDownPositions.remove(e.pointer);
    _pointerDownLocalPositions.remove(e.pointer);
  }

  /// A pointer that goes up while the mouse-icon key is held, and that did not
  /// start on the icon itself, is a right click on the remote canvas.
  Future<void> _onPointerUp(PointerUpEvent e) async {
    final start = _pointerDownPositions.remove(e.pointer);
    final localStart = _pointerDownLocalPositions.remove(e.pointer);
    if (!vkRightClickModifierHeld) return;
    // The finger that holds the mouse icon must not trigger the click.
    if (e.pointer == vkRightClickModifierPointer) return;
    // Only a tap (no significant movement) counts as a click.
    if (start != null && (e.position - start).distance > kRightClickSlop) return;
    vkConsumeRightClick();
    // Move the remote mouse to the tapped position first, so the right
    // click lands where the user tapped instead of wherever the mouse
    // happened to be.
    final moveMouseTo = widget.moveMouseTo;
    if (moveMouseTo != null && localStart != null) {
      await moveMouseTo(localStart);
    }
    await _dispatcher.tap('MOUSE_SECONDARY');
  }

  Widget _buildKey(VirtualKey key, double radius, Size canvas) {
    final isWheel = key.type == VKType.directionalMouseScroll ||
        key.label == 'WHEEL_BOTH';
    final isModifier = key.label == 'RMB_MODIFIER';
    final isCtrlHold = key.label == 'CTRL_LEFT';
    final isJoystick = key.type == VKType.directionSwipeHold;
    final color = ctrl.editing
        ? Colors.orange.withOpacity(0.35)
        : Colors.black.withOpacity(isWheel || isJoystick ? 0.12 : 0.28);

    final visual = Container(
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: ctrl.editing
            ? Border.all(color: Colors.orangeAccent, width: 1.5)
            : null,
      ),
      alignment: Alignment.center,
      child: isModifier
          ? Icon(Icons.mouse, color: Colors.white, size: radius * 1.1)
          : isJoystick
              ? Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(Icons.radio_button_unchecked,
                        color: Colors.white24, size: radius * 1.6),
                    Text(
                      key.label == 'W+A+S+D+ARROWS' ? '↑' : 'W',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                )
              : Text(
                  key.displayName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: (radius * 0.55).clamp(9.0, 16.0),
                  ),
                ),
    );

    if (ctrl.editing) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: _toggleEdit,
        onPanUpdate: (d) => _onDragUpdate(key, d, canvas),
        child: visual,
      );
    }

    if (isWheel) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: _toggleEdit,
        onPanStart: (d) => _scroll.lastScrollY = d.globalPosition.dy,
        onPanUpdate: (d) => _scrollMove(d.globalPosition, key),
        child: visual,
      );
    }

    // Function keys from the 功能键 settings tab.
    if (key.label.startsWith('FUNC:')) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: _toggleEdit,
        onTap: () => _handleFunctionKey(key),
        child: visual,
      );
    }

    // Joystick: touching a direction sends the matching key down; lifting
    // releases it. The WASD and arrow variants share the same motion logic.
    if (isJoystick) {
      return _buildJoystick(key, radius);
    }

    // Mouse-icon modifier: hold it down, then tap elsewhere on the canvas to
    // send a right click. No key/mouse event is sent by this key itself.
    if (isModifier) {
      // Use raw pointer events so holding this key does not compete in the
      // gesture arena with a second finger tapping the canvas below. The
      // pointer id is tracked (like NetEase UU does) so that lifting some
      // other finger does not cancel the modifier.
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => vkHoldRightClickModifier(e.pointer),
        onPointerUp: (e) => vkReleaseRightClickModifier(e.pointer),
        onPointerCancel: (e) => vkReleaseRightClickModifier(e.pointer),
        child: visual,
      );
    }

    // Ctrl: hold the finger on the key to keep VK_CONTROL logically down.
    // Raw pointer events avoid the gesture arena so a long hold never
    // triggers edit mode. In edit mode the key falls through to the normal
    // GestureDetector below so it can still be dragged.
    if (isCtrlHold && !ctrl.editing) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _beginCtrlHold(e.pointer),
        onPointerUp: (e) => _releaseCtrlHold(),
        onPointerCancel: (e) => _releaseCtrlHold(),
        child: visual,
      );
    }

    // Macro / combo labels run a whole sequence on tap; they have no
    // meaningful press-and-hold phase.
    if (key.label.startsWith('MACRO:') || key.label.startsWith('COMBO:')) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: _toggleEdit,
        onTap: () => _dispatcher.tap(key.label),
        child: visual,
      );
    }

    // single_key: tap + optional drag-to-move (mouse buttons).
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: _toggleEdit,
      onTapDown: (_) => _dispatcher.down(key.label),
      onTapUp: (_) {
        if (key.extra.pressAndLock) {
          _dispatcher.tap(key.label);
        } else {
          _dispatcher.up(key.label);
        }
      },
      onTapCancel: () => _dispatcher.up(key.label),
      // drag-to-move for mouse buttons (press + move + release).
      onPanStart: key.extra.pressCanBeDragged
          ? (d) {
              _dispatcher.down(key.label);
              _drag.dragging = true;
              _drag.lastDragPos = d.globalPosition;
            }
          : null,
      onPanUpdate: key.extra.pressCanBeDragged
          ? (d) {
              final delta = d.globalPosition - _drag.lastDragPos;
              _drag.lastDragPos = d.globalPosition;
              _dispatcher.move(delta.dx, delta.dy,
                  sens: key.extra.sensitivity / 50);
            }
          : null,
      onPanEnd: key.extra.pressCanBeDragged
          ? (_) {
              _dispatcher.up(key.label);
              _drag.dragging = false;
            }
          : null,
      child: visual,
    );
  }

  Widget _buildEditBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: Colors.black87,
      child: Row(
        children: [
          const Text('VK',
              style: TextStyle(color: Colors.white, fontSize: 12)),
          const Spacer(),
          _barButton('设置', () async {
            await Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => VKSettingsPage(controller: ctrl),
              ),
            );
            setState(() {});
          }),
          _barButton('预设', () => _pickPreset(context)),
          _barButton('导出', () => _exportPlan()),
          _barButton('导入', () => _importPlan()),
          _barButton('默认', () async {
            await ctrl.replacePlan(buildDefaultVKPlan());
            showToast('VK plan reset');
          }),
          _barButton('完成', () {
            ctrl.savePlan();
            _toggleEdit();
          }),
        ],
      ),
    );
  }

  /// Let the user pick one of the built-in plans.
  Future<void> _pickPreset(BuildContext context) async {
    final preset = await showDialog<VKPreset>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择预设'),
        children: [
          for (final p in vkPresets)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p.preset),
              child: Text(p.name),
            ),
        ],
      ),
    );
    if (preset == null) return;
    await ctrl.replacePlan(buildPresetPlan(preset));
    showToast('Preset applied');
  }

  /// Write the current plan to a file the user picks.
  Future<void> _exportPlan() async {
    final path = await exportPlanText(ctrl.plan.toPlanFile());
    if (path == null) {
      showToast('Export cancelled');
      return;
    }
    showToast('Exported to $path');
  }

  /// Read a plan from a file the user picks.
  Future<void> _importPlan() async {
    final text = await importPlanText();
    if (text == null) {
      showToast('Import cancelled');
      return;
    }
    try {
      await ctrl.replacePlan(VKPlan.fromPlanFile(text));
      showToast('VK plan imported');
    } catch (_) {
      showToast('Invalid VK plan');
    }
  }

  Widget _barButton(String label, VoidCallback onPressed) {
    return TextButton(
      onPressed: onPressed,
      child: Text(label, style: const TextStyle(color: Colors.white)),
    );
  }
}
