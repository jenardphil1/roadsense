import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device preference. Explicit submits, retries and navigation still work.
class DataSaver extends ValueNotifier<bool> {
  DataSaver({bool enabled = false}) : super(enabled);
  static final instance = DataSaver(enabled: !kIsWeb);
  static const _key = 'roadsense_data_saver';
  int _revision = 0;

  Duration get retryInterval => Duration(minutes: value ? 15 : 1);
  int get maxNativeZoom => value ? 18 : 20;
  int panBuffer(int normal) => value ? 0 : normal;

  Future<void> restore() async {
    final revision = _revision;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (revision == _revision) value = prefs.getBool(_key) ?? !kIsWeb;
    } catch (_) {
      // Preferences may be unavailable in private browsing.
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _revision++;
    value = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, enabled);
    } catch (_) {
      // The active session can still use the selected preference.
    }
  }
}
