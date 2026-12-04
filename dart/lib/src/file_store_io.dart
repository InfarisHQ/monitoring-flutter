import 'dart:convert';
import 'dart:io';

import 'offline_store.dart';

/// Stores unsent entries in one file (a JSON array), written atomically.
/// Flutter: put it in the application support directory.
class FileOfflineStore implements OfflineStore {
  FileOfflineStore(this.path);

  final String path;

  @override
  Future<List<String>> load() async {
    final file = File(path);
    try {
      if (!await file.exists()) return [];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return [];
      return decoded.whereType<String>().toList();
    } catch (_) {
      // A torn or foreign file is not worth a crash; start empty.
      return [];
    }
  }

  @override
  Future<void> save(List<String> entries) async {
    final file = File(path);
    try {
      if (entries.isEmpty) {
        if (await file.exists()) await file.delete();
        return;
      }
      await file.parent.create(recursive: true);
      final tmp = File('$path.tmp');
      await tmp.writeAsString(jsonEncode(entries), flush: true);
      await tmp.rename(path);
    } catch (_) {
      // Read-only or full disk: the entries stay in memory.
    }
  }
}
