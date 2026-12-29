import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../domain/models/app_models.dart';
import '../../domain/security/pairing.dart';
import '../services/local_store_service.dart';
import '../services/platform_bridge_service.dart';

/// Stores device metadata locally and bearer tokens exclusively in OS secure storage.
class DeviceRepository extends ChangeNotifier {
  DeviceRepository({
    required this._localStore,
    required this._secureStorage,
  });

  static const String _storeKey = 'devices';
  static const String _tokenPrefix = 'freefall.device.token.';

  final LocalStoreService _localStore;
  final SecureStorageService _secureStorage;

  List<DeviceProfile> _devices = const [];
  bool _loaded = false;

  List<DeviceProfile> get devices => _devices;
  bool get isLoaded => _loaded;

  Future<void> load() async {
    final data = await _localStore.readJson(_storeKey);
    final rawList = data?['devices'];
    final loaded = <DeviceProfile>[];
    if (rawList is List) {
      for (final item in rawList.whereType<Map>()) {
        final profile =
            DeviceProfile.fromJson(Map<String, Object?>.from(item));
        if (profile.id.isEmpty || profile.url.isEmpty) continue;
        final token = await _secureStorage.read('$_tokenPrefix${profile.id}');
        loaded.add(profile.copyWith(hasToken: token != null && token.isNotEmpty));
      }
    }
    _devices = List.unmodifiable(loaded);
    _loaded = true;
    notifyListeners();
  }

  Future<ValidationResult<DeviceProfile>> saveDevice({
    String? existingId,
    required String name,
    required String rawUrl,
    required String token,
    DesktopPlatform platform = DesktopPlatform.auto,
    bool allowInsecureLan = false,
  }) async {
    final urlCheck = UrlPolicy.validate(
      rawUrl,
      allowInsecureLan: allowInsecureLan,
    );
    if (!urlCheck.isOk) {
      return ValidationResult.err(urlCheck.error);
    }
    final normalizedUri = urlCheck.value!;
    final loopback = UrlPolicy.isLoopbackHost(normalizedUri.host);

    final trimmedToken = token.trim();
    final keepExistingToken = existingId != null && trimmedToken.isEmpty;
    if (!keepExistingToken) {
      final tokenError = TokenValidator.validate(
        trimmedToken,
        required: !loopback,
      );
      if (tokenError != null) {
        return ValidationResult.err(tokenError);
      }
    }

    final id = existingId ?? _generateId();
    final cleanName = name.trim().isEmpty ? normalizedUri.host : name.trim();

    if (!keepExistingToken) {
      if (trimmedToken.isNotEmpty) {
        await _secureStorage.write('$_tokenPrefix$id', trimmedToken);
      } else {
        await _secureStorage.delete('$_tokenPrefix$id');
      }
    }

    final existingToken =
        await _secureStorage.read('$_tokenPrefix$id');
    final profile = DeviceProfile(
      id: id,
      name: cleanName,
      url: normalizedUri.toString(),
      platform: platform,
      allowInsecureLan: allowInsecureLan,
      hasToken: existingToken != null && existingToken.isNotEmpty,
    );

    final updated = List<DeviceProfile>.from(_devices);
    final index = updated.indexWhere((d) => d.id == id);
    if (index >= 0) {
      updated[index] = profile.copyWith(
        lastConnectedAt: updated[index].lastConnectedAt,
      );
    } else {
      updated.add(profile);
    }
    _devices = List.unmodifiable(updated);
    await _persist();
    notifyListeners();
    return ValidationResult.ok(profile);
  }

  Future<ValidationResult<DeviceProfile>> importPairingUri(
    String rawUri, {
    bool allowInsecureLan = false,
  }) async {
    final parsed = PairingUriParser.parse(
      rawUri,
      allowInsecureLan: allowInsecureLan,
    );
    if (!parsed.isOk) {
      return ValidationResult.err(parsed.error);
    }
    final data = parsed.value!;
    return saveDevice(
      name: data.name,
      rawUrl: data.url,
      token: data.token,
      platform: data.platform,
      allowInsecureLan: data.allowInsecureLan,
    );
  }

  Future<String?> readToken(String deviceId) async {
    return _secureStorage.read('$_tokenPrefix$deviceId');
  }

  Future<void> markConnected(String deviceId) async {
    final updated = _devices.map((d) {
      if (d.id == deviceId) {
        return d.copyWith(lastConnectedAt: DateTime.now());
      }
      return d;
    }).toList(growable: false);
    _devices = List.unmodifiable(updated);
    await _persist();
    notifyListeners();
  }

  Future<void> deleteDevice(String deviceId) async {
    await _secureStorage.delete('$_tokenPrefix$deviceId');
    _devices = List.unmodifiable(
      _devices.where((d) => d.id != deviceId).toList(growable: false),
    );
    await _persist();
    notifyListeners();
  }

  Future<void> clearAll() async {
    for (final device in _devices) {
      await _secureStorage.delete('$_tokenPrefix${device.id}');
    }
    _devices = const [];
    await _localStore.delete(_storeKey);
    notifyListeners();
  }

  Future<void> _persist() async {
    await _localStore.writeJson(_storeKey, {
      'devices': _devices.map((d) => d.toJson()).toList(growable: false),
    });
  }

  String _generateId() {
    final rand = Random.secure();
    final bytes = List<int>.generate(8, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
