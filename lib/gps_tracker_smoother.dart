import 'dart:math' as math;
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart';

import 'gps_accuracy.dart';

/// Raw location sample fed into [GpsTrackerSmoother].
class GpsFixSample {
  final LatLng position;
  final DateTime timestamp;
  final double accuracyMeters;
  final double speedMps;
  final double? headingDeg;
  final bool isMock;

  factory GpsFixSample.fromPosition(Position fix) => GpsFixSample(
    position: LatLng(fix.latitude, fix.longitude),
    timestamp: fix.timestamp,
    accuracyMeters: fix.accuracy,
    // A speed smaller than its uncertainty is not evidence of travel.
    speedMps: fix.speed > 0 && fix.speedAccuracy > fix.speed ? -1 : fix.speed,
    headingDeg: fix.heading,
  );

  const GpsFixSample({
    required this.position,
    required this.timestamp,
    this.accuracyMeters = 10.0,
    this.speedMps = 0.0,
    this.headingDeg,
    this.isMock = false,
  });
}

/// Result of processing a single GPS fix.
class GpsFilterResult {
  final bool accepted;
  final LatLng? filteredPosition;
  final double? fusedHeadingDeg;
  final double speedMps;
  final bool shouldSnapImmediately;

  const GpsFilterResult({
    required this.accepted,
    this.filteredPosition,
    this.fusedHeadingDeg,
    this.speedMps = 0.0,
    this.shouldSnapImmediately = false,
  });
}

/// Output of a single 60 FPS frame tick.
class GpsFrameState {
  final LatLng? position;
  final double? headingDeg;
  final bool isSettled;

  const GpsFrameState({
    this.position,
    this.headingDeg,
    this.isSettled = true,
  });
}

class _RouteProjection {
  final LatLng point;
  final double distanceMeters;
  final int segmentIndex;
  final double segmentT;
  final double segmentBearingDeg;

  const _RouteProjection({
    required this.point,
    required this.distanceMeters,
    required this.segmentIndex,
    required this.segmentT,
    required this.segmentBearingDeg,
  });
}

/// Filters noisy GPS fixes, rejects high-speed spikes/glitches, optionally snaps
/// smoothly onto an active navigation route, fuses GPS course with compass
/// heading, and produces continuous 60 FPS puck motion without start-stop jumps.
class GpsTrackerSmoother {
  static const double _metersPerLatDeg = 111320.0;
  static const double _maxPlausibleSpeedMps = 55.0; // ~198 km/h
  static const double _maxDeadReckonSeconds = 1.0;
  static const double _gpsHeadingMinSpeedMps = 2.0; // ~7.2 km/h

  LatLng? _filteredPos;
  LatLng? _displayPos;
  double? _displayHeadingDeg;
  double? _targetHeadingDeg;

  double _velNorthMps = 0.0;
  double _velEastMps = 0.0;
  double _speedMps = 0.0;
  bool _inferredSpeed = false;
  double _varianceM2 = 100.0;

  DateTime? _lastFixTime;
  double _lastAccuracyM = 10.0;
  DateTime? _pendingOutlierTime;
  LatLng? _pendingOutlierPos;

  List<LatLng>? _lastRoute;
  int? _routeSnapIndex;
  bool _snappedToRoute = false;
  int _snappedSegmentIndex = 0;
  double _snappedSegmentT = 0.0;
  bool _movingForwardAlongRoute = true;

  LatLng? get displayPosition => _displayPos;
  LatLng? get filteredPosition => _filteredPos;
  double? get displayHeadingDeg => _displayHeadingDeg;
  double get speedMps => _speedMps;

  static double normalizeAngleDeg(double deg) => ((deg % 360.0) + 360.0) % 360.0;

  static double shortestAngleDeltaDeg(double fromDeg, double toDeg) =>
      ((toDeg - fromDeg + 540.0) % 360.0) - 180.0;

  static double _metersPerLngDeg(double latDeg) =>
      _metersPerLatDeg * math.cos(latDeg * math.pi / 180.0).clamp(0.01, 1.0);

