import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_flutter_app/admin_report_query.dart';
import 'package:my_flutter_app/admin_review_queue_view.dart';
import 'package:my_flutter_app/cloud_service.dart';
import 'package:my_flutter_app/report_repair_button.dart';
import 'package:my_flutter_app/report_status.dart';
import 'package:my_flutter_app/web_design.dart';
import 'package:my_flutter_app/web_map_side_panel.dart';
import 'package:my_flutter_app/web_report_query.dart';

import 'test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);
  final report = <String, dynamic>{
    'status': 'approved',
    'primaryDefect': 'Pothole',
    'primaryClassId': 0,
    'latitude': 14.81,
    'longitude': 120.96,
    'roadName': 'Rizal Street',
    'barangay': 'Poblacion',
    'city': 'Santa Maria',
    'reporterUid': 'surveyor',
  };

  Map<String, dynamic> transition(Map<String, dynamic> data, bool fixed) =>
      repairStatusUpdate(data, fixed: fixed, actor: 'moderator', timestamp: 42);
  final fixed = {...report, ...transition(report, true)};

  test(
    'fix and reopen retain evidence, update history and stop route alerts',
    () {
      bool eligible(Map<String, dynamic> data) =>
          CloudService.isEligibleCorridorReportData(
            data,
            minLon: 120,
            maxLon: 121,
          );
      expect(eligible(report), isTrue);
      expect(eligible(fixed), isFalse);
      expect(fixed['fixedBy'], 'moderator');
      expect(fixed['fixedAt'], 42);
      expect(fixed['roadName'], report['roadName']);
      final reopened = {...fixed, ...transition(fixed, false)};
      expect(eligible(reopened), isTrue);
      expect(reopened['reopenedBy'], 'moderator');
      expect(reopened['status'], 'approved');
      expect(reopened['reporterUid'], 'surveyor');
      expect(reopened['fixedAt'], 42);
    },
  );

  test('only live reports can be fixed and only repairs can reopen', () {
    for (final status in ['deleted', 'rejected', 'pending', 'merged']) {
      for (final fixed in [true, false]) {
        expect(() => transition({'status': status}, fixed), throwsStateError);
      }
    }
    expect(() => transition(fixed, true), throwsStateError);
    expect(() => transition(report, false), throwsStateError);
    expect(reportStatus({...fixed, 'status': 'deleted'}), 'deleted');
    for (final old in [
      {'status': 'resolved'},
      {'status': 'closed'},
      {'isResolved': true},
      {'resolved': true},
    ]) {
      final previous = {...report, ...old};
      expect(
        AdminReportRow.fromMap('r', previous).status,
        AdminReportStatus.fixed,
      );
      expect(
        reportStatus({...previous, ...transition(previous, false)}),
        'approved',
      );
    }
  });

  final rows = [
    AdminReportRow.fromMap('open', report),
    AdminReportRow.fromMap('done', fixed),
  ];
  test('fixed filter composes with street and stays out of active queue', () {
    List<String> ids(Set<AdminReportStatus> statuses) => filterAndSortAdminRows(
      rows,
      filter: AdminReportFilter(statuses: statuses, street: 'rizal street'),
    ).map((r) => r.id).toList();
    expect(ids({AdminReportStatus.fixed}), ['done']);
    expect(ids({}), ['open']);
    expect(ids({AdminReportStatus.approved}), ['open']);
  });

  for (final size in [const Size(375, 812), const Size(1366, 820)]) {
    testWidgets('review queue provides repair and reopen actions at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var filter = const AdminReportFilter(
        statuses: {AdminReportStatus.approved},
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: WebDesign.buildTheme(isDark: size.width < 500),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return AdminReviewQueueView(
                  activeRows: rows,
                  priorities: const {},
                  filter: filter,
                  onFilterChanged: (next) => setState(() => filter = next),
                  selectedReportId: null,
                  onSelectReportId: (_) {},
                  isSuperAdmin: false,
                  adminPosition: null,
                  isFetchingAdminPosition: false,
                  onRequestAdminPosition: () {},
                  onLocateOnMap: (_, _) {},
                  onSoftDelete: (_) async {},
                  onBulkSoftDelete: (_) async => 0,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mark as fixed'), findsOneWidget);
      await tester.ensureVisible(find.text('Fixed (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fixed (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Reopen'), findsOneWidget);
      expect(find.text('Mark as fixed'), findsNothing);
      if (size.width > 1000) {
        await tester.tap(find.text('Export Excel (1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Current filters (1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('All active reports (1)').last);
        await tester.pumpAndSettle();
        expect(find.text('Download Excel (1)'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('confirming a repair saves once and cancelling writes nothing', (
    tester,
  ) async {
    final saves = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ReportRepairButton(
              reportId: 'example',
              fixed: false,
              save: (id, {required fixed, beforePhoto, afterPhoto}) async =>
                  saves.add('$id:$fixed'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Mark as fixed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(saves, isEmpty);
    await tester.tap(find.text('Mark as fixed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm repair'));
    await tester.pumpAndSettle();
    expect(saves, ['example:true']);
  });

  testWidgets('map status filter includes repairs for read-only browsing', (
    tester,
  ) async {
    var filter = const WebReportFilter();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WebMapFilterControls(
              filter: filter,
              onChanged: (next) => filter = next,
              onOpenBarangayPicker: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Fixed'));
    expect(filter.statuses, {'fixed'});
    expect(find.text('Mark as fixed'), findsNothing);
  });
  test('Original and legacy photos fill the before slot only once', () {
    const before = 'https://example.test/road.jpg';
    const after = 'https://example.test/repaired.jpg';
    for (final original in [
      {'imageUrl': before},
      {'imageUrl': '', 'photoUrl': before},
    ]) {
      final row = {...fixed, ...original, 'repairAfterUrl': after};
      final photos = RepairPhotos.fromMap(row);
      expect(photos.before, before);
      expect(photos.after, after);
      final report = AdminReportRow.fromMap('report', row);
      expect(report.previewUrl, before);
      expect(report.totalPhotoCount, 2);
    }
    final onlyAfter = AdminReportRow.fromMap('report', {
      ...fixed,
      'repairAfterUrl': after,
    });
    expect(onlyAfter.previewUrl, after);
    expect(onlyAfter.totalPhotoCount, 1);
    expect(RepairPhotos.fromMap({'imageUrl': before}).hasEvidence, isFalse);
  });

  test(
    'Retry only uploads failed or replaced photos for the same admin and report',
    () async {
      final uploads = RepairUploads();
      final before = Uint8List.fromList([1]);
      final after = Uint8List.fromList([2]);
      int sent = 0;
      Future<String> save(
        String stage,
        Uint8List bytes, {
        bool fail = false,
        String actor = 'admin',
        String reportId = 'report',
      }) => uploads.upload(
        actor: actor,
        reportId: reportId,
        stage: stage,
        bytes: bytes,
        send: () async {
          sent++;
          if (fail) throw StateError('Offline');
          return 'https://example.test/$sent.jpg';
        },
      );
      final first = await save('before', before);
      await expectLater(save('after', after, fail: true), throwsStateError);
      expect(await save('before', before), first);
      final last = await save('after', after);
      expect(await save('after', after), last);
      expect(sent, 3);
      expect(await save('after', Uint8List(3)), isNot(last));
      expect(await save('before', before, actor: 'otherAdmin'), isNot(first));
      expect(
        await save(
          'before',
          before,
          actor: 'otherAdmin',
          reportId: 'otherReport',
        ),
        isNot(first),
      );
      expect(sent, 6);
    },
  );

  test(
    'Repair photos stay separate from the original on reopening and subsequent repairs',
    () {
      const original = 'https://example.test/citizen.jpg';
      const before = 'https://example.test/crew-before.jpg';
      const after = 'https://example.test/crew-after.jpg';
      final row = {...report, 'imageUrl': original};
      final result = {
        ...row,
        ...repairStatusUpdate(
          row,
          fixed: true,
          actor: 'admin',
          timestamp: 12,
          beforeUrl: before,
          afterUrl: after,
        ),
      };
      final inspector = AdminReportRow.fromMap('example', result);
      expect(inspector.imageUrl, original);
      expect(inspector.totalPhotoCount, 3);
      final reopened = {...result, ...transition(result, false)};
      expect(RepairPhotos.fromMap(reopened).after, after);
      final fixedAgain = {...reopened, ...transition(reopened, true)};
      expect(RepairPhotos.fromMap(fixedAgain).after, isEmpty);
      expect(fixedAgain['imageUrl'], original);
      expect(
        (fixedAgain['repairHistory'] as List).single['repairBeforeUrl'],
        before,
      );
      expect(
        (fixedAgain['repairHistory'] as List).single['repairAfterUrl'],
        after,
      );
    },
  );

  for (final size in [const Size(375, 680), const Size(1280, 750)]) {
    testWidgets(
      'Repair evidence selection, failure, retry and confirmation at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final photos = [
          for (int i = 1; i <= 2; i++)
            img.encodePng(img.Image(width: i, height: 2)),
        ];
        int picks = 0, attempts = 0;
        final submitted = <Object?>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: ReportRepairButton(
                  reportId: 'test-report',
                  fixed: false,
                  pickPhoto: () async => photos[picks++],
                  save: (id, {required fixed, beforePhoto, afterPhoto}) async {
                    if (++attempts == 1) throw Exception('offline');
                    submitted.addAll([id, fixed, beforePhoto, afterPhoto]);
                  },
                ),
              ),
            ),
          ),
        );
        Future<void> tap(String text) async {
          await tester.ensureVisible(find.text(text));
          await tester.pumpAndSettle();
          await tester.tap(find.text(text));
          await tester.pumpAndSettle();
        }

        await tap('Mark as fixed');
        await tap('Add before photo');
        await tap('Add after photo');
        expect(submitted, isEmpty);
        expect(find.text('Change after photo'), findsOneWidget);
        await tap('Confirm repair');
        expect(find.textContaining('Could not save'), findsOneWidget);
        expect(submitted, isEmpty);
        await tap('Confirm repair');
        expect(submitted, ['test-report', true, ...photos]);
        expect(attempts, 2);
        expect(picks, 2);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
