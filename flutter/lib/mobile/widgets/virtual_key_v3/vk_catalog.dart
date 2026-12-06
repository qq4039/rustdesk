// Catalog of addable virtual keys, modelled after NetEase UU's
// "虚拟键设置" page (uuyc 4.49.0). The three tabs in the screenshots map to
// [vkKeyboardRows] (主键盘), [vkMouseGroups] (鼠标按键与轮盘) and
// [vkFunctionCards] (功能键). Every entry carries a UU-style label so it can
// be serialized into the same plan format used by v2 / UU itself.

import 'package:flutter/material.dart';

import '../../../common/widgets/vk_uu_presets.dart';
import 'vk_model.dart';

/// One button in the settings catalog.
class VKCatalogItem {
  final String label;
  final String display;
  final IconData? icon;
  final VKType type;
  final List<VKMacroStep> macroSteps;
  final String description;

  const VKCatalogItem(
    this.label,
    this.display, {
    this.icon,
    this.type = VKType.singleKey,
    this.macroSteps = const [],
    this.description = '',
  });
}

const double _kKeyW = 52;
const double _kKeyH = 46;

/// The main keyboard, row by row. [wide] marks keys that take extra width
/// (Tab/Caps/Shift/Enter/Space/Ctrl/Backspace) so the layout reads like UU's.
class VKKeyCell {
  final String label;
  final String display;
  final double flex;

  const VKKeyCell(this.label, this.display, [this.flex = 1]);
}

const List<List<VKKeyCell>> vkKeyboardRows = [
  [
    VKKeyCell('ESCAPE', 'Esc'),
    VKKeyCell('F1', 'F1'),
    VKKeyCell('F2', 'F2'),
    VKKeyCell('F3', 'F3'),
    VKKeyCell('F4', 'F4'),
    VKKeyCell('F5', 'F5'),
    VKKeyCell('F6', 'F6'),
    VKKeyCell('F7', 'F7'),
    VKKeyCell('F8', 'F8'),
    VKKeyCell('F9', 'F9'),
    VKKeyCell('F10', 'F10'),
    VKKeyCell('F11', 'F11'),
    VKKeyCell('F12', 'F12'),
  ],
  [
    VKKeyCell('BACKQUOTE', '`'),
    VKKeyCell('1', '1'),
    VKKeyCell('2', '2'),
    VKKeyCell('3', '3'),
    VKKeyCell('4', '4'),
    VKKeyCell('5', '5'),
    VKKeyCell('6', '6'),
    VKKeyCell('7', '7'),
    VKKeyCell('8', '8'),
    VKKeyCell('9', '9'),
    VKKeyCell('0', '0'),
    VKKeyCell('MINUS', '-'),
    VKKeyCell('EQUALS', '='),
    VKKeyCell('BACKSPACE', '⌫', 1.6),
  ],
  [
    VKKeyCell('TAB', 'Tab', 1.5),
    VKKeyCell('Q', 'Q'),
    VKKeyCell('W', 'W'),
    VKKeyCell('E', 'E'),
    VKKeyCell('R', 'R'),
    VKKeyCell('T', 'T'),
    VKKeyCell('Y', 'Y'),
    VKKeyCell('U', 'U'),
    VKKeyCell('I', 'I'),
    VKKeyCell('O', 'O'),
    VKKeyCell('P', 'P'),
    VKKeyCell('LBRACKET', '['),
    VKKeyCell('RBRACKET', ']'),
    VKKeyCell('BACKSLASH', '\\', 1.3),
  ],
  [
    VKKeyCell('CAPS_LOCK', 'Caps', 1.8),
    VKKeyCell('A', 'A'),
    VKKeyCell('S', 'S'),
    VKKeyCell('D', 'D'),
    VKKeyCell('F', 'F'),
    VKKeyCell('G', 'G'),
    VKKeyCell('H', 'H'),
    VKKeyCell('J', 'J'),
    VKKeyCell('K', 'K'),
    VKKeyCell('L', 'L'),
    VKKeyCell('SEMICOLON', ';'),
    VKKeyCell('APOSTROPHE', "'"),
    VKKeyCell('ENTER', 'Enter', 1.7),
  ],
  [
    VKKeyCell('SHIFT_LEFT', 'Shift', 2.2),
    VKKeyCell('Z', 'Z'),
    VKKeyCell('X', 'X'),
    VKKeyCell('C', 'C'),
    VKKeyCell('V', 'V'),
    VKKeyCell('B', 'B'),
    VKKeyCell('N', 'N'),
    VKKeyCell('M', 'M'),
    VKKeyCell('COMMA', ','),
    VKKeyCell('PERIOD', '.'),
    VKKeyCell('SLASH', '/'),
    VKKeyCell('SHIFT_RIGHT', 'Shift', 2.2),
  ],
  [
    VKKeyCell('CTRL_LEFT', 'Ctrl', 1.3),
    VKKeyCell('META_LEFT', 'Win'),
    VKKeyCell('ALT_LEFT', 'Alt'),
    VKKeyCell('SPACE', 'Space', 5.0),
    VKKeyCell('ALT_RIGHT', 'Alt'),
    VKKeyCell('META_RIGHT', 'Win'),
    VKKeyCell('MENU', 'Menu'),
    VKKeyCell('CTRL_RIGHT', 'Ctrl', 1.3),
  ],
];