  static double distanceMeters(LatLng a, LatLng b) {
    final avgLat = (a.latitude + b.latitude) * 0.5;
    final dNorth = (b.latitude - a.latitude) * _metersPerLatDeg;
    final dEast = (b.longitude - a.longitude) * _metersPerLngDeg(avgLat);
    return math.sqrt(dNorth * dNorth + dEast * dEast);
  }

  static double bearingDeg(LatLng a, LatLng b) {
    final avgLat = (a.latitude + b.latitude) * 0.5;
    final dNorth = (b.latitude - a.latitude) * _metersPerLatDeg;
    final dEast = (b.longitude - a.longitude) * _metersPerLngDeg(avgLat);
    if (dNorth == 0.0 && dEast == 0.0) return 0.0;
    return normalizeAngleDeg(math.atan2(dEast, dNorth) * 180.0 / math.pi);
  }

  /// Projects [origin] onto [route] and computes the forward road bearing
  /// [lookaheadMeters] ahead along the polyline, avoiding short initial spurs.
  static double? routeForwardBearingDeg(
    List<LatLng> route,
    LatLng origin, {
    double lookaheadMeters = 30.0,
    double maxDistanceMeters = 120.0,
  }) {
    if (route.length < 2) return null;
    return _bearingAhead(
      route,
      _projectRange(route, origin, 0, route.length - 2),
      lookaheadMeters,
      maxDistanceMeters,
    );
  }

  static double? _bearingAhead(
    List<LatLng> route,
    _RouteProjection? best,
    double lookaheadMeters,
    double maxDistanceMeters,
  ) {
    if (best == null || best.distanceMeters > maxDistanceMeters) return null;
    final ahead = _advanceAlongRoute(
      route,
      best.segmentIndex,
      best.segmentT,
      lookaheadMeters,
    );
    return distanceMeters(best.point, ahead) >= 1.0
        ? bearingDeg(best.point, ahead)
        : best.segmentBearingDeg;
  }

  static LatLng _offsetMeters(LatLng origin, double northMeters, double eastMeters) {
    final dLat = northMeters / _metersPerLatDeg;
    final dLng = eastMeters / _metersPerLngDeg(origin.latitude);
    return LatLng(origin.latitude + dLat, origin.longitude + dLng);
  }

  static LatLng _lerpLatLng(LatLng a, LatLng b, double t) {
    final clamped = t.clamp(0.0, 1.0);
    return LatLng(
      a.latitude + (b.latitude - a.latitude) * clamped,
      a.longitude + (b.longitude - a.longitude) * clamped,
    );
  }

  /// Explicitly sets both target and display heading (e.g., aligning to route on nav start).
  void setHeading(double headingDeg) {
    if (!headingDeg.isFinite) return;
    final normalized = normalizeAngleDeg(headingDeg);
    _targetHeadingDeg = normalized;
    _displayHeadingDeg = normalized;
  }

  /// Resets filter state (for dev mock jumps, simulation start, or explicit snap).
  void reset({LatLng? position, double? headingDeg}) {
    _filteredPos = position;
    _displayPos = position;
    if (headingDeg != null && headingDeg.isFinite) {
      final norm = normalizeAngleDeg(headingDeg);
      _displayHeadingDeg = norm;
      _targetHeadingDeg = norm;
    }
    _velNorthMps = 0.0;
    _velEastMps = 0.0;
    _speedMps = 0.0;
    _inferredSpeed = false;
    _varianceM2 = 25.0;
    _lastFixTime = null;
    _lastAccuracyM = 10.0;
    _pendingOutlierTime = null;
    _pendingOutlierPos = null;
    _lastRoute = null;
    _routeSnapIndex = null;
    _snappedToRoute = false;
  }

