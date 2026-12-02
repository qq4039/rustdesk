// Translates UU virtual-key labels into RustDesk input actions.
//
// RustDesk's InputModel already exposes everything we need:
//   - inputKey(name, down:, press:)  -> session_input_key (keyboard)
//   - tap / tapDown / tapUp          -> session_send_mouse (buttons)
//   - sendMobileRelativeMouseMove    -> mouse move_relative (joystick)
//   - scroll(y)                      -> mouse wheel
// No Rust-side changes are required; only the Flutter overlay is new.

import 'dart:async';

import '../../../models/input_model.dart';

/// A resolved action for a UU label.
abstract class VKAction {
  const VKAction();
}

class VKKeyAction extends VKAction {
  /// RustDesk key name, e.g. "VK_W", "VK_ESCAPE".
  final String keyName;
  const VKKeyAction(this.keyName);
}

enum _MouseButton { left, right, wheel }

class VKMouseButtonAction extends VKAction {
  final _MouseButton button;
  const VKMouseButtonAction._(this.button);

  static const left = VKMouseButtonAction._(_MouseButton.left);
  static const right = VKMouseButtonAction._(_MouseButton.right);
  static const wheel = VKMouseButtonAction._(_MouseButton.wheel);

  MouseButtons get mouseButtons => switch (button) {
        _MouseButton.left => MouseButtons.left,
        _MouseButton.right => MouseButtons.right,
        _MouseButton.wheel => MouseButtons.wheel,
      };
}

/// Maps UU (Android keycode-style) labels to RustDesk key names.
///
/// UU derives these from `libinputmanager.so::getKeycodeByLabelNative`. We
/// reproduce the mapping table here for the labels used by the default plan
/// plus the common UU labels. Unknown labels fall through to a best-effort
/// conversion so user-imported plans still work.
VKAction? resolveLabel(String label) {
  if (label.isEmpty) return null;
  final l = label.toUpperCase();
  switch (l) {
    case 'MOUSE_PRIMARY':
    case 'BUTTON_PRIMARY':
    case 'LEFT':
      return VKMouseButtonAction.left;
    case 'MOUSE_SECONDARY':
    case 'BUTTON_SECONDARY':
    case 'RIGHT':
      return VKMouseButtonAction.right;
    case 'MOUSE_WHEEL':
    case 'BUTTON_WHEEL':
      return VKMouseButtonAction.wheel;

    case 'ALT_LEFT':
      return const VKKeyAction('VK_MENU');
    case 'ALT_RIGHT':
      return const VKKeyAction('RAlt');
    case 'CTRL_LEFT':
      return const VKKeyAction('VK_CONTROL');
    case 'CTRL_RIGHT':
      return const VKKeyAction('RControl');
    case 'SHIFT_LEFT':
      return const VKKeyAction('VK_SHIFT');
    case 'SHIFT_RIGHT':
      return const VKKeyAction('RShift');
    case 'WIN':
    case 'META_LEFT':
      return const VKKeyAction('Meta');

    case 'ESCAPE':
    case 'ESC':
      return const VKKeyAction('VK_ESCAPE');
    case 'ENTER':
      return const VKKeyAction('VK_RETURN');
    case 'SPACE':
      return const VKKeyAction('VK_SPACE');
    case 'TAB':
      return const VKKeyAction('VK_TAB');
    case 'BACK':
    case 'BACKSPACE':
      return const VKKeyAction('VK_BACK');
    case 'HOME':
      return const VKKeyAction('VK_HOME');
    case 'END':
      return const VKKeyAction('VK_END');
    case 'INSERT':
      return const VKKeyAction('VK_INSERT');
    case 'DELETE':
      return const VKKeyAction('VK_DELETE');
    case 'PAGE_UP':
      return const VKKeyAction('VK_PRIOR');
    case 'PAGE_DOWN':
      return const VKKeyAction('VK_NEXT');
    case 'CAPS_LOCK':
      return const VKKeyAction('VK_CAPITAL');
    case 'SHIFT_LOCK':
    case 'SCROLL_LOCK':
      return const VKKeyAction('VK_SCROLL');
    case 'PRINT_SCREEN':
      return const VKKeyAction('VK_SNAPSHOT');
    case 'PAUSE':
      return const VKKeyAction('VK_PAUSE');
    case 'MENU':
      return const VKKeyAction('Apps');
  }

  // F1..F24, e.g. UU "F1" -> RustDesk "VK_F1".
  final fMatch = RegExp(r'^F([1-9]|1[0-9]|2[0-4])$').firstMatch(l);
  if (fMatch != null) return VKKeyAction('VK_$l');

  // Individual letters "A".."Z" resolve to single keys (used when a user
  // binds a plain WASD-style key, not a joystick).
  final singleAlpha = RegExp(r'^[A-Z]$').firstMatch(l);
  if (singleAlpha != null) return VKKeyAction('VK_$l');

  // Digits "0".."9".
  final digit = RegExp(r'^[0-9]$').firstMatch(l);
  if (digit != null) return VKKeyAction('VK_$l');

  // Numeric keypad labels as used by UU ("Num0".."Num9", "Numpad0"..).
  final numpad = RegExp(r'^(?:NUM|NUMPAD)([0-9])$').firstMatch(l);
  if (numpad != null) return VKKeyAction('VK_NUMPAD${numpad.group(1)}');

  // Punctuation names.
  const punct = {
    'MINUS': 'VK_MINUS',
    'PLUS': 'VK_PLUS',
    'EQUALS': 'VK_PLUS',
    'COMMA': 'VK_COMMA',
    'PERIOD': 'VK_DECIMAL',
    'SLASH': 'VK_SLASH',
    'SEMICOLON': 'VK_SEMICOLON',
    'QUOTE': 'VK_QUOTE',
    'LBRACKET': 'VK_LBRACKET',
    'RBRACKET': 'VK_RBRACKET',
    'BACKSLASH': 'VK_BACKSLASH',
  };
  if (punct.containsKey(l)) return VKKeyAction(punct[l]!);

  // Arrow keys.
  const arrows = {
    'DPAD_UP': 'VK_UP',
    'DPAD_DOWN': 'VK_DOWN',
    'DPAD_LEFT': 'VK_LEFT',
    'DPAD_RIGHT': 'VK_RIGHT',
    'UP': 'VK_UP',
    'DOWN': 'VK_DOWN',
    'LEFT': 'VK_LEFT',
  };
  if (arrows.containsKey(l)) return VKKeyAction(arrows[l]!);

  return null;
}

