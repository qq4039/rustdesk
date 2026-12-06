// Persistence for the virtual key plan. Uses RustDesk's local-option bridge
// (backed by the native shared-preferences store) so it works on AArch64
// Android without adding a new plugin or Rust FFI.

import 'dart:convert';

import '../../../models/platform_model.dart';
import 'vk_default_plan.dart';
import 'vk_model.dart';

const String _kPlanKey = 'vk-mapping-v3-plan';
const String _kEnabledKey = 'vk-mapping-v3-enabled';

class VKStore {
  Future<void> init() async {
    // The local-option bridge is synchronous and lazily initialized; nothing
    // to set up. Kept async to allow a future migration to file-based storage.
  }

  bool loadEnabled() {
    return bind.mainGetLocalOption(key: _kEnabledKey) == 'Y';
  }

  void saveEnabled(bool enabled) {
    bind.mainSetLocalOption(key: _kEnabledKey, value: enabled ? 'Y' : 'N');
  }

  Future<VKPlan> loadPlan() async {
    final raw = bind.mainGetLocalOption(key: _kPlanKey);
    if (raw.isEmpty) return buildDefaultVKPlan();
    try {
      return VKPlan.fromPlanFile(raw);
    } catch (_) {
      return buildDefaultVKPlan();
    }
  }

  Future<void> savePlan(VKPlan plan) async {
    bind.mainSetLocalOption(key: _kPlanKey, value: plan.toPlanFile());
  }

  Future<void> exportPlanText(String text) async {
    // Mirrors the "export" pattern used elsewhere: store the serialized plan
    // in a well-known local option that can be read/copied by the user.
    bind.mainSetLocalOption(key: 'vk-mapping-v3-export', value: text);
  }

  Future<String?> importPlanText() async {
    final raw = bind.mainGetLocalOption(key: 'vk-mapping-v3-import');
    if (raw.isEmpty) return null;
    // Validate before handing back to the caller.
    try {
      VKPlan.fromPlanFile(raw);
    } catch (_) {
      return null;
    }
    return raw;
  }

  /// Import directly from a JSON string (used by tests / programmatic import).
  Future<bool> importFromString(String text) async {
    try {
      VKPlan.fromPlanFile(text);
    } catch (_) {
      return false;
    }
    bind.mainSetLocalOption(key: 'vk-mapping-v3-import', value: text);
    return true;
  }

  String encodePlan(VKPlan plan) => json.encode([plan.toJson()]);
}
