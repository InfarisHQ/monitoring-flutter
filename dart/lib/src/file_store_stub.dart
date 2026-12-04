import 'offline_store.dart';

/// No file system on the web: behaves as [MemoryOfflineStore].
class FileOfflineStore extends MemoryOfflineStore {
  FileOfflineStore(this.path);

  final String path;
}
