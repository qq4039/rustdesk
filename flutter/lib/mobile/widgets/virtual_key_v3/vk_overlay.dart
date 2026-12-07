// Virtual key overlay for the mobile (AArch64 Android) remote page.
//
// Renders a UU-compatible VK plan on top of the remote canvas and turns touch
// gestures into RustDesk input events via [VKDispatcher]. Long-press a key to
// enter "edit mode" where keys can be dragged to a new position and the whole
// plan can be exported / imported / reset.

// `ChangeNotifier` is re-exported by material.dart.
import 'package:flutter/material.dart';

// common.dart declares its own `class Dialog<T>`, which clashes with
// material's `Dialog`. This file only uses material's dialogs, so hide the
// custom one to keep the names unambiguous.
import '../../../common.dart' hide Dialog;
import '../../../common/widgets/vk_modifier.dart';
import '../../../common/widgets/vk_plan_io.dart';
import '../../../models/input_model.dart';
import 'vk_default_plan.dart';
import 'vk_dispatcher.dart';
import 'vk_model.dart';
import 'vk_picker_page.dart';
import 'vk_store.dart';

/// Maximum movement (logical pixels) that still counts as a tap when the
/// mouse-icon modifier is held.
const double kRightClickSlop = 24.0;

/// Controller holding the active plan and edit state. Kept outside the widget
/// so it survives rebuilds of the remote page.
///
/// It is a [ChangeNotifier] so that both the overlay and the remote page can
/// drive it: the remote page enters edit mode (step 2 of adding a key) and
/// the overlay reacts by showing the floating toolbar and adjustment panel.
class VKOverlayController extends ChangeNotifier {
  VKPlan plan;
  bool _enabled;

