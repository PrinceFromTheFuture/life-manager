import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The Home portrait. One file in app documents, replaced in place.
class PortraitStore {
  Future<File> _file() async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(root.path, 'profile'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, 'portrait.jpg'));
  }

  Future<File?> current() async {
    final file = await _file();
    if (await file.exists() && await file.length() > 0) return file;
    return null;
  }

  Future<File> save(String sourcePath) async {
    final dest = await _file();
    await File(sourcePath).copy(dest.path);
    return dest;
  }

  Future<void> clear() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
  }
}

final portraitStoreProvider = Provider<PortraitStore>((ref) => PortraitStore());

final portraitProvider = FutureProvider<File?>((ref) {
  return ref.watch(portraitStoreProvider).current();
});