  /// Ingests a raw GPS fix and updates the filtered target, velocity, and
  /// heading. Returns whether the fix was accepted or rejected as a glitch.
  GpsFilterResult ingestFix(
    GpsFixSample fix, {
    List<LatLng>? activeRoute,
    double routeSnapMaxMeters = 22.0,
    bool isNavigating = false,
  }) {
    GpsFilterResult rejected() => GpsFilterResult(
      accepted: false,
      filteredPosition: _filteredPos,
      speedMps: _speedMps,
    );
    final pos = fix.position;
    if (!pos.latitude.isFinite ||
        !pos.longitude.isFinite ||
        pos.latitude.abs() > 90 ||
        pos.longitude.abs() > 180 ||
        !fix.accuracyMeters.isFinite ||
        fix.accuracyMeters < 0 ||
        (!fix.isMock && fix.accuracyMeters > gpsMaximumMeters)) {
      return rejected();
    }
    if (!fix.isMock &&
        _lastFixTime != null &&
        !fix.timestamp.isAfter(_lastFixTime!)) {
      return rejected();
    }

    // Zero means that the platform did not supply horizontal accuracy.
    final accuracy = fix.accuracyMeters > 0 ? fix.accuracyMeters : 15.0;
    final hasReportedSpeed =
        fix.speedMps.isFinite &&
        fix.speedMps >= 0 &&
        fix.speedMps <= _maxPlausibleSpeedMps;
    var reportedSpeed = hasReportedSpeed ? fix.speedMps : 0.0;
    double? inferredCourse;
    final validCourse =
        fix.headingDeg != null &&
        fix.headingDeg!.isFinite &&
        fix.headingDeg! >= 0.0 &&
        fix.headingDeg! <= 360.0;

    if (!identical(_lastRoute, activeRoute)) {
      _lastRoute = activeRoute;
      _routeSnapIndex = null;
      _snappedToRoute = false;
    }

    GpsFilterResult acquireLock() {
      _routeSnapIndex = null;
      _snappedToRoute = false;
      _movingForwardAlongRoute = true;
      var initialPos = fix.position;
      _RouteProjection? proj;
      if (activeRoute != null && activeRoute.length >= 2) {
        proj = _projectOntoRoute(activeRoute, initialPos);
        if (proj != null && proj.distanceMeters <= routeSnapMaxMeters) {
          initialPos = proj.point;
          _snappedToRoute = true;
          _snappedSegmentIndex = proj.segmentIndex;
          _snappedSegmentT = proj.segmentT;
          _routeSnapIndex = proj.segmentIndex;
        }
      }
      _filteredPos = initialPos;
      _displayPos = initialPos;
      _varianceM2 = accuracy * accuracy;
      _lastFixTime = fix.timestamp;
      _lastAccuracyM = accuracy;
      _speedMps = reportedSpeed;
      _inferredSpeed = inferredCourse != null;
      double? fusedHeading;
      final course = inferredCourse ?? (validCourse ? fix.headingDeg : null);
      if (course != null && reportedSpeed >= _gpsHeadingMinSpeedMps) {
        fusedHeading = normalizeAngleDeg(course);
        _targetHeadingDeg = fusedHeading;
        _displayHeadingDeg ??= fusedHeading;
        final rad = fusedHeading * math.pi / 180.0;
        _velNorthMps = reportedSpeed * math.cos(rad);
        _velEastMps = reportedSpeed * math.sin(rad);
      } else {
        if (isNavigating && activeRoute != null && activeRoute.length >= 2) {
          final navHeading = _bearingAhead(activeRoute, proj, 28, 80);
          if (navHeading != null) {
            fusedHeading = navHeading;
            _targetHeadingDeg = navHeading;
            _displayHeadingDeg ??= navHeading;
          }
        }
        _velNorthMps = 0.0;
        _velEastMps = 0.0;
      }
      return GpsFilterResult(
        accepted: true,
        filteredPosition: initialPos,
        fusedHeadingDeg: fusedHeading,
        speedMps: _speedMps,
        shouldSnapImmediately: true,
      );
    }

    if (_filteredPos == null || _lastFixTime == null) return acquireLock();
    final dtSec = fix.timestamp.difference(_lastFixTime!).inMicroseconds / 1e6;
    if (dtSec < 0) {
      return GpsFilterResult(
        accepted: false,
        filteredPosition: _filteredPos,
        speedMps: _speedMps,
      );
    }

    // Mock/simulation path: accept directly and compute exact velocity for
    // butter-smooth constant-speed glide.
    if (fix.isMock) {
      final prev = _filteredPos!;
      final safeDt = math.max(dtSec, 0.05);
      final dNorth = (fix.position.latitude - prev.latitude) * _metersPerLatDeg;
      final dEast =
          (fix.position.longitude - prev.longitude) *
          _metersPerLngDeg((prev.latitude + fix.position.latitude) * 0.5);
      final dist = math.sqrt(dNorth * dNorth + dEast * dEast);
      _velNorthMps = (dNorth / safeDt).clamp(-60.0, 60.0);
      _velEastMps = (dEast / safeDt).clamp(-60.0, 60.0);
      _speedMps = reportedSpeed > 0 ? reportedSpeed : (dist / safeDt);
      _filteredPos = fix.position;
      _displayPos ??= fix.position;
      _lastFixTime = fix.timestamp;
      _lastAccuracyM = 5.0;
      _snappedToRoute = false;
      double? fusedHeading;
      if (validCourse) {
        fusedHeading = normalizeAngleDeg(fix.headingDeg!);
      } else if (dist >= 0.5) {
        fusedHeading = bearingDeg(prev, fix.position);
      }
      if (fusedHeading != null) {
        _targetHeadingDeg = fusedHeading;
        _displayHeadingDeg ??= fusedHeading;
      }
      final snapNow = dist > 250.0;
      if (snapNow) {
        _displayPos = fix.position;
      }
      return GpsFilterResult(
        accepted: true,
        filteredPosition: _filteredPos,
        fusedHeadingDeg: fusedHeading,
        speedMps: _speedMps,
        shouldSnapImmediately: snapNow,
      );
    }

    final prevPos = _filteredPos!;
    final distMeters = distanceMeters(prevPos, fix.position);
    // Keep a stationary anchor rather than averaging every noisy fix into
    // the next one. A much better fix may correct a coarse starting point.
    final atRest = _speedMps < 1.2;
    final slow = reportedSpeed < (atRest ? 1.2 : 0.8);
    final radius = (accuracy * 1.25).clamp(5.0, gpsMaximumMeters);
    final betterLock =
        atRest &&
        _lastAccuracyM >= 20 &&
        accuracy <= _lastAccuracyM * 0.5 &&
        distMeters > 3 &&
        distMeters <= _lastAccuracyM * 1.5;
    // At a stop, require some actual travel before trusting a speed spike.
    final hold =
        !betterLock &&
        ((slow && distMeters <= radius) ||
            (atRest && distMeters <= math.min(radius, 5.0)));

    // Use measured travel and uncertainty to reject even modest sideways
    // jumps at city speeds. A second nearby fix can confirm a relocation.
    final travel = math.max(_speedMps, reportedSpeed) * dtSec;
    final allowed = math.max(
      15.0,
      travel + accuracy + _lastAccuracyM + 2 * dtSec * dtSec,
    );
    final suspect =
        !hold && !betterLock && ((atRest && slow) || distMeters > allowed);
    if (suspect) {
      final age = _pendingOutlierTime == null
          ? null
          : fix.timestamp.difference(_pendingOutlierTime!).inMicroseconds / 1e6;
      final pending = _pendingOutlierPos;
      bool confirmed = false;
      if (pending != null && age != null && age > 0 && age <= 5) {
        final step = distanceMeters(pending, pos);
        confirmed =
            step <=
            accuracy.clamp(6.0, 15.0) + math.max(2.0, reportedSpeed) * age;
        // Some devices never report speed. Two consistent, forward steps
        // can confirm real travel even when each exceeds the noise radius.
        final firstDt = dtSec - age;
        if (reportedSpeed == 0 &&
            age >= .25 &&
            firstDt >= .25 &&
            step >= math.max(2.0, accuracy * .65)) {
          final first = distanceMeters(prevPos, pending);
          final initialSpeed = first / firstDt;
          final nextSpeed = step / age;
          if (math.max(initialSpeed, nextSpeed) <= _maxPlausibleSpeedMps &&
              nextSpeed >= initialSpeed * .5 &&
              nextSpeed <= initialSpeed * 2 &&
              distMeters >= first + step * .8) {
            confirmed = true;
            reportedSpeed = nextSpeed;
            inferredCourse = bearingDeg(pending, pos);
          }
        }
      }
      if (!confirmed) {
        if (age == null || age > 0) {
          _pendingOutlierTime = fix.timestamp;
          _pendingOutlierPos = pos;
        }
        return rejected();
      }
    }
    _pendingOutlierTime = null;
    _pendingOutlierPos = null;

    if (hold) {
      _velNorthMps = 0;
      _velEastMps = 0;
      _speedMps = 0.0;
      _inferredSpeed = false;
      _lastFixTime = fix.timestamp;
      // A coarse reading held at the same anchor cannot make the next
      // precise fix look like a major improvement in the original lock.
      _lastAccuracyM = math.min(_lastAccuracyM, accuracy);
      double? navHeading;
      if (isNavigating && activeRoute != null && activeRoute.length >= 2) {
        final nearest = _projectOntoRoute(activeRoute, _filteredPos!);
        _routeSnapIndex = nearest?.segmentIndex;
        navHeading = _bearingAhead(activeRoute, nearest, 28, 80);
        if (navHeading != null) {
          _targetHeadingDeg = navHeading;
          _displayHeadingDeg ??= navHeading;
        }
      }
      return GpsFilterResult(
        accepted: true,
        filteredPosition: _filteredPos,
        fusedHeadingDeg: navHeading,
        speedMps: 0.0,
      );
    }

    if (suspect || betterLock || dtSec > 8 || distMeters > 250) {
      // Reuse initial route snapping and heading setup without extrapolating
      // across a gap. A zero-speed correction must not create fake velocity.
      return acquireLock();
    }

    // 1) Kalman predict step using prior velocity.
    final predictDt = dtSec.clamp(0.0, 2.0);
    final predictedPos = _offsetMeters(
      prevPos,
      _velNorthMps * predictDt,
      _velEastMps * predictDt,
    );
    final speedHint = math.max(reportedSpeed, _speedMps);
    final processSigma = 2.0 + speedHint * 0.45;
    _varianceM2 += processSigma * processSigma * math.max(dtSec, 0.1);

    // 2) Accuracy-weighted measurement update.
    final measSigma = math.max(accuracy, 4.0);
    final measVar = measSigma * measSigma;
    final kalmanGain = (_varianceM2 / (_varianceM2 + measVar)).clamp(0.24, 0.88);
    var updatedPos = _lerpLatLng(predictedPos, fix.position, kalmanGain);
    _varianceM2 = (1.0 - kalmanGain) * _varianceM2;

    // 3) Smooth velocity vector (fusing finite-difference displacement + GPS speed/course).
    final velDt = math.max(dtSec, 0.2);
    final avgLat = (prevPos.latitude + updatedPos.latitude) * 0.5;
    final dispNorthMps =
        (updatedPos.latitude - prevPos.latitude) * _metersPerLatDeg / velDt;
    final dispEastMps =
        (updatedPos.longitude - prevPos.longitude) *
        _metersPerLngDeg(avgLat) /
        velDt;
    final dispSpeed = math.sqrt(
      dispNorthMps * dispNorthMps + dispEastMps * dispEastMps,
    );

    if (reportedSpeed >= 1.5 && validCourse) {
      final rad = fix.headingDeg! * math.pi / 180.0;
      final gpsNorth = reportedSpeed * math.cos(rad);
      final gpsEast = reportedSpeed * math.sin(rad);
      _velNorthMps = gpsNorth * 0.65 + dispNorthMps * 0.35;
      _velEastMps = gpsEast * 0.65 + dispEastMps * 0.35;
    } else {
      _velNorthMps = dispNorthMps * 0.6 + _velNorthMps * 0.4;
      _velEastMps = dispEastMps * 0.6 + _velEastMps * 0.4;
    }
    final velMag = math.sqrt(
      _velNorthMps * _velNorthMps + _velEastMps * _velEastMps,
    );
    if (velMag > _maxPlausibleSpeedMps) {
      final scale = _maxPlausibleSpeedMps / velMag;
      _velNorthMps *= scale;
      _velEastMps *= scale;
    }
    if (reportedSpeed > 0) _inferredSpeed = false;
    if (_inferredSpeed || !hasReportedSpeed) {
      _speedMps = dispSpeed.clamp(0.0, _maxPlausibleSpeedMps);
    } else if (reportedSpeed < 0.5) {
      // Trust a stop from a working speed sensor before the next frame.
      _speedMps = 0;
      _velNorthMps = 0;
      _velEastMps = 0;
    } else {
      _speedMps = reportedSpeed * 0.75 + dispSpeed * 0.25;
    }

    // 4) Optional route polyline snapping to cancel perpendicular GPS road jitter.
    double? routeBearing;
    _RouteProjection? proj;
    _snappedToRoute = false;
    if (activeRoute != null && activeRoute.length >= 2) {
      proj = _projectOntoRoute(activeRoute, updatedPos);
      if (proj != null && proj.distanceMeters <= routeSnapMaxMeters) {
        const fullSnapMeters = 14.0;
        final double snapBlend;
        if (proj.distanceMeters <= fullSnapMeters) {
          snapBlend = 1.0;
        } else {
          snapBlend =
              1.0 -
              ((proj.distanceMeters - fullSnapMeters) /
                      (routeSnapMaxMeters - fullSnapMeters))
                  .clamp(0.0, 1.0);
        }
        updatedPos = _lerpLatLng(updatedPos, proj.point, snapBlend);
        _routeSnapIndex = proj.segmentIndex;
        _snappedSegmentIndex = proj.segmentIndex;
        _snappedSegmentT = proj.segmentT;
        _snappedToRoute = snapBlend >= 0.5;
        routeBearing = proj.segmentBearingDeg;
      }
    }

    // 5) Heading fusion: prefer steady GPS course at speed over noisy magnetometer.
    double? fusedHeading;
    final double minHeadingSpeed = isNavigating ? 1.0 : _gpsHeadingMinSpeedMps;
    final double? navRouteBearing =
        (isNavigating && activeRoute != null && activeRoute.length >= 2)
        ? (_bearingAhead(activeRoute, proj, 28, 80) ?? routeBearing)
        : routeBearing;
    if (_speedMps >= minHeadingSpeed) {
      if (validCourse && reportedSpeed > 0) {
        fusedHeading = normalizeAngleDeg(fix.headingDeg!);
      } else if (distMeters >= 2.5) {
        fusedHeading = bearingDeg(prevPos, updatedPos);
      }
      if (fusedHeading != null &&
          navRouteBearing != null &&
          (_snappedToRoute || isNavigating)) {
        final deltaToRoute = shortestAngleDeltaDeg(
          fusedHeading,
          navRouteBearing,
        );
        _movingForwardAlongRoute = deltaToRoute.abs() <= 90.0;
        if (_movingForwardAlongRoute && deltaToRoute.abs() <= 45.0) {
          fusedHeading = normalizeAngleDeg(fusedHeading + deltaToRoute * 0.45);
        }
      } else if (navRouteBearing != null) {
        _movingForwardAlongRoute = true;
      }
      if (fusedHeading != null) {
        _targetHeadingDeg = fusedHeading;
        _displayHeadingDeg ??= fusedHeading;
      }
    } else if (isNavigating && navRouteBearing != null) {
      // During active navigation while stationary/slow near a route, keep
      // heading locked to the road ahead instead of raw compass jitter.
      fusedHeading = navRouteBearing;
      _targetHeadingDeg = navRouteBearing;
      _displayHeadingDeg ??= navRouteBearing;
    }

    _filteredPos = updatedPos;
    _displayPos ??= updatedPos;
    _lastFixTime = fix.timestamp;
    _lastAccuracyM = accuracy;

    return GpsFilterResult(
      accepted: true,
      filteredPosition: _filteredPos,
      fusedHeadingDeg: fusedHeading,
      speedMps: _speedMps,
    );
  }

