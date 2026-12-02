// Default virtual key plan, ported from NetEase UU 4.49.0
// `assets/vkplan/default_vk_plan.json`. Coordinates are percentages so they
// scale to any screen / remote canvas size.

import 'vk_model.dart';

VKPlan buildDefaultVKPlan() {
  return VKPlan(
    configInfo: const VKConfigInfo(name: '默认方案', source: 'rustdesk'),
    virtualKeys: [
      // Note: UU's W+A+S+D joystick (direction_swipehold) is intentionally
      // not replicated — only single keys and wheel/scroll are mapped.
      // Mouse buttons.
      VirtualKey(
        label: 'MOUSE_PRIMARY',
        displayName: '左键',
        type: VKType.singleKey,
        extra: VKExtra(pressCanBeDragged: true),
        icon: VKIcon(position: VKPosition(relX: 77.6, relY: 75.4), radius: 18),
      ),
      VirtualKey(
        label: 'MOUSE_SECONDARY',
        displayName: '右键',
        type: VKType.singleKey,
        extra: VKExtra(pressCanBeDragged: true),
        icon: VKIcon(position: VKPosition(relX: 82.9, relY: 75.2), radius: 18),
      ),
      _single('ALT_LEFT', 'Alt', 32, 90),
      _single('CTRL_LEFT', 'Ctrl', 38, 90),
      // Skill / hotkeys.
      _digit('1', 88.3, 28.25),
      _digit('2', 88.3, 38.25),
      _digit('3', 88.3, 48.25),
      _digit('4', 88.3, 58.25),
      // Escape.
      VirtualKey(
        label: 'ESCAPE',
        displayName: 'Esc',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 11.5, relY: 5.8), radius: 22),
      ),
      // Wheel / scroll area.
      VirtualKey(
        label: '',
        displayName: '',
        type: VKType.directionalMouseScroll,
        extra: VKExtra(sensitivity: 50),
        icon: VKIcon(position: VKPosition(relX: 11, relY: 45), radius: 18),
      ),
      // Space / Enter.
      VirtualKey(
        label: 'SPACE',
        displayName: 'Space',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 78.7, relY: 88.6), radius: 22),
      ),
      VirtualKey(
        label: 'ENTER',
        displayName: 'Enter',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 85.8, relY: 88.8), radius: 22),
      ),
    ],
  );
}

VirtualKey _single(String label, String displayName, double relX, double relY) {
  return VirtualKey(
    label: label,
    displayName: displayName,
    type: VKType.singleKey,
    icon: VKIcon(position: VKPosition(relX: relX, relY: relY), radius: 18),
  );
}

VirtualKey _digit(String label, double relX, double relY) {
  return VirtualKey(
    label: label,
    displayName: label,
    type: VKType.singleKey,
    icon: VKIcon(position: VKPosition(relX: relX, relY: relY), radius: 18),
  );
}
