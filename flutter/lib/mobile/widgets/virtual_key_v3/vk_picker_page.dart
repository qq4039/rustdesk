// Step 1 of adding a virtual key: a full-screen picker.
//
// The user picks either a single key or a combination of 2~4 keys here. The
// page never adjusts size / position / appearance — that is step 2 and lives
// in the floating overlay menu on the remote screen (see vk_overlay.dart).
//
// The two steps are deliberately kept apart:
//   * this page: "点击下方按键 添加对应按键 到主屏" (single) or
//     "点击下方按键 添加2~4个对应按键 添加组合键" (combo)
//   * overlay  : 按键大小 / 不透明度 / 按下后 / 拖动改位置 / 改名 / 删除
//
// Keys are written into the live plan as soon as they are picked, so the
// remote screen shows them right away. The list of labels added during this
// session is returned to the caller (the overlay), which then selects the
// last one so the step-2 adjustment panel opens on it.

import 'package:flutter/material.dart';

// See the note in vk_overlay.dart: hide common.dart's own `Dialog` so it does
// not clash with material's `Dialog`.
import '../../../common.dart' hide Dialog;
import 'vk_catalog.dart';
import 'vk_model.dart';
import 'vk_overlay.dart';

/// Which kind of selection the page offers.
enum VKPickerMode {
  /// Pick a single key (or a function key / joystick).
  single,

  /// Pick 2~4 keys that are combined into one chord.
  combo,
}

/// Slots used when a key is added, spread around the edges of the canvas so
/// the centre of the remote screen stays usable.
const List<Offset> _kDefaultSlots = [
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
  Offset(20, 94),
  Offset(35, 94),
  Offset(50, 94),
  Offset(65, 94),
  Offset(80, 94),
  Offset(20, 6),
  Offset(40, 6),
  Offset(60, 6),
  Offset(80, 6),
];

/// Full-screen key picker.
class VKPickerPage extends StatefulWidget {
  final VKOverlayController controller;

  /// Starts in the combo editor instead of the plain catalog.
  final VKPickerMode mode;

  const VKPickerPage({
    super.key,
    required this.controller,
    this.mode = VKPickerMode.single,
  });

  @override
  State<VKPickerPage> createState() => _VKPickerPageState();
}

