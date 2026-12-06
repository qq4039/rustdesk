// UU-style virtual key settings page for the AArch64 Android remote client.
//
// Mirrors the five screenshots supplied by the user:
//   * header hint "点击下方按键 添加对应按键 到主屏"
//   * a preview of the main screen showing the keys already added
//   * tabs 主键盘 / 鼠标按键与轮盘 / 功能键
//   * a combo editor (2~4 keys, Ctrl + D + ...) with 清空 / 保存
//
// Every button on the catalog adds a [VirtualKey] to the working plan. Keys in
// the preview can be dragged to a new position or tapped to remove. Leaving
// the page persists the plan through the shared [VKOverlayController].

import 'package:flutter/material.dart';

import '../../../common.dart';
import 'vk_catalog.dart';
import 'vk_model.dart';
import 'vk_overlay.dart';

/// Default slots used when a key is added from the catalog. They spread keys
/// around the edges of the canvas, like UU does, leaving the centre clear for
// the remote screen.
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

class VKSettingsPage extends StatefulWidget {
  final VKOverlayController controller;

  /// Opens straight into the combo editor (used by the overlay's
  /// "+ 组合键" button).
  final bool startInComboMode;

  const VKSettingsPage({
    super.key,
    required this.controller,
    this.startInComboMode = false,
  });

  @override
  State<VKSettingsPage> createState() => _VKSettingsPageState();
}

