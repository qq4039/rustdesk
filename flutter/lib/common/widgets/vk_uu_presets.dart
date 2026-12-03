// The virtual-key presets extracted from NetEase UU (uuyc 4.49.0).
//
// Two things were extracted from the APK:
//   1. `assets/vkplan/default_vk_plan.json` — the plan UU ships as its
//      "默认方案". It is reproduced verbatim in [uuDefaultPlanJson].
//   2. The label vocabulary of `lib/arm64-v8a/libinputmanager.so`, the
//      native module that maps a plan label to a key code
//      (`LabelKeycodeConverterManager::GetKeycodeByLabel`). The full list of
//      labels it understands is reproduced in [uuKnownLabels], so a plan
//      imported from UU can be validated against it.
//
// The per-platform presets (`win_selected_vk_plan`, `mac_selected_vk_plan`,
// `linux_selected_vk_plan`) are not shipped inside the APK: they are
// downloaded at runtime and stored in the app's shared preferences, so only
// the default plan is recoverable from the package itself.

/// The plan UU ships in `assets/vkplan/default_vk_plan.json`.
///
/// Kept as raw JSON so it can be fed to `VKPlan.fromPlanFile()` unchanged.
const String uuDefaultPlanJson = '''
[
  {
    "config_info": {
      "name": "默认方案",
      "source": ""
    },
    "virtual_keys": [
      {
        "description": "",
        "type": "direction_swipehold",
        "label": "W+A+S+D",
        "display_name": "wasd",
        "icon": {
          "position": {
            "rel_y": 72.32866710280376,
            "rel_x": 20.42404497776897,
            "layout": "global"
          },
          "visibility": true,
          "radius": 70
        }
      },
      {
        "extra": {
          "press_can_be_dragged": true,
          "press_and_lock": false
        },
        "label": "MOUSE_PRIMARY",
        "description": "",
        "type": "single_key",
        "icon": {
          "position": {
            "rel_x": 77.61166766012792,
            "layout": "global",
            "rel_y": 75.4209321803613
          },
          "visibility": true,
          "radius": 18
        },
        "display_name": "左键"
      },
      {
        "description": "",
        "extra": {
          "press_can_be_dragged": true,
          "press_and_lock": false
        },
        "label": "MOUSE_SECONDARY",
        "type": "single_key",
        "icon": {
          "position": {
            "layout": "global",
            "rel_x": 82.9473065097036,
            "rel_y": 75.24737647433844
          },
          "radius": 18,
          "visibility": true
        },
        "display_name": "右键"
      },
      {
        "display_name": "Alt",
        "extra": {
          "press_and_lock": false,
          "press_can_be_dragged": false
        },
        "icon": {
          "radius": 18,
          "position": {
            "layout": "global",
            "rel_y": 90,
            "rel_x": 32
          },
          "visibility": true
        },
        "label": "ALT_LEFT",
        "type": "single_key"
      },
      {
        "display_name": "Ctrl",
        "type": "single_key",
        "description": "",
        "label": "CTRL_LEFT",
        "extra": {
          "press_and_lock": false,
          "press_can_be_dragged": false
        },
        "icon": {
          "radius": 18,
          "position": {
            "rel_y": 90,
            "rel_x": 38,
            "layout": "global"
          },
          "visibility": true
        }
      },
      {
        "display_name": "1",
        "type": "single_key",
        "description": "",
        "extra": {
          "press_can_be_dragged": false,
          "press_and_lock": false
        },
        "icon": {
          "position": {
            "layout": "global",
            "rel_x": 88.3,
            "rel_y": 28.25
          },
          "visibility": true,
          "radius": 18
        }
      },
      {
        "label": "2",
        "description": "",
        "type": "single_key",
        "icon": {
          "position": {
            "layout": "global",
            "rel_x": 88.3,
            "rel_y": 38.25
          },
          "visibility": true,
          "radius": 18
        },
        "display_name": "2",
        "extra": {
          "press_and_lock": false,
          "press_can_be_dragged": false
        }
      },
      {
        "icon": {
          "position": {
            "layout": "global",
            "rel_x": 88.3,
            "rel_y": 48.25
          },
          "visibility": true,
          "radius": 18
        },
        "display_name": "3",
        "label": "3",
        "description": "",
        "type": "single_key",
        "extra": {
          "press_and_lock": false,
          "press_can_be_dragged": false
        }
      },
      {
        "extra": {
          "press_and_lock": false,
          "press_can_be_dragged": false
        },
        "label": "4",
        "type": "single_key",
        "display_name": "4",
        "description": "",
        "icon": {
          "position": {
            "layout": "global",
            "rel_x": 88.3,
            "rel_y": 58.25
          },
          "visibility": true,
          "radius": 18
        }
      },
      {
        "description": "",
        "type": "single_key",
        "icon": {
          "position": {
            "rel_y": 5.755449503303884,
            "layout": "global",
            "rel_x": 11.479819114470843
          },
          "visibility": true,
          "radius": 22
        },
        "label": "ESCAPE",
        "display_name": "Esc",
        "extra": {
          "press_can_be_dragged": false,
          "press_and_lock": false
        }
      },
      {
        "extra": {
          "sensitivity": 50
        },
        "type": "directional_mouse_scroll",
        "description": "",
        "label": "",
        "display_name": "",
        "icon": {
          "position": {
            "rel_x": 11,
            "layout": "global",
            "rel_y": 45
          },
          "visibility": true,
          "radius": 18
        }
      },
      {
        "icon": {
          "position": {
            "rel_x": 78.68303571428571,
            "rel_y": 88.64734299516908,
            "layout": "global"
          },
          "radius": 22,
          "visibility": true
        },
        "display_name": "Space",
        "label": "SPACE",
        "description": "",
        "type": "single_key",
        "extra": {
          "press_can_be_dragged": false,
          "press_and_lock": false
        }
      },
      {
        "display_name": "Enter",
        "type": "single_key",
        "description": "",
        "label": "ENTER",
        "extra": {
          "press_and_lock": false,
          "press_can_be_dragged": false
        },
        "icon": {
          "radius": 22,
          "position": {
            "layout": "global",
            "rel_x": 85.82589285714286,
            "rel_y": 88.76811594202898
          },
          "visibility": true
        }
      }
    ]
  }
]
''';