/// Right-hand cluster shown when 控制键 is selected.
const List<List<VKKeyCell>> vkControlClusterRows = [
  [
    VKKeyCell('PRINT_SCREEN', 'PrtSc'),
    VKKeyCell('SCROLL_LOCK', 'Scroll'),
    VKKeyCell('PAUSE', 'Pause'),
  ],
  [
    VKKeyCell('INSERT', 'Ins'),
    VKKeyCell('HOME', 'Home'),
    VKKeyCell('PAGE_UP', 'PgUp'),
  ],
  [
    VKKeyCell('DELETE', 'Del'),
    VKKeyCell('END', 'End'),
    VKKeyCell('PAGE_DOWN', 'PgDn'),
  ],
  [
    VKKeyCell('DPAD_UP', '↑'),
  ],
  [
    VKKeyCell('DPAD_LEFT', '←'),
    VKKeyCell('DPAD_DOWN', '↓'),
    VKKeyCell('DPAD_RIGHT', '→'),
  ],
];

/// Right-hand cluster shown when 数字键 is selected.
const List<List<VKKeyCell>> vkNumericClusterRows = [
  [
    VKKeyCell('NUMPAD_7', '7'),
    VKKeyCell('NUMPAD_8', '8'),
    VKKeyCell('NUMPAD_9', '9'),
    VKKeyCell('NUMPAD_DIVIDE', '/'),
  ],
  [
    VKKeyCell('NUMPAD_4', '4'),
    VKKeyCell('NUMPAD_5', '5'),
    VKKeyCell('NUMPAD_6', '6'),
    VKKeyCell('NUMPAD_MULTIPLY', '*'),
  ],
  [
    VKKeyCell('NUMPAD_1', '1'),
    VKKeyCell('NUMPAD_2', '2'),
    VKKeyCell('NUMPAD_3', '3'),
    VKKeyCell('NUMPAD_SUBTRACT', '-'),
  ],
  [
    VKKeyCell('NUMPAD_0', '0'),
    VKKeyCell('NUMPAD_DOT', '.'),
    VKKeyCell('NUMPAD_ENTER', 'Ent'),
    VKKeyCell('NUMPAD_ADD', '+'),
  ],
];

/// A named group of mouse / wheel buttons (second tab).
class VKMouseGroup {
  final String title;
  final List<VKCatalogItem> items;

  const VKMouseGroup(this.title, this.items);
}

const List<VKMouseGroup> vkMouseGroups = [
  VKMouseGroup('鼠标按键', [
    VKCatalogItem('MOUSE_PRIMARY', '左键', icon: Icons.mouse),
    VKCatalogItem('MOUSE_SECONDARY', '右键', icon: Icons.mouse),
    VKCatalogItem('MOUSE_TERTIARY', '中键', icon: Icons.mouse),
    VKCatalogItem('MOUSE_FORWARD', '上侧键', icon: Icons.mouse),
    VKCatalogItem('MOUSE_BACK', '下侧键', icon: Icons.mouse),
  ]),
  VKMouseGroup('滚轮', [
    VKCatalogItem('WHEEL_UP', '上滚轮', icon: Icons.arrow_upward),
    VKCatalogItem('WHEEL_DOWN', '下滚轮', icon: Icons.arrow_downward),
    VKCatalogItem('WHEEL_BOTH', '双向滚轮', icon: Icons.swap_vert),
  ]),
];

/// Joystick entries shown on the left of the mouse tab.
const VKCatalogItem kWASDJoystick = VKCatalogItem(
  uuJoystickLabel,
  'WASD 摇杆',
  type: VKType.directionSwipeHold,
);

const VKCatalogItem kArrowJoystick = VKCatalogItem(
  'W+A+S+D+ARROWS',
  '方向摇杆',
  type: VKType.directionSwipeHold,
);

/// Function cards (third tab), mirroring UU's 功能键 page.
const List<VKCatalogItem> vkFunctionCards = [
  VKCatalogItem('FUNC:HIDE_ALL', '一键隐藏所有按键',
      icon: Icons.visibility_off,
      description: '点击可隐藏所有虚拟按键，再次点击可恢复按键显示'),
  VKCatalogItem('FUNC:ZOOM', '界面快捷放大',
      icon: Icons.zoom_in,
      description: '按下后可双指缩放界面，释放手指后恢复原始画面大小'),
  VKCatalogItem('RMB_MODIFIER', '鼠标右键模式',
      icon: Icons.mouse,
      description: '按住此键，另一手指点击屏幕即发出鼠标右键'),
  VKCatalogItem('FUNC:WHEEL_FOLDER', '轮盘功能夹',
      icon: Icons.radio_button_unchecked,
      description: '整合多个按键，通过滑动操作按键，适合收纳技能按键'),
  VKCatalogItem('FUNC:LIST_FOLDER', '列表功能夹',
      icon: Icons.list_alt,
      description: '把多个按键收纳进一个列表，便于分组管理'),
  VKCatalogItem('FUNC:MACRO', '宏按键',
      icon: Icons.functions,
      description: '点击下方按键，添加 2~4 个按键组成组合键'),
  VKCatalogItem('FUNC:KEYBOARD_INPUT', '键盘输入',
      icon: Icons.keyboard,
      description: '按住此键调出软键盘，直接输入文字'),
];

double get catalogKeyWidth => _kKeyW;
double get catalogKeyHeight => _kKeyH;