  bool get enabled => _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _notify();
  }

  /// True while the floating edit toolbar / adjustment panel is shown.
  bool _editing = false;

  bool get editing => _editing;

  set editing(bool value) {
    if (_editing == value) return;
    _editing = value;
    _notify();
  }

  /// Index of the key selected in the adjustment panel.
  int? selectedIndex;

  /// Plan snapshot taken when edit mode was entered, restored by 取消.
  String? _editSnapshot;

  /// Keys added while edit mode was active (step 1 additions). They are
  /// re-applied after 取消 restores the snapshot, because adding a key is
  /// step 1 and adjusting it is step 2 — the two are separate operations.
  final List<VirtualKey> _keysAddedInEdit = [];

  final VKStore store;

  /// Guards [notifyListeners] after [dispose] has been called.
  bool _disposed = false;

  VKOverlayController({
    required this.plan,
    required bool enabled,
    required this.store,
  }) : _enabled = enabled;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Notifies the listeners unless the controller was already disposed.
  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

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
    _notify();
  }

  // ---- edit mode ---------------------------------------------------------

  /// Enter edit mode. Returns false when it was already active.
  bool beginEdit() {
    if (editing) return false;
    _editSnapshot = plan.toPlanFile();
    editing = true;
    selectedIndex = null;
    _notify();
    return true;
  }

  /// Leave edit mode, restoring the snapshot taken when it was entered.
  ///
  /// Keys added during this edit session (step 1) are kept: only the
  /// step-2 adjustments are rolled back.
  Future<void> cancelEdit() async {
    if (_editSnapshot != null) {
      try {
        final restored = VKPlan.fromPlanFile(_editSnapshot!);
        final kept = List<VirtualKey>.from(restored.virtualKeys);
        for (final key in _keysAddedInEdit) {
          if (!kept.any((k) => k.label == key.label)) kept.add(key);
        }
        plan = VKPlan(
          configInfo: restored.configInfo,
          virtualKeys: kept,
        );
        await savePlan();
      } catch (_) {
        // A corrupt snapshot must not block leaving edit mode.
      }
    }
    _editSnapshot = null;
    _keysAddedInEdit.clear();
    editing = false;
    selectedIndex = null;
    _notify();
  }

  /// Leave edit mode and persist the plan.
  Future<void> commitEdit() async {
    await savePlan();
    _editSnapshot = null;
    _keysAddedInEdit.clear();
    editing = false;
    selectedIndex = null;
    _notify();
  }

  /// Re-take the cancel snapshot. Called after step 1 (adding keys) so that
  /// 取消 only reverts the step-2 adjustments, not the newly added keys.
  void refreshSnapshot() {
    if (!editing) return;
    _editSnapshot = plan.toPlanFile();
    _keysAddedInEdit.clear();
  }

  void setSelectedIndex(int? index) {
    selectedIndex = index;
    _notify();
  }

  /// Select the key carrying [label], if it exists. The last match wins so a
  /// duplicated label points at the most recently added key.
  void selectByLabel(String label) {
    final keys = plan.virtualKeys;
    var index = -1;
    for (var i = keys.length - 1; i >= 0; i--) {
      if (keys[i].label == label) {
        index = i;
        break;
      }
    }
    selectedIndex = index >= 0 ? index : null;
    _notify();
  }

  // ---- plan mutation -----------------------------------------------------

  void addKey(VirtualKey key) {
    plan = VKPlan(
      configInfo: plan.configInfo,
      virtualKeys: [...plan.virtualKeys, key],
    );
    if (editing) _keysAddedInEdit.add(key);
    _notify();
  }

  void updateKey(int index, VirtualKey key) {
    if (index < 0 || index >= plan.virtualKeys.length) return;
    final keys = List<VirtualKey>.from(plan.virtualKeys);
    keys[index] = key;
    plan = VKPlan(configInfo: plan.configInfo, virtualKeys: keys);
    _notify();
  }

  void removeKey(int index) {
    if (index < 0 || index >= plan.virtualKeys.length) return;
    final keys = List<VirtualKey>.from(plan.virtualKeys);
    keys.removeAt(index);
    plan = VKPlan(configInfo: plan.configInfo, virtualKeys: keys);
    selectedIndex = null;
    _notify();
  }

  void clearAll() {
    plan = VKPlan(configInfo: plan.configInfo, virtualKeys: const []);
    selectedIndex = null;
    _notify();
  }

  void renamePlan(String name) {
    plan = VKPlan(
      configInfo: VKConfigInfo(name: name, source: plan.configInfo.source),
      virtualKeys: plan.virtualKeys,
    );
    _notify();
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

  /// Labels of the keys that are currently logically *down*.
  ///
  /// A key is down while a finger is on it and — for keys with the "按下后
  /// 锁定" (press and lock) mode — also after the finger was lifted, until
  /// the key is tapped again. The set drives the icon colour so that the
  /// user can see which keys are pressed.
  final Set<String> _downKeys = <String>{};

  // ---- held modifier key (ctrl / shift / alt / meta) ----------------------

  /// The modifier key that is currently logically down, either because a
  /// finger holds it or because it was locked with the "按下后 锁定" mode.
  ///
  /// While it is set the peer keeps the modifier key pressed, so the next
  /// tap on the remote screen becomes a *modified* click.
  String? _activeModifierLabel;

  /// The finger that currently holds the modifier key. -1 / null means that
  /// no finger holds it (the key is locked instead).
  int? _modifierPointer;

  /// Pending "key down" of the held modifier. Stored before the first await
  /// so that a quick tap can never release the key before the down went out.
  Future<void>? _modifierPress;

  /// Restores the modifier flags of the [InputModel] after the modifier key
  /// was released.
  void Function()? _modifierRestore;

  /// Per pointer: did it go down on a virtual key or on the floating menu?
  ///
  /// Such a pointer belongs to the overlay and must never reach the remote
  /// screen.
  final Map<int, bool> _pointerOnOverlayUi = <int, bool>{};

  /// Hit areas of the virtual keys, in canvas coordinates.
  ///
  /// Kept as a field (instead of a local of [build]) so that the pointer
  /// handlers can tell whether a pointer started on a virtual key.
  final List<(Offset, double)> _keyAreas = <(Offset, double)>[];

  /// Key of the floating menu's toolbar (the row with 单个按键 / 保存 ...).
  ///
  /// The parts of the menu are measured separately so that a collapsed menu
  /// only blocks the small handle instead of the whole top strip of the
  /// screen.
  final GlobalKey _editBarKey = GlobalKey();

  /// Key of the per-key adjustment panel (size / opacity / position).
  final GlobalKey _adjustPanelKey = GlobalKey();

  /// Key of the small chevron handle that collapses / expands the menu.
  final GlobalKey _handleKey = GlobalKey();

  /// Key of the overlay's root stack, used as the origin of the canvas
  /// coordinate system when measuring the floating menu.
  final GlobalKey _overlayKey = GlobalKey();

  /// Rects of the floating menu parts in canvas coordinates.
  ///
  /// The parts are measured separately (toolbar / adjustment panel / the
  /// small handle) so that a collapsed menu only blocks the little handle
  /// instead of the whole top strip of the screen.
  final List<Rect> _editUiRects = <Rect>[];

  /// Key of the overflow menu (添加按键 / 预设 / 导出 / 导入 / 默认).
  ///
  /// The menu is drawn *inside* the overlay instead of being a Navigator
  /// popup route. A popup route lives in the app's overlay, outside the
  /// canvas widget tree: the canvas gesture layer is not even an ancestor
  /// of it, so the canvas could not tell that the tap belonged to the
  /// menu and the click leaked through to the remote screen. Drawing the
  /// menu inside the overlay makes it part of the overlay's own UI, which
  /// the canvas hit test covers - and it also lets us style the items
  /// (the popup route inherited the light theme's dark text on our dark
  /// menu background, which was nearly unreadable).
  final GlobalKey _overflowMenuKey = GlobalKey();

  /// Key of the overflow button in the edit bar.
  final GlobalKey _overflowButtonKey = GlobalKey();

  /// True while the overflow menu is open.
  bool _overflowMenuOpen = false;

  /// Rect of the overflow menu in canvas coordinates (null while closed).
  Rect? _overflowMenuRect;

  /// Rect of the overflow button in canvas coordinates.
  Rect? _overflowButtonRect;

  /// Per-key flag: did the current tap of a "press and lock" key *release* the
  /// key instead of pressing it? Used to undo the press when the gesture is
  /// cancelled (e.g. a long press that opens the edit mode).
  final Map<String, bool> _pressUnlock = <String, bool>{};

  /// Global position where each active pointer went down. Used to tell a
  /// second finger that tapped the canvas apart from the finger that holds
  /// the mouse-icon key.
  final Map<int, Offset> _pointerDownPositions = {};

  /// Local position (relative to the canvas) where each active pointer went
  /// down. Needed to move the mouse to the tap position before a right
  /// click.
  final Map<int, Offset> _pointerDownLocalPositions = {};

  VKOverlayController get ctrl => widget.controller;

  /// True once [dispose] ran. A disposed state must not call `setState`
  /// anymore, not even while the element is still being unmounted.
  bool _disposed = false;

  /// `setState` that is safe to call from an async callback that may run
  /// after the overlay was disposed.
  void _safeSetState() {
    if (_disposed || !mounted) return;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _dispatcher = VKDispatcher(widget.inputModel);
    // The controller is shared with the remote page, so plan / edit-state
    // changes made elsewhere (e.g. the full-screen picker) must rebuild the
    // overlay as well.
    widget.controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    // The adjustment panel follows the selection (see
    // [_adjustPanelVisible]), so the plan / selection changes made
    // elsewhere — e.g. in the full-screen picker — rebuild the overlay too.
    _safeSetState();
  }

  @override
  void dispose() {
    _disposed = true;
    widget.controller.removeListener(_onControllerChanged);
    _releaseAll();
    ctrl.editing = false;
    vkHitTestVirtualKey = null;
    vkHitTestOverlayUi = null;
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
    _downKeys.clear();
    _pressUnlock.clear();
    if (vkRightClickModifierHeld) {
      vkResetRightClickModifier();
    }
    // A held modifier must not stay pressed on the peer.
    _releaseModifier();
    // Safety net: no modifier may stay "held" after the overlay is gone.
    vkHeldModifierLabels.clear();
  }

  // ---- modifier hold ------------------------------------------------------

  /// Press a virtual modifier key (ctrl / shift / alt / meta) for real.
  ///
  /// The key-down event goes to the peer, so the peer really holds the
  /// modifier. In addition the matching modifier flag on the [InputModel] is
  /// raised, so that a following mouse click is delivered as a *modified*
  /// click (ctrl+click, shift+click, ...).
  void _beginModifierHold(int pointer, String label) {
    if (_activeModifierLabel != null) return; // one modifier at a time
    _activeModifierLabel = label;
    _modifierPointer = pointer;
    _downKeys.add(label);
    vkHeldModifierLabels.add(label);
    _safeSetState();
    // Store the future before awaiting: a release that lands in the meantime
    // must still wait for the "down" before sending the "up".
    final press = _dispatcher.modifierDown(label);
    _modifierPress = press.then((restore) => _modifierRestore = restore);
  }

  /// Release the held modifier key and restore the modifier flags.
  Future<void> _releaseModifier() async {
    final label = _activeModifierLabel;
    if (label == null) return;
    _activeModifierLabel = null;
    _modifierPointer = null;
    vkHeldModifierLabels.remove(label);
    _downKeys.remove(label);
    _safeSetState();
    // The key-down must have reached the peer before the key-up.
    final press = _modifierPress;
    _modifierPress = null;
    if (press != null) {
      await press;
    }
    final restore = _modifierRestore;
    _modifierRestore = null;
    await _dispatcher.modifierUp(label, restore);
  }

  /// A pointer went down on a virtual modifier key.
  void _onModifierPointerDown(PointerDownEvent e, VirtualKey key) {
    final label = key.label;
    if (_activeModifierLabel == label) {
      // The key is already held (locked with "按下后 锁定"): this tap
      // releases it again.
      _releaseModifier();
      return;
    }
    if (_activeModifierLabel != null) return; // another modifier is held
    _beginModifierHold(e.pointer, label);
  }

  /// A pointer went up on a virtual modifier key.
  Future<void> _onModifierPointerUp(PointerUpEvent e, VirtualKey key) async {
    if (_modifierPointer != e.pointer) return;
    if (key.extra.pressAndLock) {
      // The key stays pressed after the finger is lifted; the next tap on
      // the key releases it (see [_onModifierPointerDown]).
      _modifierPointer = null;
      return;
    }
    await _releaseModifier();
  }

  /// The gesture on a virtual modifier key was cancelled (e.g. the finger
  /// slid away). The modifier must not stay pressed in that case.
  Future<void> _onModifierPointerCancel(PointerCancelEvent e) async {
    if (_modifierPointer != e.pointer) return;
    await _releaseModifier();
  }

  // ---- editing ------------------------------------------------------------

  /// True while the whole floating menu is collapsed to the small handle.
  ///
  /// The user needs a free view of the remote screen while a key is being
  /// repositioned, so the menu (toolbar + adjustment panel) can be folded
  /// away completely; only the little chevron handle stays on screen and
  /// brings the menu back.
  bool _menuCollapsed = false;

  /// True when the "3D视角控制" mode of the toolbar is active.
  bool _view3DControl = false;

  /// True when the per-key adjustment panel is shown.
  ///
  /// The panel only makes sense for the key that is currently selected, so
  /// it follows the selection: selecting a key opens the panel, clearing
  /// the selection closes it again.
  bool get _adjustPanelVisible => _selectedKey != null;

  /// Index of the key currently being dragged in edit mode. Captured on
  /// pan start because the plan entry gets replaced while dragging.
  int? _dragIndex;

  /// Long-pressing a key enters the floating edit mode (step 2). Leaving it
  /// again is done with 取消 / 保存 in the floating toolbar.
  void _toggleEdit() {
    if (ctrl.editing) {
      return;
    }
    ctrl.beginEdit();
    // The menu is shown expanded again whenever the edit mode is entered.
    _menuCollapsed = false;
    _safeSetState();
  }

  VirtualKey? get _selectedKey {
    final i = ctrl.selectedIndex;
    if (i == null) return null;
    final keys = ctrl.plan.virtualKeys;
    return i >= 0 && i < keys.length ? keys[i] : null;
  }

  /// The UU slider shows 1..10 while the plan stores a logical-screen radius.
  /// 5 maps to the previous default of 20px.
  double _radiusToSize(double radius) => ((radius - 10) / 2).clamp(1.0, 10.0);
  double _sizeToRadius(double size) => 10 + size * 2;

  void _updateSelectedKey(VirtualKey key) {
    final i = ctrl.selectedIndex;
    if (i == null) return;
    ctrl.updateKey(i, key);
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

  /// Move the selected key. [x] / [y] are percentages of the canvas; pass
  /// null to keep the other axis unchanged.
  void _setSelectedPos(double? x, double? y) {
    final key = _selectedKey;
    if (key == null) return;
    final px = (x ?? key.icon.position.relX).clamp(0.0, 100.0);
    final py = (y ?? key.icon.position.relY).clamp(0.0, 100.0);
    _updateSelectedKey(key.copyWith(
      icon: key.icon.copyWith(
        position: VKPosition(relX: px, relY: py, layout: key.icon.position.layout),
      ),
    ));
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
    final i = ctrl.selectedIndex;
    if (i == null) return;
    ctrl.removeKey(i);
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
      ctrl.renamePlan(name.trim());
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
    ctrl.clearAll();
  }

  /// Step 1 of adding a key: open the full-screen picker. The picker writes
  /// the new keys straight into the plan and returns the labels it added, so
  /// the last one can be selected for the step-2 adjustment panel.
  Future<void> _openPicker({required bool combo}) async {
    final added = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute<List<String>>(
        builder: (_) => VKPickerPage(
          controller: ctrl,
          mode: combo ? VKPickerMode.combo : VKPickerMode.single,
        ),
      ),
    );
    if (added == null || added.isEmpty) return;
    // Make sure the floating toolbar / adjustment panel (step 2) is up, so
    // the user can immediately adjust the key that was just picked.
    if (!ctrl.editing) ctrl.beginEdit();
    // Select the key that was added last so the floating adjustment panel
    // opens on it (step 2). Search from the end so a duplicated label still
    // points at the key that was just added.
    final last = added.last;
    final keys = ctrl.plan.virtualKeys;
    var index = -1;
    for (var i = keys.length - 1; i >= 0; i--) {
      if (keys[i].label == last) {
        index = i;
        break;
      }
    }
    if (index >= 0) {
      ctrl.setSelectedIndex(index);
    }
  }

  /// "+ 单个按键" — step 1, pick a single key from the catalog.
  Future<void> _pickKeyToAdd() => _openPicker(combo: false);

  /// "+ 组合键" — step 1, pick 2~4 keys that form one chord.
  Future<void> _openComboEditor() => _openPicker(combo: true);

  void _toggleView3D() {
    setState(() => _view3DControl = !_view3DControl);
    showToast(_view3DControl ? '3D视角控制已开启' : '3D视角控制已关闭');
  }

  void _onDragUpdate(VirtualKey key, DragUpdateDetails d, Size canvas) {
    if (!ctrl.editing) return;
    final keys = ctrl.plan.virtualKeys;
    // Prefer the index captured on pan start; fall back to a lookup for the
    // case where the drag was started without a pan-start event.
    //
    // `idx` is declared as a non-nullable `int` on purpose: a nullable
    // variable that is reassigned here would not be promoted to `int`
    // inside the `setState` closure below, which fails to compile.
    var idx = _dragIndex ?? -1;
    if (idx < 0 || idx >= keys.length) {
      idx = keys.indexOf(key);
    }
    if (idx < 0 || idx >= keys.length) return;
    final current = keys[idx];
    final newX = (current.icon.position.relX + d.delta.dx / canvas.width * 100)
        .clamp(0.0, 100.0);
    final newY = (current.icon.position.relY + d.delta.dy / canvas.height * 100)
        .clamp(0.0, 100.0);
    final updated = current.copyWith(
      icon: current.icon.copyWith(
        position: VKPosition(
          relX: newX,
          relY: newY,
          layout: current.icon.position.layout,
        ),
      ),
    );
    setState(() => ctrl.updateKey(idx, updated));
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
      vkHitTestOverlayUi = null;
      _keyAreas.clear();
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
      _keyAreas
        ..clear()
        ..addAll(keyAreas);

      // The overlay is placed inside the canvas widget, so its local
      // coordinates match the canvas' ones.
      vkHitTestVirtualKey = (Offset position) {
        for (final area in _keyAreas) {
          if ((position - area.$1).distance <= area.$2) {
            return true;
          }
        }
        return false;
      };

      // Hit test for everything the overlay draws on top of the remote
      // screen: the virtual keys *and* the floating edit menu. The canvas
      // gesture layer is an ancestor of the overlay and therefore receives
      // the menu's pointer events as well; it uses this test to ignore
      // them, so that clicking a slider of the menu never clicks the
      // remote screen.
      vkHitTestOverlayUi = (Offset position) => _isOnOverlayUi(position);

      if (ctrl.editing) {
        children.add(Positioned(
          top: 6,
          left: 8,
          right: 8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_menuCollapsed) ...[
                _buildEditBar(context),
                // The handle stays directly under the toolbar so that it is
                // always in the same place, no matter whether the menu is
                // expanded or collapsed.
                _buildCollapseHandle(),
                if (_adjustPanelVisible) _buildAdjustPanel(context),
              ] else
                _buildCollapseHandle(),
            ],
          ),
        ));

        // The overflow menu is drawn inside the overlay so that it is part of
        // the overlay's own UI: the canvas gesture layer then ignores every
        // gesture that starts on it (no click leaks through to the remote
        // screen).
        if (_overflowMenuOpen && !_menuCollapsed) {
          children.add(_buildOverflowMenu(context, canvas));
        }
      }

      // Full-screen raw pointer observer: detects the second finger's tap on
      // the canvas while the mouse-icon key is held, which the canvas' tap
      // recogniser does not report reliably in that situation.
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerCancel,
        child: Stack(key: _overlayKey, children: children),
      );
    });
  }

  /// Measure the floating menu so that the canvas layer can ignore the
  /// gestures that start on it.
  ///
  /// Every part of the menu is measured on its own and stored in
  /// [_editUiRects]. The results are expressed in canvas coordinates (the
  /// overlay is laid out inside the canvas widget, so the two spaces are
  /// identical).
  ///
  /// Measuring the parts separately matters for the collapsed state: only
  /// the small handle is on screen then, so only that little area must be
  /// blocked — the rest of the top strip stays usable for the remote
  /// screen.
  void _measureEditUi() {
    _editUiRects.clear();
    _overflowMenuRect = null;
    _overflowButtonRect = null;
    if (!ctrl.editing) {
      return;
    }
    final overlayContext = _overlayKey.currentContext;
    if (overlayContext == null) {
      return;
    }
    final overlayObject = overlayContext.findRenderObject();
    if (overlayObject is! RenderBox || !overlayObject.hasSize) {
      return;
    }
    for (final key in <GlobalKey>[
      _editBarKey,
      _adjustPanelKey,
      _handleKey,
    ]) {
      final rect = _measureKey(key, overlayObject);
      if (rect != null) {
        _editUiRects.add(rect);
      }
    }
    // The overflow menu and its button are part of the overlay's own UI as
    // well: a tap on them must never reach the remote screen.
    final menuRect = _measureKey(_overflowMenuKey, overlayObject);
    if (menuRect != null) {
      _overflowMenuRect = menuRect;
      _editUiRects.add(menuRect);
    }
    final buttonRect = _measureKey(_overflowButtonKey, overlayObject);
    if (buttonRect != null) {
      _overflowButtonRect = buttonRect;
    }
  }

  /// Measure one part of the overlay and return its rect in canvas
  /// coordinates, or null when it is not laid out.
  Rect? _measureKey(GlobalKey key, RenderBox ancestor) {
    final context = key.currentContext;
    if (context == null) return null;
    final object = context.findRenderObject();
    if (object is! RenderBox || !object.hasSize) return null;
    final origin = object.localToGlobal(Offset.zero, ancestor: ancestor);
    return origin & object.size;
  }

  // ---- pointer tracking / right click -------------------------------------

  /// True when the position is on the overlay's own UI, i.e. on a virtual key
  /// or on the floating edit menu.
  ///
  /// The positions are in canvas coordinates: the overlay is laid out inside
  /// the canvas widget, so both spaces are identical.
  bool _isOnOverlayUi(Offset localPosition) {
    for (final area in _keyAreas) {
      if ((localPosition - area.$1).distance <= area.$2) {
        return true;
      }
    }
    _measureEditUi();
    for (final rect in _editUiRects) {
      if (rect.contains(localPosition)) {
        return true;
      }
    }
    return false;
  }

  void _onPointerDown(PointerDownEvent e) {
    _pointerDownPositions[e.pointer] = e.position;
    _pointerDownLocalPositions[e.pointer] = e.localPosition;
    // Remember whether this pointer belongs to the overlay (a virtual key or
    // the floating menu) instead of the remote screen.
    _pointerOnOverlayUi[e.pointer] = _isOnOverlayUi(e.localPosition);
    // A tap outside of the overflow menu closes it. The tap itself is *not*
    // swallowed: dismissing a menu by tapping somewhere else is the usual
    // behaviour, and that tap still belongs to the remote screen.
    _closeOverflowMenuOutside(e.localPosition);
    // Drop a stale "click already sent" flag. The canvas layer always
    // consumes it while the very same pointer-up event is dispatched, so
    // anything left over belongs to an earlier gesture that the canvas did
    // not recognise as a tap (a long press, for example) and must not
    // swallow the next tap.
    vkTakeCanvasClickConsumed();
    vkTakeRightClickConsumed();
  }

  /// Close the overflow menu when the user taps outside of it.
  ///
  /// The tap is deliberately not consumed: the pointer still reaches the
  /// remote screen, which is what the user expects when a menu is
  /// dismissed. Taps on the menu itself and on the overflow button are left
  /// alone — the button toggles the menu, the menu handles its own items.
  void _closeOverflowMenuOutside(Offset localPosition) {
    if (!_overflowMenuOpen) return;
    final menu = _overflowMenuRect;
    if (menu != null && menu.contains(localPosition)) return;
    final button = _overflowButtonRect;
    if (button != null && button.contains(localPosition)) return;
    if (mounted) setState(() => _overflowMenuOpen = false);
  }

  void _onPointerCancel(PointerCancelEvent e) {
    _pointerDownPositions.remove(e.pointer);
    _pointerDownLocalPositions.remove(e.pointer);
    _pointerOnOverlayUi.remove(e.pointer);
  }

  /// A pointer that goes up while the mouse-icon key is held, and that did not
  /// start on the icon itself, is a right click on the remote canvas.
  ///
  /// The same applies to a virtual modifier key (ctrl / shift / alt / meta):
  /// while it is held, a tap on the remote screen becomes a *modified* left
  /// click at the tapped position.
  Future<void> _onPointerUp(PointerUpEvent e) async {
    final start = _pointerDownPositions.remove(e.pointer);
    final localStart = _pointerDownLocalPositions.remove(e.pointer);
    final onOverlayUi = _pointerOnOverlayUi.remove(e.pointer) ?? false;
    // A pointer that started on the overlay itself (a virtual key, the
    // floating menu) must never produce a click on the remote screen.
    if (onOverlayUi) return;
    // The finger that holds the mouse icon must not trigger the click.
    if (e.pointer == vkRightClickModifierPointer) return;
    // Only a tap (no significant movement) counts as a click.
    if (start != null && (e.position - start).distance > kRightClickSlop) return;

    if (vkRightClickModifierHeld) {
      vkConsumeRightClick();
      // Move the remote mouse to the tapped position first, so the right
      // click lands where the user tapped instead of wherever the mouse
      // happened to be.
      final moveMouseTo = widget.moveMouseTo;
      if (moveMouseTo != null && localStart != null) {
        await moveMouseTo(localStart);
      }
      await _dispatcher.tap('MOUSE_SECONDARY');
      return;
    }

    // A virtual modifier key (ctrl / shift / alt / meta) is held: the tap
    // on the remote screen becomes a left click that carries the modifier.
    // The mouse is moved to the tapped position first, so that the click
    // lands where the user tapped.
    //
    // The flag is raised *before* the first await so that the canvas layer,
    // which handles the same pointer event right after this listener, sees
    // it and suppresses its own click.
    if (vkModifierHeld) {
      vkConsumeCanvasClick();
      final moveMouseTo = widget.moveMouseTo;
      if (moveMouseTo != null && localStart != null) {
        await moveMouseTo(localStart);
      }
      await _dispatcher.tap('MOUSE_PRIMARY');
    }
  }

  // ---- single key press / lock -------------------------------------------

  /// The finger went down on an ordinary virtual key.
  ///
  /// With the "按下后 锁定" (press and lock) mode the key stays pressed
  /// after the finger is lifted; tapping it again releases it. Without the
  /// mode the key is released when the finger is lifted.
  void _onKeyTapDown(VirtualKey key) {
    final label = key.label;
    if (!key.extra.pressAndLock) {
      _downKeys.add(label);
      _safeSetState();
      _dispatcher.down(label);
      return;
    }
    if (_lockedKeys.remove(label)) {
      // The key was locked: this tap releases it again.
      _pressUnlock[label] = true;
      _downKeys.remove(label);
      _safeSetState();
      _dispatcher.up(label);
    } else {
      // The key was not pressed: press it and keep it pressed.
      _lockedKeys.add(label);
      _downKeys.add(label);
      _safeSetState();
      _dispatcher.down(label);
    }
  }

  /// The finger was lifted from an ordinary virtual key.
  void _onKeyTapUp(VirtualKey key) {
    final label = key.label;
    _pressUnlock.remove(label);
    if (key.extra.pressAndLock) {
      // The key stays pressed (locked) until it is tapped again.
      return;
    }
    _downKeys.remove(label);
    _safeSetState();
    _dispatcher.up(label);
  }

  /// The gesture on an ordinary virtual key was cancelled (e.g. a long press
  /// opened the edit mode). The press that happened in [_onKeyTapDown] has to
  /// be undone, otherwise the key would stay pressed on the peer.
  void _onKeyTapCancel(VirtualKey key) {
    final label = key.label;
    if (!key.extra.pressAndLock) {
      _downKeys.remove(label);
      _safeSetState();
      _dispatcher.up(label);
      return;
    }
    final wasUnlock = _pressUnlock.remove(label) ?? false;
    if (wasUnlock) {
      // The tap released the key -> press it again.
      _lockedKeys.add(label);
      _downKeys.add(label);
      _safeSetState();
      _dispatcher.down(label);
    } else {
      // The tap pressed the key -> release it again.
      _lockedKeys.remove(label);
      _downKeys.remove(label);
      _safeSetState();
      _dispatcher.up(label);
    }
  }

  Widget _buildKey(VirtualKey key, double radius, Size canvas) {
    final isWheel = key.type == VKType.directionalMouseScroll ||
        key.label == 'WHEEL_BOTH';
    final isModifier = key.label == 'RMB_MODIFIER';
    // ctrl / shift / alt / meta: holding them keeps the key really pressed
    // on the peer, so that the next tap on the remote screen becomes a
    // modified click.
    final isVirtualModifier = _dispatcher.isModifierLabel(key.label);
    final isJoystick = key.type == VKType.directionSwipeHold;
    final selected =
        ctrl.editing && ctrl.selectedIndex == ctrl.plan.virtualKeys.indexOf(key);
    final opacity = (key.icon.opacity / 100).clamp(0.05, 1.0);
    // A key that is logically down (held by a finger, or locked with the
    // "按下后 锁定" mode) is painted in a different colour.
    final isDown = _downKeys.contains(key.label);
    final Color color;
    if (ctrl.editing) {
      color = (selected ? Colors.blue : Colors.orange).withOpacity(0.35);
    } else if (isDown) {
      color = Colors.blueAccent.withOpacity(0.55 * opacity);
    } else {
      color = Colors.black.withOpacity(
          (isWheel || isJoystick ? 0.12 : 0.28) * opacity);
    }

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
        onTap: () => ctrl.setSelectedIndex(ctrl.plan.virtualKeys.indexOf(key)),
        onLongPress: _toggleEdit,
        // The index is captured when the drag starts: while dragging, the
        // plan entry is replaced by a new VirtualKey instance, so looking it
        // up again by identity would fail on the second update.
        onPanStart: (_) {
          final index = ctrl.plan.virtualKeys.indexOf(key);
          _dragIndex = index;
          // The dragged key becomes the selected one, so re-opening the
          // menu shows the adjustment panel for exactly this key.
          if (ctrl.selectedIndex != index) {
            ctrl.setSelectedIndex(index);
          }
          // Repositioning a key needs a free view of the remote screen, so
          // the floating menu folds away while the key is dragged. The
          // little handle stays and brings the menu back.
          if (!_menuCollapsed) {
            setState(() => _menuCollapsed = true);
          }
        },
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

    // Modifier keys (ctrl / shift / alt / meta): hold the finger on the key
    // to keep it really pressed on the peer; the next tap on the remote
    // screen then becomes a modified click.
    //
    // Raw pointer events are used so that holding the key does not compete
    // in the gesture arena with a second finger tapping the canvas below.
    // In edit mode the key falls through to the normal GestureDetector
    // below so it can still be dragged.
    if (isVirtualModifier && !ctrl.editing) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _onModifierPointerDown(e, key),
        onPointerUp: (e) => _onModifierPointerUp(e, key),
        onPointerCancel: (e) => _onModifierPointerCancel(e),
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
      onTapDown: (_) => _onKeyTapDown(key),
      onTapUp: (_) => _onKeyTapUp(key),
      onTapCancel: () => _onKeyTapCancel(key),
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
      key: _editBarKey,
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
            _editButton('取消', _cancelEdit, muted: true),
            _editButton('保存', _commitEdit, primary: true),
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

  /// 取消 — restore the plan as it was when edit mode was entered.
  void _cancelEdit() {
    _releaseAll();
    _menuCollapsed = false;
    _overflowMenuOpen = false;
    ctrl.cancelEdit();
  }

  /// 保存 — persist the plan and leave edit mode.
  Future<void> _commitEdit() async {
    _releaseAll();
    _menuCollapsed = false;
    _overflowMenuOpen = false;
    await ctrl.commitEdit();
  }

  /// The settings / preset / import / export actions that used to occupy the
  /// old edit bar are kept in an overflow menu so the toolbar can match UU's.
  ///
  /// The menu is drawn *inside* the overlay instead of using a
  /// [PopupMenuButton]: a popup menu is a Navigator route that lives in the
  /// app's overlay, i.e. outside the canvas widget tree. The canvas gesture
  /// layer is not an ancestor of it, so the canvas could not recognise that
  /// the tap belonged to the menu and the click leaked through to the
  /// remote screen. As part of the overlay the menu is covered by the
  /// overlay's hit test, and its items can be styled for the dark toolbar.
  Widget _moreButton(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: SizedBox(
        height: 30,
        child: ElevatedButton(
          key: _overflowButtonKey,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF263846),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5)),
          ),
          onPressed: () {
            setState(() => _overflowMenuOpen = !_overflowMenuOpen);
          },
          child: Icon(
            _overflowMenuOpen ? Icons.expand_less : Icons.more_vert,
            color: Colors.white,
            size: 18,
          ),
        ),
      ),
    );
  }

  /// The overflow menu itself, drawn inside the overlay.
  ///
  /// It is anchored right below the overflow button so it always shows up
  /// where the user expects it, and it is measured like the other menu parts
  /// so that the canvas gesture layer ignores every gesture that starts on
  /// it.
  Widget _buildOverflowMenu(BuildContext context, Size canvas) {
    // The button sits at the right end of the edit bar. The menu is placed
    // below it and its right edge is aligned with the button's right edge.
    const width = 132.0;
    final button = _overflowButtonRect;
    var right = 8.0;
    var top = 44.0;
    // The edit bar is horizontally scrollable, so the button can be scrolled
    // out of sight. In that case the fallback position is used.
    final buttonVisible =
        button != null && button.left >= 0 && button.right <= canvas.width;
    if (buttonVisible) {
      // `right` is the distance to the *right edge* of the canvas.
      right = canvas.width - button.right;
      if (right < 8) right = 8;
      final maxRight = canvas.width - width - 8;
      if (maxRight > 8 && right > maxRight) right = maxRight;
      top = button.bottom + 2;
      // Keep the menu on the screen: when there is not enough room below
      // the button, it is moved up.
      const estimatedHeight = 210.0;
      final maxTop = canvas.height - estimatedHeight - 8;
      if (top > maxTop) top = maxTop < 0 ? 8 : maxTop;
      if (top < 6) top = 6;
    }
    return Positioned(
      top: top,
      right: right,
      child: Material(
        color: const Color(0xF01A2733),
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: Container(
          key: _overflowMenuKey,
          width: width,
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF3C7BFF), width: 1),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _overflowItem(
                  '添加按键', Icons.add, () => _openPicker(combo: false)),
              _overflowItem('预设', Icons.dashboard_customize, () async {
                await _pickPreset(context);
                ctrl.setSelectedIndex(null);
              }),
              _overflowItem('导出', Icons.file_upload_outlined, _exportPlan),
              _overflowItem('导入', Icons.file_download_outlined, () async {
                await _importPlan();
                ctrl.setSelectedIndex(null);
              }),
              _overflowItem('默认', Icons.restart_alt, () async {
                await ctrl.replacePlan(buildDefaultVKPlan());
                ctrl.setSelectedIndex(null);
                showToast('VK plan reset');
              }),
            ],
          ),
        ),
      ),
    );
  }

  /// One entry of the overflow menu.
  Widget _overflowItem(String label, IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: () {
        // Close the menu first: the actions open a dialog / a page, and the
        // menu must not stay on top of them.
        if (mounted) setState(() => _overflowMenuOpen = false);
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 16, color: Colors.white),
            const SizedBox(width: 10),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  /// UU's per-key adjustment panel: name, size, opacity and press behaviour.
  Widget _buildAdjustPanel(BuildContext context) {
    final key = _selectedKey;
    final size = key == null ? 5.0 : _radiusToSize(key.icon.radius);
    final opacity = key == null ? 100.0 : key.icon.opacity;
    final pressMode = key == null ? 0 : _pressModeOf(key);
    final posX = key == null ? 50.0 : key.icon.position.relX;
    final posY = key == null ? 50.0 : key.icon.position.relY;

    return Container(
      key: _adjustPanelKey,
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
          Row(
            children: [
              const Text('位置：',
                  style: TextStyle(color: Colors.white, fontSize: 12)),
              const Text('X',
                  style: TextStyle(color: Colors.white60, fontSize: 11)),
              Expanded(
                child: Slider(
                  value: posX,
                  min: 0,
                  max: 100,
                  divisions: 100,
                  activeColor: Colors.blueAccent,
                  onChanged: key == null ? null : (v) => _setSelectedPos(v, null),
                ),
              ),
              const Text('Y',
                  style: TextStyle(color: Colors.white60, fontSize: 11)),
              Expanded(
                child: Slider(
                  value: posY,
                  min: 0,
                  max: 100,
                  divisions: 100,
                  activeColor: Colors.blueAccent,
                  onChanged: key == null ? null : (v) => _setSelectedPos(null, v),
                ),
              ),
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

  /// The small handle that collapses / expands the floating menu.
  ///
  /// It always stays on screen while the edit mode is active:
  ///  - menu expanded: it sits right under the toolbar and folds the whole
  ///    menu (toolbar + adjustment panel) away,
  ///  - menu collapsed: it is the only thing left on the screen, so the
  ///    remote picture is not covered anymore; tapping it brings the menu
  ///    back.
  Widget _buildCollapseHandle() {
    // `heightFactor: 1` makes the handle exactly as tall as its icon
    // instead of stretching over the whole remaining height of the column.
    return Align(
      alignment: Alignment.center,
      heightFactor: 1,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _menuCollapsed = !_menuCollapsed);
        },
        child: Container(
          key: _handleKey,
          width: 46,
          height: 20,
          decoration: BoxDecoration(
            color: const Color(0xD9263846),
            borderRadius: _menuCollapsed
                ? BorderRadius.circular(10)
                : const BorderRadius.vertical(bottom: Radius.circular(10)),
          ),
          child: Icon(
            _menuCollapsed ? Icons.expand_more : Icons.expand_less,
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
