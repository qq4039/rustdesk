// Virtual Key (VK) mapping data model.
//
// The JSON schema is intentionally kept compatible with NetEase UU's
// `assets/vkplan/default_vk_plan.json` so that plans can be imported/exported
// across implementations. See `vk_default_plan.dart` for the bundled plan.
//
// Example (single key):
//   {
//     "label": "MOUSE_PRIMARY",
//     "display_name": "左键",
//     "type": "single_key",
//     "extra": {"press_can_be_dragged": true, "press_and_lock": false},
//     "icon": {
//       "position": {"rel_x": 77.6, "rel_y": 75.4, "layout": "global"},
//       "radius": 18, "visibility": true
//     }
//   }

import 'dart:convert';

/// Where the key is anchored. UU supports "global" (relative to the whole
/// remote canvas). We keep the field for forward compatibility with plans
/// that use region-relative layouts.
class VKPosition {
  final double relX; // 0..100 percent of parent width
  final double relY; // 0..100 percent of parent height
  final String layout;

  const VKPosition({
    required this.relX,
    required this.relY,
    this.layout = 'global',
  });

  factory VKPosition.fromJson(Map<String, dynamic> json) {
    final pos = (json['position'] is Map)
        ? json['position'] as Map<String, dynamic>
        : json;
    return VKPosition(
      relX: _toDouble(pos['rel_x']),
      relY: _toDouble(pos['rel_y']),
      layout: (pos['layout'] as String?) ?? 'global',
    );
  }

  Map<String, dynamic> toJson() => {
        'rel_x': relX,
        'rel_y': relY,
        'layout': layout,
      };
}

class VKIcon {
  final VKPosition position;
  final double radius;
  final bool visibility;

  /// Slider value from the UU "不透明度" adjustment (0..100). Older plans
  /// have no field, so they keep the previous fully-visible appearance.
  final double opacity;

  const VKIcon({
    required this.position,
    required this.radius,
    this.visibility = true,
    this.opacity = 100,
  });

  factory VKIcon.fromJson(Map<String, dynamic> json) {
    return VKIcon(
      position: VKPosition.fromJson(json),
      radius: _toDouble(json['radius']),
      visibility: json['visibility'] as bool? ?? true,
      opacity: _toDouble(json['opacity'], fallback: 100),
    );
  }

  Map<String, dynamic> toJson() => {
        'position': position.toJson(),
        'radius': radius,
        'visibility': visibility,
        'opacity': opacity,
      };

  VKIcon copyWith({
    VKPosition? position,
    double? radius,
    bool? visibility,
    double? opacity,
  }) {
    return VKIcon(
      position: position ?? this.position,
      radius: radius ?? this.radius,
      visibility: visibility ?? this.visibility,
      opacity: opacity ?? this.opacity,
    );
  }
}

class VKExtra {
  final bool pressCanBeDragged;
  final bool pressAndLock;
  final double sensitivity;

  const VKExtra({
    this.pressCanBeDragged = false,
    this.pressAndLock = false,
    this.sensitivity = 50,
  });

  factory VKExtra.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const VKExtra();
    return VKExtra(
      pressCanBeDragged: json['press_can_be_dragged'] as bool? ?? false,
      pressAndLock: json['press_and_lock'] as bool? ?? false,
      sensitivity: _toDouble(json['sensitivity'], fallback: 50),
    );
  }

  Map<String, dynamic> toJson() => {
        'press_can_be_dragged': pressCanBeDragged,
        'press_and_lock': pressAndLock,
        'sensitivity': sensitivity,
      };
}

/// Supported virtual key gestures. Mirrors UU's `type` field.
enum VKType {
  /// A single tap sends one key/mouse button.
  singleKey,
  /// A d-pad / joystick. UU encodes it as "W+A+S+D" and folds the four
  /// direction keys into one swipable key. Rendered by the v2 overlay.
  directionSwipeHold,
  /// A directional area that emits mouse wheel events.
  directionalMouseScroll,
  /// A macro that fires a sequence of keys with a fixed interval.
  macroSequence,

  unknown;

  static VKType fromJson(String? type) {
    switch (type) {
      case 'single_key':
        return VKType.singleKey;
      case 'direction_swipehold':
        return VKType.directionSwipeHold;
      case 'directional_mouse_scroll':
        return VKType.directionalMouseScroll;
      case 'macro_sequence':
        return VKType.macroSequence;
      default:
        return VKType.unknown;
    }
  }

  String toJson() {
    switch (this) {
      case VKType.singleKey:
        return 'single_key';
      case VKType.directionSwipeHold:
        return 'direction_swipehold';
      case VKType.directionalMouseScroll:
        return 'directional_mouse_scroll';
      case VKType.macroSequence:
        return 'macro_sequence';
      case VKType.unknown:
        return 'unknown';
    }
  }
}

