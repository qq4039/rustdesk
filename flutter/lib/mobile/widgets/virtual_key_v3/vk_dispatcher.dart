// Translates UU virtual-key labels into RustDesk input actions.
//
// RustDesk's InputModel already exposes everything we need:
//   - inputKey(name, down:, press:)  -> session_input_key (keyboard)
//   - tap / tapDown / tapUp          -> session_send_mouse (buttons)
//   - sendMobileRelativeMouseMove    -> mouse move_relative (joystick)
//   - scroll(y)                      -> mouse wheel
// No Rust-side changes are required; only the Flutter overlay is new.

import 'dart:async';

import '../../../common/widgets/vk_uu_presets.dart';
import '../../../models/input_model.dart';

/// A resolved action for a UU label.
abstract class VKAction {
  const VKAction();
}

/// A mouse-wheel action. [direction] is +1 for up / -1 for down / 0 for a
/// two-way wheel that is driven by dragging (handled by the overlay).
class VKScrollAction extends VKAction {
  final int direction;
  const VKScrollAction(this.direction);
}

class VKKeyAction extends VKAction {
  /// RustDesk key name, e.g. "VK_W", "VK_ESCAPE".
  final String keyName;
  const VKKeyAction(this.keyName);
}

enum _MouseButton { left, right, wheel, back, forward }

class VKMouseButtonAction extends VKAction {
  // Private: the public API exposes the [mouseButtons] getter instead, so the
  // internal enum does not leak into the public API.
  final _MouseButton _button;
  const VKMouseButtonAction._(this._button);

  static const left = VKMouseButtonAction._(_MouseButton.left);
  static const right = VKMouseButtonAction._(_MouseButton.right);
  static const wheel = VKMouseButtonAction._(_MouseButton.wheel);
  static const back = VKMouseButtonAction._(_MouseButton.back);
  static const forward = VKMouseButtonAction._(_MouseButton.forward);

