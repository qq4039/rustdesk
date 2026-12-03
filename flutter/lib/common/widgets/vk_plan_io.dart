// Reading and writing virtual-key plans as files.
//
// The plan itself is a JSON document (see `VKPlan.toPlanFile()`), so this
// helper only deals with the text: it picks a location, writes the file and
// reads it back. It is shared by the v1 and the v2 overlay so both behave
// identically.
//
// Platform notes:
//   * `file_picker` can select a directory on Android and desktop.
//   * `file_picker.saveFile()` is only implemented on desktop in the
//     pinned version (5.5.0), so Android uses a directory picker and
//     writes the file itself.
//   * Android's scoped storage may reject writes into a user picked tree;
//     in that case we fall back to the app's own external directory, which
//     is always writable and reachable through a file manager.

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Name used for the exported file.
const String kVkPlanFileName = 'vk_plan.json';

/// Write [content] into a file the user chooses.
///
/// Returns the path of the written file, or `null` when the user cancelled.
Future<String?> exportPlanText(
  String content, {
  String fileName = kVkPlanFileName,
}) async {
  final dir = await _pickDirectory();
  if (dir == null) return null;
  try {
    return await _writeTo(Directory(dir), fileName, content);
  } catch (_) {
    // Scoped storage (Android 11+) can refuse the write. The app's own
    // external directory always works.
    final fallback = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    return _writeTo(Directory(fallback.path), fileName, content);
  }
}

/// Ask the user for a .json file and return its content, or `null` when the
/// user cancelled.
Future<String?> importPlanText() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['json'],
    withData: true,
  );
  if (result == null || result.files.isEmpty) return null;
  final file = result.files.first;
  if (file.bytes != null) {
    return utf8.decode(file.bytes!);
  }
  final path = file.path;
  if (path != null) {
    return File(path).readAsString();
  }
  return null;
}

/// Let the user choose a directory. Returns `null` when cancelled.
Future<String?> _pickDirectory() async {
  try {
    return await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select export folder',
    );
  } catch (_) {
    return null;
  }
}

Future<String> _writeTo(
  Directory dir,
  String fileName,
  String content,
) async {
  if (!dir.existsSync()) {
    await dir.create(recursive: true);
  }
  final file = File('${dir.path}${Platform.pathSeparator}$fileName');
  await file.writeAsString(content);
  return file.path;
}
