import 'dart:convert';
import 'dart:io';

/// Lightweight non-secret JSON persistence stored in the app's private data dir.
///
/// Bearer tokens MUST NEVER be passed to this store; use `SecureStorageService`.
abstract interface class LocalStoreService {
  Future<Map<String, Object?>?> readJson(String name);
  Future<void> writeJson(String name, Map<String, Object?> data);
  Future<void> delete(String name);
}

class FileLocalStoreService implements LocalStoreService {
  FileLocalStoreService({required this._resolveDir});

  final Future<String?> Function() _resolveDir;
  String? _cachedDir;

  Future<File?> _fileFor(String name) async {
    if (!RegExp(r'^[a-zA-Z0-9_\-]+$').hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'Invalid store file name');
    }
    _cachedDir ??= await _resolveDir();
    final dirPath = _cachedDir;
    if (dirPath == null || dirPath.isEmpty) {
      return null;
    }
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/$name.json');
  }

  @override
  Future<Map<String, Object?>?> readJson(String name) async {
    final file = await _fileFor(name);
    if (file == null || !file.existsSync()) {
      return null;
    }
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, Object?>.from(decoded);
      }
      return null;
    } on FormatException {
      return null;
    } on IOException {
      return null;
    }
  }

  @override
  Future<void> writeJson(String name, Map<String, Object?> data) async {
    final file = await _fileFor(name);
    if (file == null) {
      return;
    }
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file.path);
  }

  @override
  Future<void> delete(String name) async {
    final file = await _fileFor(name);
    if (file != null && file.existsSync()) {
      await file.delete();
    }
  }
}

class InMemoryLocalStoreService implements LocalStoreService {
  final Map<String, String> _blobs = {};

  @override
  Future<Map<String, Object?>?> readJson(String name) async {
    final raw = _blobs[name];
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, Object?>.from(decoded) : null;
  }

  @override
  Future<void> writeJson(String name, Map<String, Object?> data) async {
    _blobs[name] = jsonEncode(data);
  }

  @override
  Future<void> delete(String name) async {
    _blobs.remove(name);
  }
}