/// A single virtual key on the overlay.
class VirtualKey {
  final String label; // UU label, e.g. "MOUSE_PRIMARY", "W+A+S+D", "ESCAPE"
  final String displayName;
  final VKType type;
  final String description;
  final VKIcon icon;
  final VKExtra extra;
  /// Optional macro steps (for [VKType.macroSequence]). Each entry is a UU
  /// label plus a press duration in milliseconds.
  final List<VKMacroStep> macroSteps;

  const VirtualKey({
    required this.label,
    required this.displayName,
    required this.type,
    required this.icon,
    this.description = '',
    this.extra = const VKExtra(),
    this.macroSteps = const [],
  });

  factory VirtualKey.fromJson(Map<String, dynamic> json) {
    List<VKMacroStep> steps = [];
    final raw = json['macro_steps'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map<String, dynamic>) steps.add(VKMacroStep.fromJson(e));
      }
    }
    return VirtualKey(
      label: (json['label'] as String?) ?? '',
      displayName: (json['display_name'] as String?) ?? '',
      type: VKType.fromJson(json['type'] as String?),
      description: (json['description'] as String?) ?? '',
      icon: json['icon'] is Map<String, dynamic>
          ? VKIcon.fromJson(json['icon'] as Map<String, dynamic>)
          : const VKIcon(
              position: VKPosition(relX: 50, relY: 50), radius: 18),
      extra: VKExtra.fromJson(
          json['extra'] is Map<String, dynamic>
              ? json['extra'] as Map<String, dynamic>
              : null),
      macroSteps: steps,
    );
  }

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{
      'label': label,
      'display_name': displayName,
      'type': type.toJson(),
      'description': description,
      'icon': icon.toJson(),
      'extra': extra.toJson(),
    };
    if (macroSteps.isNotEmpty) {
      m['macro_steps'] = macroSteps.map((s) => s.toJson()).toList();
    }
    return m;
  }

  VirtualKey copyWith({
    String? label,
    String? displayName,
    VKType? type,
    String? description,
    VKIcon? icon,
    VKExtra? extra,
    List<VKMacroStep>? macroSteps,
  }) {
    return VirtualKey(
      label: label ?? this.label,
      displayName: displayName ?? this.displayName,
      type: type ?? this.type,
      description: description ?? this.description,
      icon: icon ?? this.icon,
      extra: extra ?? this.extra,
      macroSteps: macroSteps ?? this.macroSteps,
    );
  }
}

class VKMacroStep {
  final String label;
  final int durationMs;

  const VKMacroStep({required this.label, this.durationMs = 80});

  factory VKMacroStep.fromJson(Map<String, dynamic> json) => VKMacroStep(
        label: (json['label'] as String?) ?? '',
        durationMs: (json['duration_ms'] as num?)?.toInt() ?? 80,
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        'duration_ms': durationMs,
      };
}

class VKConfigInfo {
  final String name;
  final String source;

  const VKConfigInfo({required this.name, this.source = ''});

  factory VKConfigInfo.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const VKConfigInfo(name: '默认方案');
    return VKConfigInfo(
      name: (json['name'] as String?) ?? '默认方案',
      source: (json['source'] as String?) ?? '',
    );
  }

  Map<String, dynamic> toJson() => {'name': name, 'source': source};
}

/// A complete VK plan (UU stores a list of these in one file).
class VKPlan {
  final VKConfigInfo configInfo;
  final List<VirtualKey> virtualKeys;

  const VKPlan({required this.configInfo, required this.virtualKeys});

  factory VKPlan.fromJson(Map<String, dynamic> json) {
    final keys = <VirtualKey>[];
    final raw = json['virtual_keys'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map<String, dynamic>) keys.add(VirtualKey.fromJson(e));
      }
    }
    return VKPlan(
      configInfo: VKConfigInfo.fromJson(
          json['config_info'] is Map<String, dynamic>
              ? json['config_info'] as Map<String, dynamic>
              : null),
      virtualKeys: keys,
    );
  }

  Map<String, dynamic> toJson() => {
        'config_info': configInfo.toJson(),
        'virtual_keys': virtualKeys.map((k) => k.toJson()).toList(),
      };

  /// Parse a full UU plan file (a JSON array of plans). Returns the first
  /// plan; throws [FormatException] on malformed input.
  static VKPlan fromPlanFile(String content) {
    final decoded = json.decode(content);
    if (decoded is List && decoded.isNotEmpty) {
      return VKPlan.fromJson(decoded.first as Map<String, dynamic>);
    }
    if (decoded is Map<String, dynamic>) return VKPlan.fromJson(decoded);
    throw const FormatException('Invalid VK plan file');
  }

  /// Serialize as a UU-compatible plan file (array with one plan).
  String toPlanFile() => json.encode([toJson()]);
}

double _toDouble(dynamic v, {double fallback = 0}) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}