class _VKSettingsPageState extends State<VKSettingsPage>
    with SingleTickerProviderStateMixin {
  late TabController _tab;
  late TabController _comboTab;
  late VKPlan _plan;

  // Combo editor state. [null] = normal catalog, otherwise the editor is open.
  bool _comboMode = false;
  final List<VKCatalogItem> _comboKeys = [];
  bool _comboNumeric = false;

  bool _numericCluster = false;

  VKOverlayController get ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _comboTab = TabController(length: 2, vsync: this);
    _comboMode = widget.startInComboMode;
    // Work on a copy so leaving without saving does not corrupt the live plan.
    _plan = VKPlan.fromPlanFile(ctrl.plan.toPlanFile());
  }

  @override
  void dispose() {
    _tab.dispose();
    _comboTab.dispose();
    super.dispose();
  }

  TabController get activeTab => _comboMode ? _comboTab : _tab;

  Future<void> _saveAndPop() async {
    await ctrl.replacePlan(_plan);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _back() => _saveAndPop();

  // ---- plan editing ------------------------------------------------------

  void _addKey(VKCatalogItem item) {
    final slot = _kDefaultSlots[_plan.virtualKeys.length % _kDefaultSlots.length];
    final steps = item.macroSteps
        .map((s) => VKMacroStep(label: s.label, durationMs: s.durationMs))
        .toList();
    setState(() {
      _plan = VKPlan(
        configInfo: _plan.configInfo,
        virtualKeys: [
          ..._plan.virtualKeys,
          VirtualKey(
            label: item.label,
            displayName: item.display,
            type: item.type,
            description: item.description,
            macroSteps: steps,
            icon: VKIcon(
              position: VKPosition(relX: slot.dx, relY: slot.dy),
              radius: item.type == VKType.directionSwipeHold ? 46 : 20,
            ),
          ),
        ],
      );
    });
  }

  void _moveKey(int index, DragUpdateDetails d, Size size) {
    final key = _plan.virtualKeys[index];
    final x = (key.icon.position.relX + d.delta.dx / size.width * 100)
        .clamp(0.0, 100.0);
    final y = (key.icon.position.relY + d.delta.dy / size.height * 100)
        .clamp(0.0, 100.0);
    final keys = List<VirtualKey>.from(_plan.virtualKeys);
    keys[index] = key.copyWith(
      icon: key.icon.copyWith(
        position: VKPosition(relX: x, relY: y, layout: key.icon.position.layout),
      ),
    );
    setState(() => _plan = VKPlan(configInfo: _plan.configInfo, virtualKeys: keys));
  }

  void _removeKey(int index) {
    final keys = List<VirtualKey>.from(_plan.virtualKeys);
    keys.removeAt(index);
    setState(() => _plan = VKPlan(configInfo: _plan.configInfo, virtualKeys: keys));
  }

  // ---- combo editor ------------------------------------------------------

  void _openCombo() {
    setState(() {
      _comboMode = true;
      _comboKeys.clear();
      _comboTab.index = 0;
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

  void _saveCombo() {
    if (_comboKeys.length < 2) {
      showToast('请添加 2~4 个按键');
      return;
    }
    final labels = _comboKeys.map((k) => k.label).toList();
    final display = labels.join('+');
    // The last key is the action, the preceding ones are modifiers. For
    // non-modifier sequences we encode it as a macro so all keys are typed.
    final label = 'MACRO:${labels.join(',')}';
    final steps = labels
        .map((l) => VKMacroStep(label: l, durationMs: 60))
        .toList();
    final slot =
        _kDefaultSlots[_plan.virtualKeys.length % _kDefaultSlots.length];
    setState(() {
      _plan = VKPlan(
        configInfo: _plan.configInfo,
        virtualKeys: [
          ..._plan.virtualKeys,
          VirtualKey(
            label: label,
            displayName: display.length > 6 ? '${display.substring(0, 6)}…' : display,
            type: VKType.macroSequence,
            macroSteps: steps,
            icon: VKIcon(
              position: VKPosition(relX: slot.dx, relY: slot.dy),
              radius: 20,
            ),
          ),
        ],
      );
      _comboMode = false;
      _comboKeys.clear();
    });
    showToast('组合键已添加');
  }

  // ---- build -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF18191C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF202125),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios),
          onPressed: _back,
        ),
        title: RichText(
          text: TextSpan(
            style: const TextStyle(fontSize: 14, color: Colors.white70),
            children: [
              const TextSpan(text: '点击下方按键 '),
              TextSpan(
                text: _comboMode ? '添加对应按键' : '添加对应按键',
                style: const TextStyle(color: Colors.blueAccent),
              ),
              TextSpan(text: _comboMode ? ' 添加组合键' : ' 到主屏'),
            ],
          ),
        ),
        actions: _comboMode
            ? [
                TextButton(
                  onPressed: () => setState(() => _comboKeys.clear()),
                  child: const Text('清空',
                      style: TextStyle(color: Colors.white70)),
                ),
                TextButton(onPressed: _saveCombo, child: const Text('保存')),
              ]
            : [
                TextButton(onPressed: _saveAndPop, child: const Text('完成')),
              ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _buildPreview(),
            if (_comboMode) _buildComboSlots(),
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
    );
  }

  Widget _buildPreview() {
    return Container(
      height: 150,
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2B30),
        borderRadius: BorderRadius.circular(6),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final children = <Widget>[];
        for (var i = 0; i < _plan.virtualKeys.length; i++) {
          final key = _plan.virtualKeys[i];
          if (!key.icon.visibility) continue;
          final cx = size.width * key.icon.position.relX / 100;
          final cy = size.height * key.icon.position.relY / 100;
          final r = key.icon.radius < 12 ? 14.0 : 16.0;
          children.add(Positioned(
            left: cx - r,
            top: cy - r,
            width: r * 2,
            height: r * 2,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _removeKey(i),
              onPanUpdate: (d) => _moveKey(i, d, size),
              child: Container(
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  key.displayName.isEmpty ? '●' : key.displayName,
                  style: const TextStyle(color: Colors.white, fontSize: 9),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ));
        }
        if (children.isEmpty) {
          children.add(const Center(
            child: Text('暂无按键，点击下方添加',
                style: TextStyle(color: Colors.white30, fontSize: 12)),
          ));
        }
        return Stack(children: children);
      }),
    );
  }

  Widget _buildComboSlots() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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
      controller: activeTab,
      children: [
        _buildKeyboardTab(),
        _buildMouseTab(),
        _buildFunctionTab(),
      ],
    );
  }

  Widget _buildComboCatalog() {
    return TabBarView(
      controller: activeTab,
      children: [
        _buildKeyboardTab(combo: true),
        _buildMouseTab(combo: true),
      ],
    );
  }

  Widget _buildKeyboardTab({bool combo = false}) {
    final rows = <List<VKKeyCell>>[...vkKeyboardRows];
    final cluster =
        combo ? _comboNumeric ? vkNumericClusterRows : vkControlClusterRows
            : _numericCluster ? vkNumericClusterRows
                : vkControlClusterRows;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!combo)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _toggleButton('控制键', !_numericCluster,
                    () => setState(() => _numericCluster = false)),
                _toggleButton('数字键', _numericCluster,
                    () => setState(() => _numericCluster = true)),
              ],
            ),
          if (combo && _comboKeys.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _toggleButton('控制键', !_comboNumeric,
                    () => setState(() => _comboNumeric = false)),
                _toggleButton('数字键', _comboNumeric,
                    () => setState(() => _comboNumeric = true)),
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
              _addKey(item);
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

  Widget _buildMouseTab({bool combo = false}) {
    final items = <Widget>[
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _joystickCard(kWASDJoystick),
          _joystickCard(kArrowJoystick),
        ],
      ),
      const SizedBox(height: 10),
    ];
    // Only the five mouse buttons are shown in the combo editor (screenshot 4).
    final groups = combo
        ? [vkMouseGroups.first]
        : vkMouseGroups;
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
                    _addKey(item);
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
      onTap: () => _addKey(item),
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
          _openCombo();
        } else {
          _addKey(card);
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
