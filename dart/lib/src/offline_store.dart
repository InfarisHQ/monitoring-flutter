/// Keeps unsent entries across app restarts. Each entry is one JSON line.
abstract class OfflineStore {
  Future<List<String>> load();

  /// Replaces what is stored with [entries] (may be empty).
  Future<void> save(List<String> entries);
}

/// Keeps entries for the lifetime of the process only.
class MemoryOfflineStore implements OfflineStore {
  List<String> _entries = const [];

  @override
  Future<List<String>> load() async => List.of(_entries);

  @override
  Future<void> save(List<String> entries) async {
    _entries = List.of(entries);
  }
}
