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

/// Slots used by the overlay's "+ 单个按键" picker, spread around the edges.
const List<Offset> _kPickerSlots = [
  Offset(6, 8),
  Offset(94, 8),
  Offset(6, 24),
  Offset(94, 24),
  Offset(6, 40),
  Offset(94, 40),
  Offset(6, 56),
  Offset(94, 56),
  Offset(6, 72),
  Offset(94, 72),
  Offset(6, 88),
  Offset(94, 88),
];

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

  /// Labels left logically down by the "锁定" press mode, released on the
  /// next tap or when edit mode / the overlay is left.
  final Set<String> _lockedKeys = <String>{};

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
    for (final label in _lockedKeys) {
      _dispatcher.up(label);
    }
    _lockedKeys.clear();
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

  // ---- adjustment panel state -------------------------------------------

  /// Key currently selected in the UU-style adjustment panel.
  int? _selectedKeyIndex;
  bool _adjustExpanded = true;
  bool _view3DControl = false;

  /// Snapshot taken when entering edit mode, restored by 取消.
  String? _editSnapshot;

  VirtualKey? get _selectedKey {
    final i = _selectedKeyIndex;
    if (i == null) return null;
    final keys = ctrl.plan.virtualKeys;
    return i >= 0 && i < keys.length ? keys[i] : null;
  }

  void _toggleEdit() {
    if (ctrl.editing) {
      _exitEdit(save: true);
    } else {
      _editSnapshot = ctrl.plan.toPlanFile();
      _selectedKeyIndex = null;
      _adjustExpanded = true;
      setState(() => ctrl.editing = true);
    }
  }

  /// [save=false] restores the snapshot taken on entering edit mode.
  void _exitEdit({required bool save}) {
    if (!save && _editSnapshot != null) {
      try {
        ctrl.plan = VKPlan.fromPlanFile(_editSnapshot!);
      } catch (_) {
        // A corrupt snapshot must not block leaving edit mode.
      }
    }
    if (save) ctrl.savePlan();
    _editSnapshot = null;
    _selectedKeyIndex = null;
    _releaseAll();
    setState(() => ctrl.editing = false);
  }

  // The UU slider shows 1..10 while the plan stores a logical-screen radius.
  // 5 maps to the previous default of 20px.
  double _radiusToSize(double radius) => ((radius - 10) / 2).clamp(1.0, 10.0);
  double _sizeToRadius(double size) => 10 + size * 2;

  void _updateSelectedKey(VirtualKey key) {
    final i = _selectedKeyIndex;
    if (i == null) return;
    final keys = List<VirtualKey>.from(ctrl.plan.virtualKeys);
    if (i < 0 || i >= keys.length) return;
    keys[i] = key;
    setState(() => ctrl.plan =
        VKPlan(configInfo: ctrl.plan.configInfo, virtualKeys: keys));
  }

  void _setSelectedSize(double size) {
    final key = _selectedKey;
    if (key != null) {
      _updateSelectedKey(
          key.copyWith(icon: key.icon.copyWith(radius: _sizeToRadius(size))));
    }
  }

  void _setSelectedOpacity(double value) {
    final key = _selectedKey;
    if (key != null) {
      _updateSelectedKey(
          key.copyWith(icon: key.icon.copyWith(opacity: value.roundToDouble())));
    }
  }

  /// 0 = 单击, 1 = 锁定, 2 = 可移动 (UU's 按下后 options).
  void _setPressMode(int mode) {
    final key = _selectedKey;
    if (key != null) {
      _updateSelectedKey(key.copyWith(
        extra: VKExtra(
          pressCanBeDragged: mode == 2,
          pressAndLock: mode == 1,
          sensitivity: key.extra.sensitivity,
        ),
      ));
    }
  }

  int _pressModeOf(VirtualKey key) {
    if (key.extra.pressAndLock) return 1;
    if (key.extra.pressCanBeDragged) return 2;
    return 0;
  }

  void _deleteSelectedKey() {
    final i = _selectedKeyIndex;
    if (i == null) return;
    final keys = List<VirtualKey>.from(ctrl.plan.virtualKeys);
    if (i < 0 || i >= keys.length) return;
    keys.removeAt(i);
    setState(() {
      ctrl.plan =
          VKPlan(configInfo: ctrl.plan.configInfo, virtualKeys: keys);
      _selectedKeyIndex = null;
    });
  }

  Future<void> _renameSelectedKey() async {
    final key = _selectedKey;
    if (key == null) return;
    final name = await _promptText('按键名称', key.displayName);
    if (name != null && name.trim().isNotEmpty) {
      _updateSelectedKey(key.copyWith(displayName: name.trim()));
    }
  }

  Future<void> _renamePlan() async {
    final name = await _promptText('方案名称', ctrl.plan.configInfo.name);
    if (name != null && name.trim().isNotEmpty) {
      setState(() => ctrl.plan = VKPlan(
            configInfo: VKConfigInfo(
                name: name.trim(), source: ctrl.plan.configInfo.source),
            virtualKeys: ctrl.plan.virtualKeys,
          ));
    }
  }

  Future<String?> _promptText(String title, String value) {
    final field = TextEditingController(text: value);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: field,
          autofocus: true,
          decoration: InputDecoration(hintText: title),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, field.text),
              child: const Text('确定')),
        ],
      ),
    );
  }

  Future<void> _clearPlan() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空按键'),
        content: const Text('确定要清空当前方案的全部按键吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清空', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      ctrl.plan = VKPlan(
          configInfo: ctrl.plan.configInfo, virtualKeys: const []);
      _selectedKeyIndex = null;
    });
  }

  /// "+ 单个按键" — pick from the same catalog used by the settings page.
  Future<void> _pickKeyToAdd() async {
    final item = await showDialog<VKCatalogItem>(
      context: context,
      builder: (_) => const _VKKeyPicker(),
    );
    if (item == null) return;
    final keys = List<VirtualKey>.from(ctrl.plan.virtualKeys);
    final slotIndex = keys.length;
    final slot = _kPickerSlots[slotIndex % _kPickerSlots.length];
    keys.add(VirtualKey(
      label: item.label,
      displayName: item.display,
      type: item.type,
      description: item.description,
      macroSteps: item.macroSteps
          .map((s) => VKMacroStep(label: s.label, durationMs: s.durationMs))
          .toList(),
      icon: VKIcon(
        position: VKPosition(relX: slot.dx, relY: slot.dy),
        radius: item.type == VKType.directionSwipeHold ? 46 : 20,
      ),
    ));
    setState(() {
      ctrl.plan =
          VKPlan(configInfo: ctrl.plan.configInfo, virtualKeys: keys);
      _selectedKeyIndex = slotIndex;
      _adjustExpanded = true;
    });
  }

  /// "+ 组合键" — reuse the combo editor from the settings page.
  Future<void> _openComboEditor() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            VKSettingsPage(controller: ctrl, startInComboMode: true),
      ),
    );
    setState(() {});
  }

  void _toggleView3D() {
    setState(() => _view3DControl = !_view3DControl);
    showToast(_view3DControl ? '3D视角控制已开启' : '3D视角控制已关闭');
  }

  void _onDragUpdate(VirtualKey key, DragUpdateDetails d, Size canvas) {
    if (!ctrl.editing) return;
    final idx = ctrl.plan.virtualKeys.indexOf(key);
    if (idx < 0) return;
    final newX = (key.icon.position.relX + d.delta.dx / canvas.width * 100)
        .clamp(0.0, 100.0);
    final newY = (key.icon.position.relY + d.delta.dy / canvas.height * 100)
        .clamp(0.0, 100.0);
    final updated = key.copyWith(
      icon: key.icon.copyWith(
        position: VKPosition(
          relX: newX,
          relY: newY,
          layout: key.icon.position.layout,
        ),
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
          keys[i] = k.copyWith(icon: k.icon.copyWith(visibility: !hide));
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
          top: 6,
          left: 8,
          right: 8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildEditBar(context),
              if (_adjustExpanded) _buildAdjustPanel(context),
              _buildCollapseHandle(),
            ],
          ),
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
    final selected =
        ctrl.editing && _selectedKeyIndex == ctrl.plan.virtualKeys.indexOf(key);
    final opacity = (key.icon.opacity / 100).clamp(0.05, 1.0);
    final color = ctrl.editing
        ? (selected ? Colors.blue : Colors.orange).withOpacity(0.35)
        : Colors.black.withOpacity(
            (isWheel || isJoystick ? 0.12 : 0.28) * opacity);

    final visual = Container(
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: ctrl.editing
            ? Border.all(
                color: selected ? Colors.lightBlueAccent : Colors.orangeAccent,
                width: selected ? 2.5 : 1.5)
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
        // Tap selects the key for the adjustment panel; dragging still moves it.
        onTap: () => setState(
            () => _selectedKeyIndex = ctrl.plan.virtualKeys.indexOf(key)),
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
    // 锁定 keeps the key logically down until it is tapped again (or edit
    // mode is left); 单击 sends down/up on the same tap.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: _toggleEdit,
      onTapDown: (_) {
        if (!key.extra.pressAndLock) {
          _dispatcher.down(key.label);
          return;
        }
        if (_lockedKeys.remove(key.label)) {
          _dispatcher.up(key.label);
        } else {
          _dispatcher.down(key.label);
          _lockedKeys.add(key.label);
        }
      },
      onTapUp: (_) {
        if (!key.extra.pressAndLock) _dispatcher.up(key.label);
      },
      onTapCancel: () {
        if (!key.extra.pressAndLock) _dispatcher.up(key.label);
      },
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: const BoxDecoration(color: Color(0xD9122438)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Plan name with a pencil, like UU's 剑侠情缘·2 entry.
            InkWell(
              onTap: _renamePlan,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                    color: const Color(0xFF263846),
                    borderRadius: BorderRadius.circular(5)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: Text(
                        ctrl.plan.configInfo.name,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 3),
                    const Icon(Icons.edit, size: 12, color: Colors.white70),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 5),
            _editButton('+ 单个按键', _pickKeyToAdd),
            _editButton('+ 组合键', _openComboEditor),
            _editButton('3D视角控制', _toggleView3D, active: _view3DControl),
            const SizedBox(width: 5),
            _editButton('清空', _clearPlan, muted: true),
            _editButton('取消', () => _exitEdit(save: false), muted: true),
            _editButton('保存', () => _exitEdit(save: true), primary: true),
            const SizedBox(width: 3),
            _moreButton(context),
          ],
        ),
      ),
    );
  }

  Widget _editButton(String label, VoidCallback onPressed,
      {bool primary = false, bool muted = false, bool active = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: SizedBox(
        height: 30,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: primary
                ? const Color(0xFF3C7BFF)
                : active
                    ? Colors.blueGrey
                    : const Color(0xFF263846),
            foregroundColor: muted ? Colors.white70 : Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5)),
          ),
          onPressed: onPressed,
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
      ),
    );
  }

  /// The settings / preset / import / export actions that used to occupy the
  /// old edit bar are kept in an overflow menu so the toolbar can match UU's.
  Widget _moreButton(BuildContext context) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert, color: Colors.white, size: 18),
      color: const Color(0xFF202125),
      onSelected: (value) async {
        switch (value) {
          case 'settings':
            await Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => VKSettingsPage(controller: ctrl),
              ),
            );
            setState(() {});
            break;
          case 'preset':
            await _pickPreset(context);
            setState(() => _selectedKeyIndex = null);
            break;
          case 'export':
            await _exportPlan();
            break;
          case 'import':
            await _importPlan();
            setState(() => _selectedKeyIndex = null);
            break;
          case 'default':
            await ctrl.replacePlan(buildDefaultVKPlan());
            setState(() => _selectedKeyIndex = null);
            showToast('VK plan reset');
            break;
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'settings', child: Text('设置')),
        PopupMenuItem(value: 'preset', child: Text('预设')),
        PopupMenuItem(value: 'export', child: Text('导出')),
        PopupMenuItem(value: 'import', child: Text('导入')),
        PopupMenuItem(value: 'default', child: Text('默认')),
      ],
    );
  }

  /// UU's per-key adjustment panel: name, size, opacity and press behaviour.
  Widget _buildAdjustPanel(BuildContext context) {
    final key = _selectedKey;
    final size = key == null ? 5.0 : _radiusToSize(key.icon.radius);
    final opacity = key == null ? 100.0 : key.icon.opacity;
    final pressMode = key == null ? 0 : _pressModeOf(key);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      decoration: const BoxDecoration(color: Color(0xB3152C42)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                onTap: key == null ? null : _renameSelectedKey,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                      color: const Color(0xFF263846),
                      borderRadius: BorderRadius.circular(5)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        key?.displayName ?? '未选择按键（点按主屏按键）',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.edit, size: 12, color: Colors.white70),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: key == null ? null : _deleteSelectedKey,
                icon: const Icon(Icons.delete_outline, color: Colors.red),
                tooltip: '删除按键',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              const Text('按键大小：',
                  style: TextStyle(color: Colors.white, fontSize: 12)),
              Expanded(
                child: Slider(
                  value: size,
                  min: 1,
                  max: 10,
                  divisions: 9,
                  activeColor: Colors.blueAccent,
                  onChanged: key == null ? null : _setSelectedSize,
                ),
              ),
              SizedBox(
                  width: 18,
                  child: Text('${size.round()}',
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 12))),
              const SizedBox(width: 10),
              const Text('不透明度：',
                  style: TextStyle(color: Colors.white, fontSize: 12)),
              Expanded(
                child: Slider(
                  value: opacity,
                  min: 0,
                  max: 100,
                  divisions: 10,
                  activeColor: Colors.blueAccent,
                  onChanged: key == null ? null : _setSelectedOpacity,
                ),
              ),
              SizedBox(
                  width: 26,
                  child: Text('${opacity.round()}',
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 12))),
            ],
          ),
          Row(
            children: [
              const Text('按下后：',
                  style: TextStyle(color: Colors.white, fontSize: 12)),
              _pressRadio('单击', 0, pressMode, key == null),
              _pressRadio('锁定', 1, pressMode, key == null),
              _pressRadio('可移动', 2, pressMode, key == null),
            ],
          ),
        ],
      ),
    );
  }

  Widget _pressRadio(String label, int value, int groupValue, bool disabled) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Radio<int>(
          value: value,
          groupValue: groupValue,
          onChanged: disabled ? null : (_) => _setPressMode(value),
          activeColor: Colors.blueAccent,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        Text(label,
            style: TextStyle(
                color: disabled ? Colors.white30 : Colors.white,
                fontSize: 12)),
        const SizedBox(width: 10),
      ],
    );
  }

  Widget _buildCollapseHandle() {
    return Align(
      alignment: Alignment.center,
      child: GestureDetector(
        onTap: () => setState(() => _adjustExpanded = !_adjustExpanded),
        child: Container(
          width: 46,
          height: 20,
          decoration: const BoxDecoration(
            color: Color(0xD9263846),
            borderRadius:
                BorderRadius.vertical(bottom: Radius.circular(10)),
          ),
          child: Icon(
            _adjustExpanded ? Icons.expand_less : Icons.expand_more,
            color: Colors.white,
            size: 18,
          ),
        ),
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

}

/// Catalog dialog opened by the toolbar's "+ 单个按键" button. Tapping an
/// entry returns it to the overlay, which adds a key at the next free slot.
class _VKKeyPicker extends StatefulWidget {
  const _VKKeyPicker();

  @override
  State<_VKKeyPicker> createState() => _VKKeyPickerState();
}

class _VKKeyPickerState extends State<_VKKeyPicker>
    with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 3, vsync: this);
  bool _numeric = false;

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF18191C),
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: double.maxFinite,
        height: 480,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Text('点击下方按键 添加对应按键 到主屏',
                  style: TextStyle(color: Colors.white70, fontSize: 12)),
            ),
            TabBar(
              controller: _tab,
              indicatorColor: Colors.blueAccent,
              labelColor: Colors.blueAccent,
              unselectedLabelColor: Colors.white60,
              tabs: const [
                Tab(text: '主键盘'),
                Tab(text: '鼠标按键与轮盘'),
                Tab(text: '功能键'),
              ],
            ),
            Expanded(
              child: TabBarView(controller: _tab, children: [
                _keyboardTab(),
                _mouseTab(),
                _functionTab(),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _keyboardTab() {
    final cluster =
        _numeric ? vkNumericClusterRows : vkControlClusterRows;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _clusterToggle('控制键', !_numeric),
              _clusterToggle('数字键', _numeric),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 4,
                child: Column(
                  children: [
                    for (final row in vkKeyboardRows)
                      Row(
                        children: [
                          for (final cell in row)
                            Expanded(
                              flex: (cell.flex * 10).round(),
                              child: _keyButton(cell.label, cell.display),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 1,
                child: Column(
                  children: [
                    for (final row in cluster)
                      Row(
                        children: [
                          for (final cell in row)
                            Expanded(
                                child: _keyButton(cell.label, cell.display)),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _clusterToggle(String text, bool active) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: SizedBox(
        width: 64,
        height: 28,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor:
                active ? Colors.blueAccent : const Color(0xFF3A3B40),
            padding: EdgeInsets.zero,
          ),
          onPressed: () => setState(() => _numeric = text == '数字键'),
          child: Text(text,
              style: const TextStyle(fontSize: 11, color: Colors.white)),
        ),
      ),
    );
  }

  Widget _keyButton(String label, String display) {
    return Padding(
      padding: const EdgeInsets.all(1.5),
      child: SizedBox(
        height: catalogKeyHeight,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF3A3B40),
            foregroundColor: Colors.white,
            padding: EdgeInsets.zero,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          onPressed: () =>
              Navigator.pop(context, VKCatalogItem(label, display)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(display, style: const TextStyle(fontSize: 11)),
          ),
        ),
      ),
    );
  }

  Widget _mouseTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _catalogCard(kWASDJoystick),
              _catalogCard(kArrowJoystick),
            ],
          ),
          const SizedBox(height: 10),
          for (final group in vkMouseGroups) ...[
            Text(group.title,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final item in group.items) _catalogCard(item),
              ],
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  Widget _functionTab() {
    return GridView.count(
      crossAxisCount: 2,
      padding: const EdgeInsets.all(10),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 1.7,
      children: [for (final card in vkFunctionCards) _catalogCard(card)],
    );
  }

  Widget _catalogCard(VKCatalogItem item) {
    return SizedBox(
      width: 96,
      height: 58,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF3A3B40),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 4),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        onPressed: () => Navigator.pop(context, item),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(item.icon ?? Icons.touch_app, size: 18),
            Text(item.display,
                style: const TextStyle(fontSize: 10),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}