  /// Accepts magnetometer compass readings when stationary or walking slowly.
  /// Ignored while moving fast or during active route navigation so phone twists
  /// and magnetic interference cannot make the map rotation jump.
  bool ingestCompassHeading(
    double compassDeg, {
    required DateTime now,
    bool isNavigating = false,
  }) {
    if (!compassDeg.isFinite) return false;
    if (isNavigating && (_snappedToRoute || _targetHeadingDeg != null)) {
      return false;
    }
    final hasFreshFastGps =
        _speedMps >= _gpsHeadingMinSpeedMps &&
        _lastFixTime != null &&
        now.difference(_lastFixTime!).inMilliseconds < 3000;
    if (hasFreshFastGps) return false;

    final normalized = normalizeAngleDeg(compassDeg);
    if (_targetHeadingDeg != null &&
        shortestAngleDeltaDeg(_targetHeadingDeg!, normalized).abs() < 4.0) {
      return false;
    }
    _targetHeadingDeg = normalized;
    _displayHeadingDeg ??= normalized;
    return true;
  }

  /// Advances the displayed puck position and heading by one render frame using
  /// bounded constant-velocity (and route-curved) dead-reckoning plus smooth
  /// framerate-independent exponential tracking.
  GpsFrameState advanceFrame({
    required DateTime now,
    required double dtSeconds,
  }) {
    final basePos = _filteredPos;
    if (basePos == null) {
      return GpsFrameState(
        position: _displayPos,
        headingDeg: _displayHeadingDeg,
        isSettled: true,
      );
    }

    final dt = dtSeconds.clamp(0.001, 0.1);
    final currentDisplay = _displayPos ?? basePos;

    // Bounded dead-reckoning between GPS fixes when clearly moving.
    LatLng targetPos = basePos;
    final bool canExtrapolate =
        _speedMps >= 2.5 && _lastFixTime != null;
    if (canExtrapolate) {
      final elapsedSec =
          (now.difference(_lastFixTime!).inMicroseconds / 1e6)
              .clamp(0.0, _maxDeadReckonSeconds);
      if (elapsedSec > 0.0) {
        if (_snappedToRoute &&
            _movingForwardAlongRoute &&
            _lastRoute != null &&
            _lastRoute!.length >= 2) {
          targetPos = _advanceAlongRoute(
            _lastRoute!,
            _snappedSegmentIndex,
            _snappedSegmentT,
            _speedMps * elapsedSec,
          );
        } else {
          targetPos = _offsetMeters(
            basePos,
            _velNorthMps * elapsedSec,
            _velEastMps * elapsedSec,
          );
        }
      }
    }

    final distToTarget = distanceMeters(currentDisplay, targetPos);
    LatLng nextPos;
    if (distToTarget > 250.0 || distToTarget < 0.03) {
      nextPos = targetPos;
    } else {
      // Shorter time constant at higher speeds prevents lagging behind fast travel.
      final tauPos = _speedMps >= 10.0
          ? 0.11
          : (_speedMps >= 3.0 ? 0.15 : 0.22);
      final alphaPos = 1.0 - math.exp(-dt / tauPos);
      nextPos = _lerpLatLng(currentDisplay, targetPos, alphaPos);
    }
    _displayPos = nextPos;

    bool headingSettled = true;
    if (_targetHeadingDeg != null) {
      final curHeading = _displayHeadingDeg ?? _targetHeadingDeg!;
      final delta = shortestAngleDeltaDeg(curHeading, _targetHeadingDeg!);
      if (delta.abs() < 0.25) {
        _displayHeadingDeg = _targetHeadingDeg;
      } else {
        final alphaHeading = 1.0 - math.exp(-dt / 0.12);
        _displayHeadingDeg = normalizeAngleDeg(curHeading + delta * alphaHeading);
        headingSettled = false;
      }
    }

    final isExtrapolationDone =
        !canExtrapolate ||
        (_lastFixTime != null &&
            now.difference(_lastFixTime!).inMilliseconds >=
                (_maxDeadReckonSeconds * 1000).round());
    final posSettled =
        isExtrapolationDone && distanceMeters(nextPos, targetPos) < 0.08;

    return GpsFrameState(
      position: nextPos,
      headingDeg: _displayHeadingDeg,
      isSettled: posSettled && headingSettled,
    );
  }

