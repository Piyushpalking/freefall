import 'package:flutter/foundation.dart';

import '../../domain/models/app_models.dart';
import '../services/local_store_service.dart';

class SettingsRepository extends ChangeNotifier {
  SettingsRepository({required this._localStore});

  static const String _storeKey = 'settings';

  final LocalStoreService _localStore;
  AppSettings _settings = const AppSettings();

  AppSettings get settings => _settings;

  Future<void> load() async {
    final data = await _localStore.readJson(_storeKey);
    if (data != null) {
      _settings = AppSettings.fromJson(data);
    }
    notifyListeners();
  }

  Future<void> update(AppSettings Function(AppSettings current) transform) async {
    _settings = transform(_settings);
    await _localStore.writeJson(_storeKey, _settings.toJson());
    notifyListeners();
  }

  Future<void> acceptDisclosure() {
    return update(
      (s) => s.copyWith(
        disclosureAccepted: true,
        disclosureAcceptedAt: DateTime.now(),
      ),
    );
  }

  Future<void> resetAll() async {
    _settings = const AppSettings();
    await _localStore.delete(_storeKey);
    notifyListeners();
  }
}