  MouseButtons get mouseButtons => switch (_button) {
        _MouseButton.left => MouseButtons.left,
        _MouseButton.right => MouseButtons.right,
        _MouseButton.wheel => MouseButtons.wheel,
        _MouseButton.back => MouseButtons.back,
        _MouseButton.forward => MouseButtons.forward,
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
    case 'WHEEL_UP':
    case 'SCROLL_UP':
      return const VKScrollAction(1);
    case 'WHEEL_DOWN':
    case 'SCROLL_DOWN':
      return const VKScrollAction(-1);
    case 'WHEEL_BOTH':
      // Two-way wheel: a tap does nothing, dragging is handled by the
      // overlay's pan recogniser.
      return const VKScrollAction(0);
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
    case 'MOUSE_TERTIARY':
    case 'BUTTON_MIDDLE':
      // RustDesk has no dedicated middle button; the wheel button is the
      // middle click (same convention as the desktop client).
      return VKMouseButtonAction.wheel;
    case 'MOUSE_FORWARD':
    case 'BUTTON_FORWARD':
      return VKMouseButtonAction.forward;
    case 'MOUSE_BACK':
    case 'BUTTON_BACK':
      return VKMouseButtonAction.back;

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
    case 'META_RIGHT':
      return const VKKeyAction('RWin');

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

  // Numeric keypad labels: "Num0"/"Num_0"/"Numpad0"/"NUMPAD_0".
  // UU's plan files use both spellings, so accept the optional underscore.
  final numpad = RegExp(r'^(?:NUM|NUMPAD)_?([0-9])$').firstMatch(l);
  if (numpad != null) return VKKeyAction('VK_NUMPAD${numpad.group(1)}');

  // Punctuation names.
  const punct = {
    // RustDesk's Rust side maps a single-character key name to a raw key,
    // so a literal backtick is the only way to send this key.
    'BACKQUOTE': '`',
    'GRAVE': '`',
    'MINUS': 'VK_MINUS',
    'PLUS': 'VK_PLUS',
    'EQUALS': 'VK_PLUS',
    'COMMA': 'VK_COMMA',
    'PERIOD': 'VK_DECIMAL',
    'SLASH': 'VK_SLASH',
    'SEMICOLON': 'VK_SEMICOLON',
    'QUOTE': 'VK_QUOTE',
    'APOSTROPHE': 'VK_QUOTE',
    'LBRACKET': 'VK_LBRACKET',
    'LEFT_BRACKET': 'VK_LBRACKET',
    'RBRACKET': 'VK_RBRACKET',
    'RIGHT_BRACKET': 'VK_RBRACKET',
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
    'RIGHT': 'VK_RIGHT',
  };
  if (arrows.containsKey(l)) return VKKeyAction(arrows[l]!);

  // Remaining labels of the NetEase UU vocabulary.
  if (uuExtraLabels.containsKey(l)) return VKKeyAction(uuExtraLabels[l]!);

  // A single visible character in a catalog cell (e.g. "`") is sent as a
  // raw character; the Rust side turns one-char names into Key::_Raw.
  if (label.length == 1) return VKKeyAction(label);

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
    } else if (action is VKScrollAction && action.direction != 0) {
      await scroll(action.direction > 0);
    }
  }

  /// Fire each key in a comma-separated list in order.
  ///
  /// The gap between two steps is short (60ms) so that the whole macro
  /// feels like one continuous keystroke burst, as the user asked for:
  /// "9" x5, then Enter, then Space, typed quickly.
  Future<void> _runMacro(String spec) async {
    const stepGap = Duration(milliseconds: 60);
    for (final part in spec.split(',')) {
      final label = part.trim();
      if (label.isEmpty) continue;
      await tap(label);
      await Future<void>.delayed(stepGap);
    }
  }

  /// Hold the modifier(s), press the final key, then release in reverse order.
  ///
  /// The modifier is sent as a *real* key-down event, then the main key is
  /// pressed, then the modifier is released. This is what the user asked
  /// for: "按下lalt,90ms,按键d,90ms,抬起lalt".
  ///
  /// Why not just set `inputModel.alt = true` around the main key?
  /// Because RustDesk's legacy keyboard mode drops that combination:
  ///   * `inputKey()` reads the `alt` flag and forwards it to the Rust
  ///     side, which turns it into `key_event.modifiers`.
  ///   * But the peer only merges `key_event.modifiers` into the pressed
  ///     state when the event *itself* is a modifier
  ///     (`sync_modifiers` -> `press_modifiers`), and it releases any
  ///     modifier that is not listed in the event
  ///     (`release_unpressed_modifiers` -> `fix_modifiers`).
  ///   * A plain `D` event carrying `modifiers=[Alt]` therefore ends up
  ///     releasing Alt again right before the key is processed, so the
  ///     peer never sees "Alt held while D is pressed".
  ///
  /// Sending an explicit Alt key-down, then D, then Alt key-up keeps the
  /// modifier genuinely held down on the peer for the whole duration of
  /// the main key, which is the behaviour we need.
  Future<void> _runCombo(String spec) async {
    final parts = spec
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return;
    final modifiers = parts.sublist(0, parts.length - 1);
    final mainKey = parts.last;

    // Delay between modifier-down, main key and modifier-up.
    const hold = Duration(milliseconds: 90);

    // 1) press the modifier(s) down for real.
    for (final label in modifiers) {
      final action = resolveLabel(label);
      if (action is VKKeyAction) {
        inputModel.inputKey(action.keyName, down: true, press: false);
      }
    }

    // 2) give the peer time to register the modifier as pressed.
    await Future<void>.delayed(hold);

    // 3) press the main key. The modifier flags are raised as well so
    //    that peers which *do* honour `key_event.modifiers` see the
    //    combination too.
    final restore = _raiseModifiers(modifiers);
    try {
      await tap(mainKey);
    } finally {
      restore();
    }

    // 4) let the main key be processed before releasing the modifier.
    await Future<void>.delayed(hold);

    // 5) release the modifier(s).
    for (final label in modifiers) {
      final action = resolveLabel(label);
      if (action is VKKeyAction) {
        inputModel.inputKey(action.keyName, down: false, press: false);
      }
    }
  }

  /// Set the modifier flags on [InputModel] for the given labels and return a
  /// callback that restores the previous values.
  void Function() _raiseModifiers(List<String> labels) {
    final oldAlt = inputModel.alt;
    final oldCtrl = inputModel.ctrl;
    final oldShift = inputModel.shift;
    final oldCommand = inputModel.command;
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
        case 'META_LEFT':
        case 'META_RIGHT':
        case 'META':
        case 'WIN':
          inputModel.command = true;
          break;
      }
    }
    return () {
      inputModel.alt = oldAlt;
      inputModel.ctrl = oldCtrl;
      inputModel.shift = oldShift;
      inputModel.command = oldCommand;
    };
  }

  /// True when [label] denotes a modifier key (ctrl / shift / alt / meta).
  ///
  /// Modifier keys behave differently from ordinary keys: holding them must
  /// keep the key *logically* pressed on the peer, so that the next tap on the
  /// remote screen becomes a modified click (ctrl+click, shift+click, ...).
  bool isModifierLabel(String label) {
    switch (label.toUpperCase()) {
      case 'CTRL_LEFT':
      case 'CTRL_RIGHT':
      case 'CTRL':
      case 'SHIFT_LEFT':
      case 'SHIFT_RIGHT':
      case 'SHIFT':
      case 'ALT_LEFT':
      case 'ALT_RIGHT':
      case 'ALT':
      case 'META_LEFT':
      case 'META_RIGHT':
      case 'META':
      case 'WIN':
        return true;
    }
    return false;
  }

  /// Press a modifier key for real and keep it pressed.
  ///
  /// Besides sending the key-down event, the matching modifier flag on
  /// [InputModel] is raised, so that the mouse click that follows is
  /// delivered to the peer as a *modified* click.
  ///
  /// The order matters: the key-down has to be sent *before* the modifier
  /// flag is raised. On the peer, `legacy_keyboard_mode` calls
  /// `sync_modifiers` for a key-down, and `press_modifiers` presses every
  /// modifier listed in the event that is not pressed yet — and the list is
  /// released again at the end of the very same event. A key-down that
  /// already carries its own modifier flag would therefore be undone
  /// immediately and the key would never stay pressed.
  ///
  /// The mouse click that follows *does* need the flag, because
  /// `handle_mouse_simulation_` releases every modifier that is missing
  /// from the mouse event's modifier list.
  ///
  /// Returns a callback that restores the previous modifier state; callers
  /// must invoke it after sending the matching key-up.
  Future<void Function()> modifierDown(String label) async {
    await down(label);
    final restore = _raiseModifiers([label]);
    return restore;
  }

  /// Release a modifier key and restore the state captured by
  /// [modifierDown].
  ///
  /// [restore] may be null when the key-down never completed; in that case
  /// only the key-up is sent.
  Future<void> modifierUp(String label, void Function()? restore) async {
    await up(label);
    restore?.call();
  }

  /// Key-down phase (for press-and-hold / d-pad / drag).
  Future<void> down(String label) async {
    final action = resolveLabel(label);
    if (action == null) return;
    if (action is VKKeyAction) {
      inputModel.inputKey(action.keyName, down: true, press: false);
    } else if (action is VKMouseButtonAction) {
      await inputModel.tapDown(action.mouseButtons);
    } else if (action is VKScrollAction && action.direction != 0) {
      await scroll(action.direction > 0);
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

  /// Hold the Ctrl modifier down. Besides sending the VK_CONTROL key-down,
  /// the `ctrl` modifier flag is raised so that keys tapped while it is held
  /// are delivered to the peer as Ctrl+key combinations.
  ///
  /// Returns a callback that restores the previous modifier state; callers
  /// must invoke it after sending the matching key-up. Down/up are serialised
  /// by the caller so the peer never sees an "up" before the "down".
  Future<void Function()> ctrlDown() async {
    final oldCtrl = inputModel.ctrl;
    inputModel.ctrl = true;
    await down('CTRL_LEFT');
    return () {
      inputModel.ctrl = oldCtrl;
    };
  }

  /// Release the Ctrl modifier and restore the state captured by [ctrlDown].
  Future<void> ctrlUp(void Function() restore) async {
    await up('CTRL_LEFT');
    restore();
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