  _RouteProjection? _projectOntoRoute(List<LatLng> route, LatLng p) {
    if (route.length < 2) return null;
    final lastSeg = route.length - 2;
    _RouteProjection? best;

    // Fast local search around previous matched segment first.
    if (_routeSnapIndex != null && _routeSnapIndex! <= lastSeg) {
      final start = math.max(0, _routeSnapIndex! - 8);
      final end = math.min(lastSeg, _routeSnapIndex! + 24);
      best = _projectRange(route, p, start, end);
      if (best != null && best.distanceMeters <= 35.0) {
        return best;
      }
    }
    return _projectRange(route, p, 0, lastSeg);
  }

  static _RouteProjection? _projectRange(
    List<LatLng> route,
    LatLng p,
    int startIdx,
    int endIdx,
  ) {
    _RouteProjection? best;
    for (int i = startIdx; i <= endIdx; i++) {
      final a = route[i];
      final b = route[i + 1];
      final avgLat = (a.latitude + b.latitude) * 0.5;
      final mLng = _metersPerLngDeg(avgLat);
      final abN = (b.latitude - a.latitude) * _metersPerLatDeg;
      final abE = (b.longitude - a.longitude) * mLng;
      final apN = (p.latitude - a.latitude) * _metersPerLatDeg;
      final apE = (p.longitude - a.longitude) * mLng;
      final abLenSq = abN * abN + abE * abE;
      final double t = abLenSq > 1e-6
          ? ((apN * abN + apE * abE) / abLenSq).clamp(0.0, 1.0)
          : 0.0;
      final projPoint = _lerpLatLng(a, b, t);
      final dN = (p.latitude - projPoint.latitude) * _metersPerLatDeg;
      final dE = (p.longitude - projPoint.longitude) * mLng;
      final dist = math.sqrt(dN * dN + dE * dE);
      if (best == null || dist < best.distanceMeters) {
        best = _RouteProjection(
          point: projPoint,
          distanceMeters: dist,
          segmentIndex: i,
          segmentT: t,
          segmentBearingDeg: abLenSq > 1e-6 ? bearingDeg(a, b) : 0.0,
        );
      }
    }
    return best;
  }

  static LatLng _advanceAlongRoute(
    List<LatLng> route,
    int segIndex,
    double segT,
    double advanceMeters,
  ) {
    if (route.length < 2) return route.first;
    var idx = segIndex.clamp(0, route.length - 2);
    var t = segT.clamp(0.0, 1.0);
    var remaining = advanceMeters;

    while (remaining > 0.0 && idx <= route.length - 2) {
      final a = route[idx];
      final b = route[idx + 1];
      final segLen = distanceMeters(a, b);
      if (segLen < 1e-3) {
        idx++;
        t = 0.0;
        continue;
      }
      final leftOnSeg = segLen * (1.0 - t);
      if (remaining <= leftOnSeg) {
        final nextT = t + remaining / segLen;
        return _lerpLatLng(a, b, nextT);
      }
      remaining -= leftOnSeg;
      idx++;
      t = 0.0;
    }
    return route.last;
  }
}
