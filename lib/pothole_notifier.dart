import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class PotholeNotifier {
  PotholeNotifier._();

  static final PotholeNotifier instance = PotholeNotifier._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  DateTime? _lastShownAt;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    try {
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(),
        ),
      );
      _initialized = true;
    } catch (_) {
      _initialized = false;
    }
  }

  final approvalAlerts = ValueNotifier<bool>(false);
  static const _approvalKey = 'roadsense_local_approval_alerts';

  Future<void> restoreApprovalPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      approvalAlerts.value = prefs.getBool(_approvalKey) ?? false;
    } catch (_) {}
  }

  Future<bool> setApprovalAlerts(bool enabled) async {
    if (enabled) {
      await _ensureInitialized();
      if (!_initialized) return false;
      try {
        final android = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        final ios = _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        final granted = android != null
            ? await android.requestNotificationsPermission()
            : await ios?.requestPermissions(
                alert: true,
                sound: true,
                badge: true,
              );
        if (granted != true) return false;
      } catch (_) {
        return false;
      }
    }
    approvalAlerts.value = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_approvalKey, enabled);
      if (!enabled && _initialized) await _plugin.cancel(2);
    } catch (_) {}
    return true;
  }

  Future<bool> showApproval(String message) async {
    if (!approvalAlerts.value) return false;
    await _ensureInitialized();
    if (!_initialized) return false;
    try {
      await _plugin.show(
        2,
        'Report approved',
        message,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'report_approvals',
            'Report approvals',
            channelDescription: 'Updates on road reports you submitted',
          ),
          iOS: DarwinNotificationDetails(),
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> showPotholeAlert(
    String distanceText, {
    String defectName = 'Pothole',
  }) async {
    final AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
    if (state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached) {
      return;
    }
    final DateTime now = DateTime.now();
    if (_lastShownAt != null &&
        now.difference(_lastShownAt!) < const Duration(seconds: 15)) {
      return;
    }
    try {
      await _ensureInitialized();
      await _plugin.show(
        1,
        '$defectName warning',
        '$distanceText - slow down',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'pothole_alerts',
            'Pothole Alerts',
            channelDescription: 'Background pothole proximity warnings',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
      );
      _lastShownAt = now;
    } catch (_) {}
  }
}