class _VKPickerPageState extends State<VKPickerPage>
    with SingleTickerProviderStateMixin {
  /// Catalog tab (主键盘 / 鼠标按键与轮盘 / 功能键).
  late final TabController _tab = TabController(length: 3, vsync: this);

  /// Combo tab (主键盘 / 鼠标按键).
  late final TabController _comboTab = TabController(length: 2, vsync: this);

  /// True while the combo editor is open.
  late bool _comboMode = widget.mode == VKPickerMode.combo;

  /// True when the page itself was opened in combo mode (the overlay's
  /// "+ 组合键" button). Saving then closes the page and hands the combo
  /// back to the caller.
  late final bool _openedAsCombo = widget.mode == VKPickerMode.combo;

  /// True when the combo editor was entered from the catalog (宏按键), so the
  /// back arrow returns to the catalog instead of leaving the page.
  bool _comboReachableFromCatalog = false;

  /// Keys collected in the combo editor.
  final List<VKCatalogItem> _comboKeys = [];

  /// Labels added during this session, returned to the caller.
  final List<String> _added = [];

  /// Shows the numeric keypad cluster instead of the control-key cluster.
  bool _numericCluster = false;

  VKOverlayController get ctrl => widget.controller;

  TabController get activeTab => _comboMode ? _comboTab : _tab;

  @override
  void dispose() {
    _tab.dispose();
    _comboTab.dispose();
    super.dispose();
  }

  // ---- plan editing ------------------------------------------------------

  /// Appends [key] to the live plan.
  ///
  /// The new key is persisted right away (step 1 is complete on its own) so
  /// it survives even if the user never enters the step-2 panel.
  void _appendKey(VirtualKey key) {
    ctrl.addKey(key);
    ctrl.savePlan();
    _added.add(key.label);
  }

  /// Builds a key at the next free default slot.
  VirtualKey _buildKey(
    String label,
    String display, {
    VKType type = VKType.singleKey,
    String description = '',
    List<VKMacroStep> steps = const [],
    double radius = 20,
  }) {
    final plan = ctrl.plan;
    final slot = _kDefaultSlots[plan.virtualKeys.length % _kDefaultSlots.length];
    return VirtualKey(
      label: label,
      displayName: display,
      type: type,
      description: description,
      macroSteps: steps,
      icon: VKIcon(
        position: VKPosition(relX: slot.dx, relY: slot.dy),
        radius: radius,
      ),
    );
  }

  /// Adds a single catalog entry to the plan.
  void _addSingle(VKCatalogItem item) {
    final steps = item.macroSteps
        .map((s) => VKMacroStep(label: s.label, durationMs: s.durationMs))
        .toList();
    _appendKey(_buildKey(
      item.label,
      item.display,
      type: item.type,
      description: item.description,
      steps: steps,
      radius: item.type == VKType.directionSwipeHold ? 46 : 20,
    ));
    setState(() {});
    showToast('已添加 ${item.display}');
  }

  // ---- combo editor ------------------------------------------------------

  void _enterCombo() {
    setState(() {
      _comboMode = true;
      _comboReachableFromCatalog = true;
      _comboKeys.clear();
      _comboTab.index = 0;
    });
  }

  void _leaveCombo() {
    if (!_comboReachableFromCatalog) {
      _close();
      return;
    }
    setState(() {
      _comboMode = false;
      _comboReachableFromCatalog = false;
      _comboKeys.clear();
    });
  }

  void _addComboKey(VKCatalogItem item) {
    if (_comboKeys.length >= 4) {
      showToast('组合键最多 4 个按键');
      return;
    }
    setState(() => _comboKeys.add(item));
  }

  void _removeComboKey(int index) {
    setState(() => _comboKeys.removeAt(index));
  }

  /// Combines the selected keys into one chord key and adds it to the plan.
  ///
  /// The label uses the `COMBO:` prefix understood by the dispatcher: every
  /// key but the last one is held down as a modifier while the last one is
  /// pressed (Ctrl + D becomes `COMBO:CTRL_LEFT,D`).
  void _saveCombo() {
    if (_comboKeys.length < 2) {
      showToast('请添加 2~4 个按键');
      return;
    }
    final labels = _comboKeys.map((k) => k.label).toList();
    final display = _comboKeys.map((k) => k.display).join('+');
    final label = 'COMBO:${labels.join(',')}';
    _appendKey(_buildKey(
      label,
      display.length > 8 ? '${display.substring(0, 8)}…' : display,
      type: VKType.macroSequence,
      description: '组合键',
    ));
    setState(() {
      _comboMode = false;
      _comboReachableFromCatalog = false;
      _comboKeys.clear();
    });
    showToast('组合键已添加');
    // When the page was opened in combo mode the whole job is done, so go
    // back to the caller right away.
    if (_openedAsCombo) _close();
  }

  void _close() {
    Navigator.pop(context, _added);
  }

  // ---- build -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Intercept the system back gesture so the list of added keys is handed
    // back to the caller just like the toolbar's back arrow does.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _close();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF18191C),
        appBar: AppBar(
          backgroundColor: const Color(0xFF202125),
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios),
            onPressed: _comboMode ? _leaveCombo : _close,
          ),
          title: _buildTitle(),
          actions: _comboMode
              ? [
                  TextButton(
                    onPressed: () => setState(() => _comboKeys.clear()),
                    child: const Text('清空',
                        style: TextStyle(color: Colors.white70)),
                  ),
                  TextButton(onPressed: _saveCombo, child: const Text('保存')),
                ]
              : null,
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (_comboMode) _buildComboSlots(),
              _buildAddedStrip(),
              TabBar(
                controller: activeTab,
                indicatorColor: Colors.blueAccent,
                labelColor: Colors.blueAccent,
                unselectedLabelColor: Colors.white60,
                tabs: _comboMode
                    ? const [
                        Tab(text: '主键盘'),
                        Tab(text: '鼠标按键'),
                      ]
                    : const [
                        Tab(text: '主键盘'),
                        Tab(text: '鼠标按键与轮盘'),
                        Tab(text: '功能键'),
                      ],
              ),
              Expanded(
                child: _comboMode ? _buildComboCatalog() : _buildCatalog(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTitle() {
    return RichText(
      text: TextSpan(
        style: const TextStyle(fontSize: 14, color: Colors.white70),
        children: _comboMode
            ? const [
                TextSpan(text: '点击下方按键 '),
                TextSpan(
                  text: '添加2~4个对应按键',
                  style: TextStyle(color: Colors.blueAccent),
                ),
                TextSpan(text: ' 添加组合键'),
              ]
            : const [
                TextSpan(text: '点击下方按键 '),
                TextSpan(
                  text: '添加对应按键',
                  style: TextStyle(color: Colors.blueAccent),
                ),
                TextSpan(text: ' 到主屏'),
              ],
      ),
    );
  }

  /// Read-only list of the keys added during this session. It only reports
  /// what has been added — moving / resizing them is step 2's job.
  Widget _buildAddedStrip() {
    if (_added.isEmpty) {
      return const SizedBox(height: 8);
    }
    return Container(
      height: 40,
      width: double.maxFinite,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final label in _added)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2B30),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  _displayOf(label),
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _displayOf(String label) {
    for (final key in ctrl.plan.virtualKeys) {
      if (key.label == label) return key.displayName;
    }
    return label;
  }

  Widget _buildComboSlots() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < _comboKeys.length; i++) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Text('+', style: TextStyle(color: Colors.white54)),
              ),
            _comboSlot(i, _comboKeys[i].display),
          ],
          if (_comboKeys.length < 4 && _comboKeys.isNotEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text('+', style: TextStyle(color: Colors.white54)),
            ),
          if (_comboKeys.length < 4)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.blueAccent, width: 1),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text('请添加',
                  style: TextStyle(color: Colors.blueAccent, fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _comboSlot(int index, String label) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF3A3B40),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(label,
              style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
        Positioned(
          right: -6,
          top: -6,
          child: GestureDetector(
            onTap: () => _removeComboKey(index),
            child: Container(
              width: 16,
              height: 16,
              decoration: const BoxDecoration(
                color: Colors.red,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.close, size: 12, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCatalog() {
    return TabBarView(
      controller: _tab,
      children: [
        _buildKeyboardTab(),
        _buildMouseTab(),
        _buildFunctionTab(),
      ],
    );
  }

  Widget _buildComboCatalog() {
    return TabBarView(
      controller: _comboTab,
      children: [
        _buildKeyboardTab(combo: true),
        _buildMouseTab(combo: true),
      ],
    );
  }

  // ---- keyboard tab ------------------------------------------------------

  Widget _buildKeyboardTab({bool combo = false}) {
    final rows = <List<VKKeyCell>>[...vkKeyboardRows];
    final cluster = _numericCluster ? vkNumericClusterRows : vkControlClusterRows;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _toggleButton('控制键', !_numericCluster,
                  () => setState(() => _numericCluster = false)),
              _toggleButton('数字键', _numericCluster,
                  () => setState(() => _numericCluster = true)),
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
                    for (final row in rows)
                      Row(
                        children: [
                          for (final cell in row)
                            Expanded(
                              flex: (cell.flex * 10).round(),
                              child: _keyButton(cell.label, cell.display,
                                  combo: combo),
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
                              child: _keyButton(cell.label, cell.display,
                                  combo: combo),
                            ),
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

  Widget _toggleButton(String text, bool active, VoidCallback onPressed) {
    return SizedBox(
      width: 64,
      height: 28,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor:
              active ? Colors.blueAccent : const Color(0xFF3A3B40),
          padding: EdgeInsets.zero,
        ),
        onPressed: onPressed,
        child: Text(text,
            style: const TextStyle(fontSize: 11, color: Colors.white)),
      ),
    );
  }

  Widget _keyButton(String label, String display, {bool combo = false}) {
    return Padding(
      padding: const EdgeInsets.all(1.5),
      child: SizedBox(
        height: catalogKeyHeight,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF3A3B40),
            foregroundColor: Colors.white,
            padding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4)),
          ),
          onPressed: () {
            final item = VKCatalogItem(label, display);
            if (combo) {
              _addComboKey(item);
            } else {
              _addSingle(item);
            }
          },
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(display, style: const TextStyle(fontSize: 11)),
          ),
        ),
      ),
    );
  }

  // ---- mouse tab ---------------------------------------------------------

  Widget _buildMouseTab({bool combo = false}) {
    final items = <Widget>[];
    if (!combo) {
      items.add(Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _joystickCard(kWASDJoystick),
          _joystickCard(kArrowJoystick),
        ],
      ));
      items.add(const SizedBox(height: 10));
    }
    // The combo editor only offers the five mouse buttons.
    final groups = combo ? [vkMouseGroups.first] : vkMouseGroups;
    for (final group in groups) {
      items.add(Text(group.title,
          style: const TextStyle(color: Colors.white70, fontSize: 12)));
      items.add(const SizedBox(height: 4));
      items.add(Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final item in group.items)
            SizedBox(
              width: 76,
              height: catalogKeyHeight + 12,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF3A3B40),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                ),
                onPressed: () {
                  if (combo) {
                    _addComboKey(item);
                  } else {
                    _addSingle(item);
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(item.icon ?? Icons.mouse, size: 20),
                    Text(item.display,
                        style: const TextStyle(fontSize: 10)),
                  ],
                ),
              ),
            ),
        ],
      ));
      items.add(const SizedBox(height: 10));
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: items),
    );
  }

  Widget _joystickCard(VKCatalogItem item) {
    return GestureDetector(
      onTap: () => _addSingle(item),
      child: Container(
        width: 150,
        height: 150,
        decoration: const BoxDecoration(
          color: Color(0xFF22242A),
          shape: BoxShape.circle,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            const Icon(Icons.radio_button_unchecked,
                size: 52, color: Colors.white24),
            if (item == kWASDJoystick)
              const Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(top: 18, child: Text('W',
                      style: TextStyle(color: Colors.white, fontSize: 12))),
                  Positioned(left: 22, child: Text('A',
                      style: TextStyle(color: Colors.white, fontSize: 12))),
                  Positioned(right: 22, child: Text('D',
                      style: TextStyle(color: Colors.white, fontSize: 12))),
                  Positioned(bottom: 18, child: Text('S',
                      style: TextStyle(color: Colors.white, fontSize: 12))),
                ],
              )
            else
              const Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(top: 14, child: Icon(Icons.arrow_upward,
                      size: 16, color: Colors.white)),
                  Positioned(left: 18, child: Icon(Icons.arrow_back,
                      size: 16, color: Colors.white)),
                  Positioned(right: 18, child: Icon(Icons.arrow_forward,
                      size: 16, color: Colors.white)),
                  Positioned(bottom: 14, child: Icon(Icons.arrow_downward,
                      size: 16, color: Colors.white)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  // ---- function tab ------------------------------------------------------

  Widget _buildFunctionTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.7,
        children: [
          for (final card in vkFunctionCards) _functionCard(card),
        ],
      ),
    );
  }

  Widget _functionCard(VKCatalogItem card) {
    return GestureDetector(
      onTap: () {
        if (card.label == 'FUNC:MACRO') {
          _enterCombo();
        } else {
          _addSingle(card);
        }
      },
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFF2A2B30),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(card.icon ?? Icons.touch_app, color: Colors.white70, size: 22),
            const SizedBox(height: 4),
            Text(card.display,
                style: const TextStyle(color: Colors.white, fontSize: 12)),
            if (card.description.isNotEmpty)
              Text(
                card.description,
                style: const TextStyle(color: Colors.white38, fontSize: 8),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }
}