/// Fires key/mouse events for a virtual key gesture.
class VKDispatcher {
  final InputModel inputModel;

  VKDispatcher(this.inputModel);

  /// A plain tap: press and release a key / click a mouse button.
  ///
  /// Labels may encode a sequence (`MACRO:A,B,C`) or a chord
  /// (`COMBO:MOD,KEY`), which are expanded here before normal resolution.
  Future<void> tap(String label) async {
    if (label.startsWith('MACRO:')) {
      await _runMacro(label.substring('MACRO:'.length));
      return;
    }
    if (label.startsWith('COMBO:')) {
      await _runCombo(label.substring('COMBO:'.length));
      return;
    }
    final action = resolveLabel(label);
    if (action == null) return;
    if (action is VKKeyAction) {
      inputModel.inputKey(action.keyName, press: true);
    } else if (action is VKMouseButtonAction) {
      await inputModel.tap(action.mouseButtons);
    }
  }

  /// Fire each key in a comma-separated list in order.
  ///
  /// The gap between two steps matches NetEase UU: its macro runner advances
  /// the progress bar in 500ms slices (`rsub-int v11, v12, 500` in
  /// `Lwd/j.invokeSuspend`) and accounts 85ms per `click` step, so keys are
  /// spaced widely enough for the controlled side to register them as
  /// separate presses. A too small gap makes the peer swallow the events.
  Future<void> _runMacro(String spec) async {
    const stepGap = Duration(milliseconds: 500);
    for (final part in spec.split(',')) {
      final label = part.trim();
      if (label.isEmpty) continue;
      await tap(label);
      await Future<void>.delayed(stepGap);
    }
  }

  /// Hold the modifier(s), tap the final key, then release in reverse order.
  ///
  /// RustDesk's legacy keyboard mode cannot keep a modifier "held" by sending
  /// a key-down for it: the peer only treats an event as a press when
  /// `key_event.press` is set (`is_press = me.press` in
  /// `src/server/connection.rs`), and a modifier is excluded from that path
  /// entirely. Modifiers therefore have to travel in the `modifiers` field,
  /// which RustDesk fills from the modifier flags on [InputModel].
  ///
  /// So we raise the modifier flags around the main key instead of sending
  /// separate down/up events for the modifier.
  Future<void> _runCombo(String spec) async {
    final parts = spec
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return;
    final modifiers = parts.sublist(0, parts.length - 1);
    final mainKey = parts.last;
    final restore = _raiseModifiers(modifiers);
    try {
      await tap(mainKey);
    } finally {
      restore();
    }
  }

  /// Set the modifier flags on [InputModel] for the given labels and return a
  /// callback that restores the previous values.
  void Function() _raiseModifiers(List<String> labels) {
    final oldAlt = inputModel.alt;
    final oldCtrl = inputModel.ctrl;
    final oldShift = inputModel.shift;
    for (final label in labels) {
      switch (label.toUpperCase()) {
        case 'ALT_LEFT':
        case 'ALT_RIGHT':
        case 'ALT':
          inputModel.alt = true;
          break;
        case 'CTRL_LEFT':
        case 'CTRL_RIGHT':
        case 'CTRL':
          inputModel.ctrl = true;
          break;
        case 'SHIFT_LEFT':
        case 'SHIFT_RIGHT':
        case 'SHIFT':
          inputModel.shift = true;
          break;
      }
    }
    return () {
      inputModel.alt = oldAlt;
      inputModel.ctrl = oldCtrl;
      inputModel.shift = oldShift;
    };
  }

  /// Key-down phase (for press-and-hold / d-pad / drag).
  Future<void> down(String label) async {
    final action = resolveLabel(label);
    if (action == null) return;
    if (action is VKKeyAction) {
      inputModel.inputKey(action.keyName, down: true, press: false);
    } else if (action is VKMouseButtonAction) {
      await inputModel.tapDown(action.mouseButtons);
    }
  }

  /// Key-up phase (for press-and-hold / drag).
  Future<void> up(String label) async {
    final action = resolveLabel(label);
    if (action == null) return;
    if (action is VKKeyAction) {
      inputModel.inputKey(action.keyName, down: false, press: false);
    } else if (action is VKMouseButtonAction) {
      await inputModel.tapUp(action.mouseButtons);
    }
  }

  /// Move the remote mouse relatively (mouse-button drag). [dx]/[dy] are in
  /// logical pixels; a sens multiplier lets the plan tune speed.
  Future<void> move(double dx, double dy, {double sens = 1.0}) {
    return inputModel.sendMobileRelativeMouseMove(dx * sens, dy * sens);
  }

  /// Emit a wheel event. [positive] = scroll up.
  Future<void> scroll(bool positive, {double sensitivity = 50}) {
    // Map UU sensitivity (0..100) to a small wheel step.
    final step = (sensitivity / 50).clamp(0.2, 3.0);
    final y = positive ? step.round() : -step.round();
    return inputModel.scroll(y == 0 ? (positive ? 1 : -1) : y);
  }
}