/// Every label `libinputmanager.so` knows about.
///
/// Sorted alphabetically so it is easy to diff against a newer UU build.
const List<String> uuKnownLabels = [
  'ALT_LEFT',
  'ALT_RIGHT',
  'APOSTROPHE',
  'APPLICATIONS',
  'APP_SWITCH',
  'AVR_INPUT',
  'AVR_POWER',
  'BACKSLASH',
  'BRIGHTNESS_DOWN',
  'BRIGHTNESS_UP',
  'BUTTON_10',
  'BUTTON_11',
  'BUTTON_12',
  'BUTTON_13',
  'BUTTON_14',
  'BUTTON_15',
  'BUTTON_16',
  'BUTTON_L1',
  'BUTTON_L2',
  'BUTTON_MODE',
  'BUTTON_R1',
  'BUTTON_R2',
  'BUTTON_SELECT',
  'BUTTON_START',
  'BUTTON_THUMBL',
  'BUTTON_THUMBR',
  'CALCULATOR',
  'CAPS_LOCK',
  'CHANNEL_DOWN',
  'CHANNEL_UP',
  'CTRL_LEFT',
  'CTRL_RIGHT',
  'DPAD_CENTER',
  'DPAD_DOWN',
  'DPAD_LEFT',
  'DPAD_RIGHT',
  'DPAD_UP',
  'FORWARD_DEL',
  'HEADSETHOOK',
  'LANGUAGE_SWITCH',
  'LAST_CHANNEL',
  'LEFT_BRACKET',
  'MANNER_MODE',
  'MEDIA_AUDIO_TRACK',
  'MEDIA_CLOSE',
  'MEDIA_EJECT',
  'MEDIA_FAST_FORWARD',
  'MEDIA_NEXT',
  'MEDIA_PAUSE',
  'MEDIA_PLAY',
  'MEDIA_PLAY_PAUSE',
  'MEDIA_PREVIOUS',
  'MEDIA_RECORD',
  'MEDIA_REWIND',
  'MEDIA_STOP',
  'MEDIA_TOP_MENU',
  'META_LEFT',
  'META_RIGHT',
  'MOUSE_BACK',
  'MOUSE_FORWARD',
  'MOUSE_PRIMARY',
  'MOUSE_SECONDARY',
  'MOUSE_TERTIARY',
  'MOVE_HOME',
  'NAVIGATE_IN',
  'NAVIGATE_NEXT',
  'NAVIGATE_OUT',
  'NAVIGATE_PREVIOUS',
  'NOTIFICATION',
  'NUMPAD_ADD',
  'NUMPAD_CLEAR',
  'NUMPAD_COMMA',
  'NUMPAD_DIVIDE',
  'NUMPAD_DOT',
  'NUMPAD_ENTER',
  'NUMPAD_EQUALS',
  'NUMPAD_LEFT_PAREN',
  'NUMPAD_MULTIPLY',
  'NUMPAD_RIGHT_PAREN',
  'NUMPAD_SUBTRACT',
  'PAGE_DOWN',
  'PAGE_UP',
  'PICTSYMBOLS',
  'PROG_BLUE',
  'PROG_GREEN',
  'PROG_YELLOW',
  'RIGHT_BRACKET',
  'SCROLL_LOCK',
  'SEMICOLON',
  'SHIFT_LEFT',
  'SHIFT_RIGHT',
  'SOFT_LEFT',
  'SOFT_RIGHT',
  'STB_INPUT',
  'STB_POWER',
  'SWITCH_CHARSET',
  'TV_ANTENNA_CABLE',
  'TV_AUDIO_DESCRIPTION',
  'TV_AUDIO_DESCRIPTION_MIX_DOWN',
  'TV_AUDIO_DESCRIPTION_MIX_UP',
  'TV_CONTENTS_MENU',
  'TV_DATA_SERVICE',
  'TV_INPUT_COMPONENT_1',
  'TV_INPUT_COMPONENT_2',
  'TV_INPUT_COMPOSITE_1',
  'TV_INPUT_COMPOSITE_2',
  'TV_INPUT_HDMI_1',
  'TV_INPUT_HDMI_2',
  'TV_INPUT_HDMI_3',
  'TV_INPUT_HDMI_4',
  'TV_INPUT_VGA_1',
  'TV_MEDIA_CONTEXT_MENU',
  'TV_NETWORK',
  'TV_NUMBER_ENTRY',
  'TV_RADIO_SERVICE',
  'TV_SATELLITE',
  'TV_SATELLITE_BS',
  'TV_SATELLITE_CS',
  'TV_SATELLITE_SERVICE',
  'TV_TELETEXT',
  'TV_TERRESTRIAL_ANALOG',
  'TV_TERRESTRIAL_DIGITAL',
  'TV_TIMER_PROGRAMMING',
  'TV_ZOOM_MODE',
  'VOICE_ASSIST',
  'VOLUME_DOWN',
  'VOLUME_MUTE',
  'VOLUME_UP',
  'WINDOW_RIGHT',
  'ZENKAKU_HANKAKU',
];

