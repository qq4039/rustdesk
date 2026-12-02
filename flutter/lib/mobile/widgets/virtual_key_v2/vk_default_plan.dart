// Fixed virtual key plan (v2, user specified layout).
// Coordinates are percentages of the remote canvas so they scale to any
// screen size. Layout mirrors the user's screenshot:
//   left column: Esc / mouse-icon / F4 / F2 / F5
//   left bottom: G / H
//   right column: 数字 / F1 / 挂机
//   right bottom: Als / 马
// v2 additionally keeps the WASD joystick (rendered by the v2 overlay) and
// the new touch gestures; it only changes the key layout to the fixed plan.

import 'vk_model.dart';

VKPlan buildDefaultVKPlan() {
  return VKPlan(
    configInfo: const VKConfigInfo(name: '固定按键方案', source: 'rustdesk'),
    virtualKeys: [
      // ---- joystick (v2) ----
      // Kept from the v2 plan; the overlay renders it as a d-pad. Positioned
      // just right of the left key column so the two do not overlap.
      VirtualKey(
        label: 'W+A+S+D',
        displayName: 'wasd',
        type: VKType.directionSwipeHold,
        icon: VKIcon(position: VKPosition(relX: 20.4, relY: 72.3), radius: 70),
      ),

      // ---- left column ----
      _single('ESCAPE', 'Esc', 3.7, 6.2),
      // Mouse icon: HOLD it, then tap anywhere else on the canvas to send a
      // right mouse button click (see vk_modifier.dart / remote_input.dart).
      VirtualKey(
        label: 'RMB_MODIFIER',
        displayName: '',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 3.5, relY: 23.2), radius: 24),
      ),
      _single('F4', 'F4', 3.4, 42.6),
      _single('F2', 'F2', 3.4, 58.2),
      _single('F5', 'F5', 3.4, 75.3),

      // ---- left bottom ----
      _single('G', 'G', 10.8, 92.8),
      _single('H', 'H', 16.9, 92.8),

      // ---- right column ----
      // 数字: press 9 five times, then Enter.
      VirtualKey(
        label: 'MACRO:9,9,9,9,9,ENTER',
        displayName: '数字',
        type: VKType.macroSequence,
        macroSteps: const [
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: 'ENTER'),
        ],
        icon: VKIcon(position: VKPosition(relX: 96.5, relY: 28.0), radius: 22),
      ),
      _single('F1', 'F1', 96.9, 42.0),
      // 挂机: Alt + D.
      VirtualKey(
        label: 'COMBO:ALT_LEFT,D',
        displayName: '挂机',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 96.6, relY: 57.8), radius: 22),
      ),

      // ---- right bottom ----
      // Als: Alt + S.
      VirtualKey(
        label: 'COMBO:ALT_LEFT,S',
        displayName: 'Als',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 89.8, relY: 92.8), radius: 22),
      ),
      // 马: single "M" key (label is the key, displayName is the caption).
      VirtualKey(
        label: 'M',
        displayName: '马',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 96.9, relY: 89.9), radius: 22),
      ),
    ],
  );
}

VirtualKey _single(String label, String displayName, double relX, double relY,
    [double radius = 22]) {
  return VirtualKey(
    label: label,
    displayName: displayName,
    type: VKType.singleKey,
    icon: VKIcon(position: VKPosition(relX: relX, relY: relY), radius: radius),
  );
}
