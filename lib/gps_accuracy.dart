import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// Same thresholds as navigation. The accuracy number is an estimate.
const gpsWarningMeters = 35.0;
const gpsMaximumMeters = 65.0;
const gpsFreshness = Duration(seconds: 15);

bool recentGpsTime(DateTime fixTime, DateTime now) {
  final age = now.difference(fixTime);
  return age >= const Duration(seconds: -5) && age <= gpsFreshness;
}

bool usablePhotoPosition(Position position, DateTime now) =>
    recentGpsTime(position.timestamp, now) &&
    position.latitude.abs() <= 90 &&
    position.longitude.abs() <= 180 &&
    position.accuracy.isFinite &&
    position.accuracy >= 0 &&
    position.accuracy <= gpsMaximumMeters;

typedef GpsReading = ({String label, bool warning});

GpsReading gpsReading(double accuracy, {bool accepted = true}) {
  if (!accuracy.isFinite || accuracy <= 0) {
    return (label: 'GPS accuracy unknown', warning: true);
  }
  final meters = accuracy.ceil();
  if (accuracy > gpsWarningMeters) {
    return (label: 'Weak GPS · ±$meters m', warning: true);
  }
  if (!accepted) return (label: 'Checking GPS position', warning: true);
  return (label: 'GPS ±$meters m', warning: false);
}

/// Only the readout listens to these changes. Keep one expiry timer regardless
/// of fix frequency, even when the position is stationary.
class GpsAccuracyMonitor extends ValueNotifier<GpsReading?> {
  GpsAccuracyMonitor({DateTime Function()? now})
    : _now = now ?? DateTime.now,
      super(null);
  final DateTime Function() _now;
  DateTime? _last;
  Timer? _timer;

  bool isNew(DateTime timestamp) {
    if (_last != null && !timestamp.isAfter(_last!)) return false;
    if (!recentGpsTime(timestamp, _now())) {
      if (_last == null || !recentGpsTime(_last!, _now())) unavailable();
      return false;
    }
    return true;
  }

  void record(DateTime timestamp, double accuracy, {required bool accepted}) {
    _last = timestamp;
    value = gpsReading(accuracy, accepted: accepted);
    _timer ??= Timer(timestamp.add(gpsFreshness).difference(_now()), _expire);
  }

  void _expire() {
    final remaining = _last!.add(gpsFreshness).difference(_now());
    if (remaining > Duration.zero) {
      _timer = Timer(remaining, _expire);
      return;
    }
    unavailable();
  }

  void unavailable() {
    _timer?.cancel();
    _timer = null;
    value = (label: 'GPS signal delayed', warning: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
