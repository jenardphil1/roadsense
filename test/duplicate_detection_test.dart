import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_flutter_app/admin_duplicates_view.dart';
import 'package:my_flutter_app/admin_report_query.dart';
import 'package:my_flutter_app/approval_priority.dart';
import 'package:my_flutter_app/image_dhash.dart';

import 'test_fonts.dart';

AdminReportRow _report({
  required String id,
  String status = 'pending',
  String defect = 'Pothole',
  String dpwhCode = 'CODE 01',
  int classId = 0,
  double lat = 14.81970,
  double lng = 120.95750,
  String imageDHash = '',
  double? gpsAccuracyMeters,
  DateTime? timestamp,
  String reporterUid = 'u1',
  String barangay = 'Poblacion',
  String? roadName,
  bool isResolved = false,
  List<String> notDuplicateIds = const [],
  List<Map<String, dynamic>> detections = const [],
  List<Map<String, dynamic>> combinedEvidence = const [],
  List<String> additionalDefectClasses = const [],
}) {
  return AdminReportRow.fromMap(id, {
    'status': status,
    'primaryDefect': defect,
    'primaryDpwhCode': dpwhCode,
    'primaryClassId': classId,
    'latitude': lat,
    'longitude': lng,
    'imageDHash': imageDHash,
    'gpsAccuracyMeters': ?gpsAccuracyMeters,
    'timestamp': (timestamp ?? DateTime.utc(2026, 11, 20, 9, 0))
        .toIso8601String(),
    'reporterUid': reporterUid,
    'reporterName': 'Surveyor $reporterUid',
    'barangay': barangay,
    'roadName': ?roadName,
    if (isResolved) 'isResolved': true,
    'city': 'Santa Maria',
    'province': 'Bulacan',
    'imageUrl':
        'https://potholestorage2026.blob.core.windows.net/photos/$id.jpg',
    'notDuplicateIds': notDuplicateIds,
    'detections': detections.isNotEmpty
        ? detections
        : [
            {'className': defect, 'confidence': 0.85},
          ],
    'combinedEvidence': combinedEvidence,
    'additionalDefectClasses': additionalDefectClasses,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadTestFonts);

  group('Perceptual dHash & entropy guard', () {
    test(
      'rejects flat/degenerate asphalt hashes and accepts structured ones',
      () {
        expect(hasReliableDHashEntropy('0000000000000000'), isFalse);
        expect(hasReliableDHashEntropy('ffffffffffffffff'), isFalse);
        expect(hasReliableDHashEntropy('000000000000000f'), isFalse); // 4 bits
        expect(hasReliableDHashEntropy('a5a55a5aa5a55a5a'), isTrue); // 32 bits
        expect(dHashHammingDistance('a5a55a5aa5a55a5a', 'a5a55a5aa5a55a5a'), 0);
        expect(
          dHashSimilarityPercent('a5a55a5aa5a55a5a', 'a5a55a5aa5a55a5b'),
          greaterThanOrEqualTo(98),
        );
      },
    );

    test('computes deterministic dHash from 9x8 luma grid', () {
      final ascending = List<int>.generate(72, (i) => (i % 9) * 20);
      // Left < right in every pair -> all 0 bits
      expect(dHashFromLumaGrid(ascending), '0000000000000000');

      final alternating = List<int>.generate(
        72,
        (i) => ((i % 9).isEven ? 200 : 20),
      );
      expect(hasReliableDHashEntropy(dHashFromLumaGrid(alternating)), isTrue);
    });
  });

  group('Robust duplicate & different-angle combine scoring', () {
    test(
      'suggests additional evidence when the reports share a defect class',
      () {
        final primary = _report(
          id: 'approved-1',
          status: 'approved',
          defect: 'Pothole',
          dpwhCode: 'CODE 01',
          classId: 0,
          lat: 14.81970,
          lng: 120.95750,
          imageDHash: 'a5a55a5aa5a55a5a',
          reporterUid: 'u1',
          timestamp: DateTime.utc(2026, 11, 20, 8, 0),
        );
        // The newer photo adds an alligator crack and also detects the pothole.
        final newerAngle = _report(
          id: 'pending-angle-2',
          status: 'pending',
          defect: 'Alligator crack',
          dpwhCode: 'CODE 02',
          classId: 1,
          lat: 14.81975,
          lng: 120.95752,
          imageDHash: '5a5aa5a55a5aa5a5',
          reporterUid: 'u2',
          timestamp: DateTime.utc(2026, 11, 20, 8, 20),
          detections: const [
            {'className': 'Alligator crack'},
            {'className': 'Pothole'},
          ],
        );

        final matches = computeRobustDuplicateCandidates([primary, newerAngle]);
        expect(matches, hasLength(1));
        final m = matches.single;
        expect(m.primaryRow.id, 'approved-1');
        expect(m.candidateRow.id, 'pending-angle-2');
        expect(m.kind, AdminDuplicateKind.combineAngleCandidate);
        expect(m.score, greaterThanOrEqualTo(55));
        expect(m.newDefectLabelsFromCandidate, ['Alligator crack']);
      },
    );

    test('different defect classes at the same GPS pin stay separate', () {
      const photoHash = 'a5a55a5aa5a55a5a';
      final pothole = _report(
        id: 'approved-pothole',
        status: 'approved',
        imageDHash: photoHash,
      );
      final longitudinal = _report(
        id: 'longitudinal',
        defect: 'Longitudinal crack',
        dpwhCode: 'CODE 12',
        classId: 2,
        imageDHash: photoHash,
      );
      final transverse = _report(
        id: 'transverse',
        defect: 'Transverse crack',
        dpwhCode: 'CODE 12',
        classId: 3,
        imageDHash: photoHash,
      );
      expect(
        computeRobustDuplicateCandidates([pothole, longitudinal, transverse]),
        isEmpty,
      );
    });

    test('the same photo needs a nearby, active hazard', () {
      const photoHash = 'a5a55a5aa5a55a5a';
      final pending = _report(id: 'pending', imageDHash: photoHash);
      final farAway = _report(
        id: 'far-away',
        status: 'approved',
        lat: 14.82570,
        imageDHash: photoHash,
      );
      final repaired = _report(
        id: 'repaired',
        status: 'approved',
        imageDHash: photoHash,
        isResolved: true,
      );
      expect(
        computeRobustDuplicateCandidates([pending, farAway, repaired]),
        isEmpty,
      );
    });

    test(
      'ranks strong photo and location evidence above weaker GPS or conflicting streets',
      () {
        const photoHash = 'a5a55a5aa5a55a5a';
        final primary = _report(
          id: 'primary',
          status: 'approved',
          imageDHash: photoHash,
          roadName: 'Tindalo Street',
          gpsAccuracyMeters: 4,
        );
        AdminDuplicateCandidate match({
          String? hash,
          double accuracy = 4,
          String? road,
        }) {
          final other = _report(
            id: 'pending',
            lat: 14.81971,
            imageDHash: hash ?? '',
            gpsAccuracyMeters: accuracy,
            roadName: road,
          );
          return computeRobustDuplicateCandidates([primary, other]).single;
        }

        final strong = match(hash: photoHash, road: 'tindalo street');
        expect(strong.kind, AdminDuplicateKind.exactOrNearDuplicate);
        expect(strong.confidenceBand, AdminDuplicateConfidenceBand.high);
        final missingPhoto = match();
        final uncertainGps = match(hash: photoHash, accuracy: 45);
        final differentStreet = match(hash: photoHash, road: 'Maligaya Street');
        for (final weaker in [missingPhoto, uncertainGps, differentStreet]) {
          expect(weaker.confidenceBand, AdminDuplicateConfidenceBand.moderate);
          expect(weaker.score, lessThan(strong.score));
        }
        expect(missingPhoto.kind, AdminDuplicateKind.combineAngleCandidate);
        expect(differentStreet.reasons, contains('Different reported streets'));
      },
    );

    test(
      'filters out bad recommendations (>15m with different defect & photo, >45d apart, or flat hashes)',
      () {
        final base = _report(
          id: 'base',
          status: 'approved',
          defect: 'Pothole',
          lat: 14.81970,
          lng: 120.95750,
          imageDHash: '0000000000000000', // degenerate flat asphalt
          barangay: 'Poblacion',
          timestamp: DateTime.utc(2026, 11, 20, 8, 0),
        );
        // ~18m away, different defect, unrelated flat hash -> bad match must be excluded
        final farDifferent = _report(
          id: 'far-diff',
          status: 'pending',
          defect: 'Transverse crack',
          dpwhCode: 'CODE 12',
          classId: 3,
          lat: 14.81986,
          lng: 120.95750,
          imageDHash: '0000000000000000',
          barangay: 'Cay Pombo',
          timestamp: DateTime.utc(2026, 11, 20, 9, 0),
        );
        // 60 days later at same GPS spot with different photo -> historical, not duplicate
        final oldRecurring = _report(
          id: 'old-60d',
          status: 'pending',
          defect: 'Pothole',
          lat: 14.81971,
          lng: 120.95751,
          imageDHash: '5a5aa5a55a5aa5a5',
          timestamp: DateTime.utc(2027, 1, 20, 8, 0),
        );

        final matches = computeRobustDuplicateCandidates([
          base,
          farDifferent,
          oldRecurring,
        ]);
        expect(matches, isEmpty);
      },
    );

    test(
      'dismissed notDuplicateIds pair is excluded without changing pending status',
      () {
        final a = _report(
          id: 'p-older',
          status: 'pending',
          lat: 14.81970,
          lng: 120.95750,
          notDuplicateIds: ['p-newer'],
          timestamp: DateTime.utc(2026, 11, 20, 8, 0),
        );
        final b = _report(
          id: 'p-newer',
          status: 'pending',
          lat: 14.81972,
          lng: 120.95751,
          timestamp: DateTime.utc(2026, 11, 20, 8, 5),
        );

        expect(computeRobustDuplicateCandidates([a, b]), isEmpty);
        expect(a.status, AdminReportStatus.pending);
        expect(b.status, AdminReportStatus.pending);
      },
    );

    test(
      'parses combinedEvidence, additionalDefectClasses, and merged status cleanly',
      () {
        final combined = _report(
          id: 'combo-1',
          status: 'approved',
          defect: 'Pothole',
          additionalDefectClasses: ['Alligator crack'],
          combinedEvidence: [
            {
              'sourceReportId': 'sec-99',
              'imageUrl':
                  'https://potholestorage2026.blob.core.windows.net/photos/sec-99.jpg',
              'defectLabel': 'Alligator crack',
              'dpwhCode': 'CODE 02',
              'reporterName': 'Maria',
            },
          ],
        );
        expect(combined.totalPhotoCount, 2);
        expect(combined.allDefectLabels, ['Pothole', 'Alligator crack']);

        final mergedRow = _report(id: 'sec-99', status: 'merged');
        expect(mergedRow.status, AdminReportStatus.merged);
        expect(
          filterAndSortAdminRows([
            combined,
            mergedRow,
          ], filter: const AdminReportFilter(statuses: {})).map((r) => r.id),
          ['combo-1'],
        );
      },
    );
  });

  group('AdminDuplicatesView UI actions', () {
    testWidgets(
      'Not a Duplicate never approves and Combine/Swap pass expected pair',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final older = _report(
          id: 'rep-older-1',
          status: 'pending',
          defect: 'Pothole',
          lat: 14.81970,
          lng: 120.95750,
          timestamp: DateTime.utc(2026, 11, 20, 8, 0),
        );
        final newer = _report(
          id: 'rep-newer-2',
          status: 'pending',
          defect: 'Alligator crack',
          dpwhCode: 'CODE 02',
          classId: 1,
          lat: 14.81974,
          lng: 120.95751,
          timestamp: DateTime.utc(2026, 11, 20, 8, 10),
          detections: const [
            {'className': 'Alligator crack'},
            {'className': 'Pothole'},
          ],
        );

        final candidates = computeRobustDuplicateCandidates([older, newer]);
        expect(candidates, hasLength(1));

        String? dismissedA;
        String? dismissedB;
        String? combinedPrimary;
        String? combinedSecondary;
        var statusChanged = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminDuplicatesView(
                activeRows: [older, newer],
                candidates: candidates,
                priorities: const <String, ReportPriority>{},
                onLocateOnMap: (_, _) {},
                onOpenInQueue: (_) {},
                onMarkNotDuplicateOverride: (a, b) async {
                  dismissedA = a;
                  dismissedB = b;
                },
                onCombineOverride: (p, s, _) async {
                  combinedPrimary = p.id;
                  combinedSecondary = s.id;
                },
                onRejectOverride: (_, _) async {
                  statusChanged = true;
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Duplicates & Multi-Angle Combine'), findsOneWidget);
        expect(find.text('+ New detection: Alligator crack'), findsOneWidget);
        expect(find.textContaining('Possible match'), findsOneWidget);
        expect(find.textContaining('% Match'), findsNothing);

        await tester.drag(find.byType(ListView).first, const Offset(0, -360));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Not a Duplicate (Keep Pending)').last);
        await tester.pump();
        expect(dismissedA, 'rep-older-1');
        expect(dismissedB, 'rep-newer-2');
        expect(statusChanged, isFalse);

        // Swap Primary between the two pending reports, then Combine.
        await tester.ensureVisible(find.text('Swap Primary').last);
        await tester.tap(find.text('Swap Primary').last);
        await tester.pump();
        await tester.ensureVisible(
          find.text('Combine Photos & Detections').last,
        );
        await tester.tap(find.text('Combine Photos & Detections').last);
        await tester.pump();
        expect(combinedPrimary, 'rep-newer-2');
        expect(combinedSecondary, 'rep-older-1');
      },
    );

    testWidgets(
      'Android phone layout shows side-by-side photos and Maximize Both Photos dialog',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final older = _report(
          id: 'rep-older-1',
          status: 'pending',
          defect: 'Pothole',
          lat: 14.81970,
          lng: 120.95750,
          timestamp: DateTime.utc(2026, 11, 20, 8, 0),
        );
        final newer = _report(
          id: 'rep-newer-2',
          status: 'pending',
          defect: 'Alligator crack',
          dpwhCode: 'CODE 02',
          classId: 1,
          lat: 14.81974,
          lng: 120.95751,
          timestamp: DateTime.utc(2026, 11, 20, 8, 10),
          detections: const [
            {'className': 'Alligator crack'},
            {'className': 'Pothole'},
          ],
        );

        final candidates = computeRobustDuplicateCandidates([older, newer]);
        expect(candidates, hasLength(1));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminDuplicatesView(
                activeRows: [older, newer],
                candidates: candidates,
                priorities: const <String, ReportPriority>{},
                onLocateOnMap: (_, _) {},
                onOpenInQueue: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        // Guide starts collapsed on compact mobile width, while Maximize Both Photos is immediately visible.
        expect(find.text('How it works'), findsOneWidget);
        expect(find.text('Maximize Both Photos'), findsOneWidget);
        expect(find.text('PRIMARY #${older.shortId}'), findsOneWidget);
        expect(find.text('NEWER #${newer.shortId}'), findsOneWidget);

        await tester.tap(find.text('Maximize Both Photos'));
        await tester.pumpAndSettle();

        expect(find.text('Compare Both Photos'), findsOneWidget);
        expect(
          find.textContaining('PRIMARY • #${older.shortId}'),
          findsOneWidget,
        );
        expect(
          find.textContaining('NEWER • #${newer.shortId}'),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('Switch split orientation'));
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('Close comparison'));
        await tester.pumpAndSettle();
        expect(find.text('Compare Both Photos'), findsNothing);
      },
    );
  });
}