/// Labels of the "wasd" joystick that UU's default plan contains.
///
/// The joystick is a single virtual key whose four directions are folded
/// into one entry; it has no RustDesk equivalent, so it is skipped when the
/// plan is rendered.
const String uuJoystickLabel = 'W+A+S+D';

/// UU labels that have no direct entry in the dispatcher's own table but do
/// have a sensible RustDesk equivalent.
///
/// Labels that are not listed here (media keys, TV keys, gamepad buttons,
/// …) simply do not resolve, exactly like any unknown label.
const Map<String, String> uuExtraLabels = {
  // Application / navigation.
  'APPLICATIONS': 'Apps',
  'APP_SWITCH': 'Apps',
  'CALCULATOR': 'Apps',
  'VOICE_ASSIST': 'Apps',
  'NOTIFICATION': 'Apps',
  'HEADSETHOOK': 'Apps',
  'LANGUAGE_SWITCH': 'Apps',
  'SWITCH_CHARSET': 'Apps',
  'ZENKAKU_HANKAKU': 'Apps',
  'PICTSYMBOLS': 'Apps',
  'MANNER_MODE': 'Apps',
  // Editing.
  'FORWARD_DEL': 'VK_DELETE',
  // Directional pad.
  'DPAD_CENTER': 'VK_RETURN',
  // Numpad.
  'NUMPAD_ENTER': 'VK_ENTER',
  'NUMPAD_ADD': 'VK_ADD',
  'NUMPAD_SUBTRACT': 'VK_SUBTRACT',
  'NUMPAD_MULTIPLY': 'VK_MULTIPLY',
  'NUMPAD_DIVIDE': 'VK_DIVIDE',
  'NUMPAD_DOT': 'VK_DECIMAL',
  'NUMPAD_COMMA': 'VK_SEPARATOR',
  'NUMPAD_CLEAR': 'VK_CLEAR',
  'NUMPAD_EQUALS': 'VK_PLUS',
  'NUMPAD_LEFT_PAREN': 'VK_LBRACKET',
  'NUMPAD_RIGHT_PAREN': 'VK_RBRACKET',
};
