// Fixed virtual key plan (v3, user specified layout) + settings UI presets.
// Coordinates are percentages of the remote canvas so they scale to any
// screen size. Layout mirrors the user's screenshot:
//   left column: Esc / mouse-icon / F4 / F2 / F5
//   left bottom: G / H
//   right column: 数字 / F1 / 挂机
//   right bottom: Als / 马
// v3 keeps the new touch gestures of remote_input_v2.dart and adds a full
// UU-style settings page; joystick keys can now be added from that page.

import '../../../common/widgets/vk_uu_presets.dart';
import 'vk_model.dart';

VKPlan buildDefaultVKPlan() {
  return VKPlan(
    configInfo: const VKConfigInfo(name: '固定按键方案', source: 'rustdesk-v3'),
    virtualKeys: [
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
      // Ctrl: hold it down, then tap/press other keys to form chords. The
      // key stays logically pressed while the finger is on it (see the
      // isCtrlHold branch in vk_overlay.dart) and is released on lift.
      VirtualKey(
        label: 'CTRL_LEFT',
        displayName: 'Ctrl',
        type: VKType.singleKey,
        icon: VKIcon(position: VKPosition(relX: 3.5, relY: 90.5), radius: 20),
      ),

      // ---- left bottom ----
      _single('G', 'G', 10.8, 92.8),
      _single('H', 'H', 16.9, 92.8),

      // ---- right column ----
      // 数字: press 9 five times, then Enter, then a space.
      VirtualKey(
        label: 'MACRO:9,9,9,9,9,ENTER,SPACE',
        displayName: '数字',
        type: VKType.macroSequence,
        macroSteps: const [
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: '9'),
          VKMacroStep(label: 'ENTER'),
          VKMacroStep(label: 'SPACE'),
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

/// The plan NetEase UU ships as its own default
/// (`assets/vkplan/default_vk_plan.json` inside the UU APK).
///
/// The joystick entry ("W+A+S+D") is kept: v3 can add joysticks from the
/// full-screen picker page (see vk_picker_page.dart).
VKPlan buildUUPresetPlan() {
  final plan = VKPlan.fromPlanFile(uuDefaultPlanJson);
  return VKPlan(
    configInfo: plan.configInfo,
    virtualKeys: plan.virtualKeys
        .where((k) => k.label != uuJoystickLabel)
        .toList(),
  );
}

/// All built-in plans the user can pick from in the editor.
enum VKPreset {
  /// The layout the user described for this project.
  custom,

  /// The default plan of NetEase UU.
  uu,
}

const List<({VKPreset preset, String name})> vkPresets = [
  (preset: VKPreset.custom, name: '固定按键方案'),
  (preset: VKPreset.uu, name: 'UU 默认方案'),
];

/// Build the plan for the given [preset].
VKPlan buildPresetPlan(VKPreset preset) {
  switch (preset) {
    case VKPreset.uu:
      return buildUUPresetPlan();
    case VKPreset.custom:
      return buildDefaultVKPlan();
  }
}
