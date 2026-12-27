import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:my_flutter_app/gps_accuracy.dart';
import 'package:my_flutter_app/gps_indicator.dart';
import 'package:my_flutter_app/gps_tracker_smoother.dart';

void main() {
  final start = DateTime(2026, 1, 1, 8);
  test(
    'GPS confidence includes weak, unavailable and unconfirmed readings',
    () {
      expect(gpsReading(5.2).label, 'GPS ±6 m');
      expect(gpsReading(35).warning, isFalse);
      for (final value in [35.1, 0.0, -1.0, double.nan, double.infinity]) {
        expect(gpsReading(value).warning, isTrue);
      }
      expect(gpsReading(6, accepted: false).warning, isTrue);
    },
  );
  test(
    'Expired or coarse cached coordinates cannot be attached to a new photo',
    () {
      Position fix(double meters, int seconds) => Position(
        latitude: 14.85,
        longitude: 120.98,
        timestamp: start.add(Duration(seconds: seconds)),
        accuracy: meters,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
      expect(usablePhotoPosition(fix(20, -5), start), isTrue);
      expect(usablePhotoPosition(fix(8, -16), start), isFalse);
      expect(usablePhotoPosition(fix(120, -2), start), isFalse);
      expect(usablePhotoPosition(fix(5, 61), start), isFalse);
    },
  );
  testWidgets('Only the accuracy badge refreshes, expires and recovers', (
    tester,
  ) async {
    var now = start;
    final monitor = GpsAccuracyMonitor(now: () => now);
    int changes = 0;
    monitor.addListener(() => changes++);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              GpsIndicator(monitor: monitor),
              GpsIndicator(monitor: monitor, warningsOnly: true),
            ],
          ),
        ),
      ),
    );
    monitor.record(now, 8, accepted: true);
    await tester.pump();
    expect(find.text('GPS ±8 m'), findsOneWidget);
    expect(monitor.isNew(now), isFalse);
    now = now.add(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 10));
    monitor.record(now, 8, accepted: true);
    expect(changes, 1);
    now = now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(monitor.value!.warning, isFalse);
    now = now.add(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('GPS signal delayed'), findsNWidgets(2));
    monitor.record(now, 80, accepted: false);
    await tester.pump();
    expect(find.text('Weak GPS · ±80 m'), findsNWidgets(2));
    now = now.add(const Duration(seconds: 1));
    monitor.record(now, 4, accepted: true);
    await tester.pump();
    expect(find.text('GPS ±4 m'), findsOneWidget);
    expect(monitor.isNew(start), isFalse);
    expect(monitor.value!.warning, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    monitor.dispose();
  });
  test(
    'A parked phone stays anchored through alternating coarse and precise fixes',
    () {
      final filter = GpsTrackerSmoother();
      const anchor = LatLng(14.85, 120.98);
      for (int n = 0; n < 120; n++) {
        final uncertain = n.isOdd;
        final result = filter.ingestFix(
          GpsFixSample(
            timestamp: start.add(Duration(seconds: n)),
            position: n == 0
                ? anchor
                : LatLng(
                    anchor.latitude + (uncertain ? 12 : 4) / 111320,
                    anchor.longitude,
                  ),
            accuracyMeters: uncertain ? 30 : 6,
          ),
        );
        expect(result.accepted, isTrue);
        expect(result.filteredPosition, anchor);
        expect(result.speedMps, 0);
      }
      expect(filter.ingestCompassHeading(45, now: start), isTrue);
      expect(filter.ingestCompassHeading(46, now: start), isFalse);
    },
  );
}
