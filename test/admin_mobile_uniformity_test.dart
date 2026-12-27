import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xml/xml.dart';

import 'package:my_flutter_app/admin_barangay_insights_view.dart';
import 'package:my_flutter_app/admin_duplicates_view.dart';
import 'package:my_flutter_app/admin_excel_export.dart';
import 'package:my_flutter_app/admin_export_street.dart';
import 'package:my_flutter_app/admin_forecast_metrics.dart';
import 'package:my_flutter_app/admin_map_view.dart';
import 'package:my_flutter_app/admin_overview_view.dart';
import 'package:my_flutter_app/admin_report_query.dart';
import 'package:my_flutter_app/admin_review_queue_view.dart';
import 'package:my_flutter_app/admin_trash_view.dart';
import 'package:my_flutter_app/admin_users_settings_view.dart';
import 'package:my_flutter_app/approval_priority.dart';
import 'package:my_flutter_app/dpwh_standards.dart';

AdminReportRow _row(
  String id, {
  String status = 'pending',
  String? street,
  String imageUrl = '',
}) {
  return AdminReportRow(
    id: id,
    shortId: id.toUpperCase(),
    location: const LatLng(14.8197, 120.9575),
    imageUrl: imageUrl,
    timestamp: DateTime.utc(2026, 11, 20, 8),
    status: AdminReportStatus.fromRaw(status),
    severity: AdminSeverity.medium,
    potholeCount: 1,
    defectClass: DpwhStandards.pothole,
    defectLabel: 'Pothole',
    dpwhCode: 'CODE 01',
    responseTime: '3 working days',
    correctiveMeasure: 'Patch',
    maxConfidence: 0.85,
    detections: const [],
    reporterUid: 'u1',
    reporterName: 'Ana Reyes',
    reporterEmail: 'ana@roadsense.ph',
    reporterPhotoUrl: '',
    address: 'Poblacion, Santa Maria',
    barangay: 'Poblacion',
    city: 'Santa Maria',
    province: 'Bulacan',
    formattedAddress: 'Poblacion, Santa Maria, Bulacan',
    note: '',
    rejectionReason: '',
    moderatedAt: null,
    moderatedBy: '',
    previousStatus: 'pending',
    deletedAt: status == 'deleted' ? DateTime.utc(2026, 11, 21) : null,
    deletedBy: status == 'deleted' ? 'admin@roadsense.ph' : '',
    autoApproved: false,
    rawData: {'roadName': ?street},
  );
}

void main() {
  final activeRows = [
    _row('r1', status: 'pending'),
    _row('r2', status: 'approved'),
    _row('r3', status: 'rejected'),
  ];
  final trashedRows = [_row('t1', status: 'deleted')];
  const priorities = <String, ReportPriority>{};
  final insights = computeAdminBarangayInsights(activeRows);

  testWidgets(
    'Excel embeds a thumbnail on its report row and keeps missing photos filterable',
    (tester) async {
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAECAIAAAA8r+mnAAAAFElEQVR4nGN0L85kwAaYsIqSJQEAcTgBK3xDDZYAAAAASUVORK5CYII=',
      );
      await tester.runAsync(() async {
        final export = await http.runWithClient(
          () => prepareAdminWorkbook(
            [
              _row('no-photo'),
              _row('valid', imageUrl: 'https://example.test/valid'),
              _row('missing', imageUrl: 'https://example.test/missing'),
            ],
            includeReporterEmail: false,
            priorities: const {},
          ),
          () => MockClient(
            (request) async => request.url.path == '/valid'
                ? http.Response.bytes(png, 200)
                : http.Response('', 404),
          ),
        );
        expect(export.unavailable, 1);
        final zip = ZipDecoder().decodeBytes(export.bytes);
        XmlDocument part(String name) => XmlDocument.parse(
          utf8.decode(zip.findFile(name)!.content as List<int>),
        );
        expect(zip.findFile('xl/media/photo2.png'), isNotNull);
        final drawing = part('xl/drawings/drawing1.xml');
        expect(
          drawing
              .findAllElements('xdr:from')
              .single
              .getElement('xdr:row')!
              .innerText,
          '2',
        );
        final sheet = part('xl/worksheets/sheet1.xml');
        expect(
          sheet.findAllElements('autoFilter').single.getAttribute('ref'),
          'A1:V4',
        );
        expect(sheet.findAllElements('drawing'), hasLength(1));
      });
    },
  );

  test(
    'street export includes case variants and supports unrecorded streets',
    () async {
      final reports = [
        _row('r1', street: 'Rizal Street'),
        _row('r2', street: 'RIZAL STREET'),
        _row('r3', street: 'Mabini Road'),
        _row('r4'),
      ];
      expect(reportsOnStreet(reports, null), reports);
      expect(reportsOnStreet(reports, '').single.id, 'r4');
      final selected = reportsOnStreet(reports, 'rizal street');
      expect(selected.map((r) => r.id), ['r1', 'r2']);
      final export = await prepareAdminWorkbook(
        selected,
        includeReporterEmail: false,
        priorities: const {},
      );
      final data = Excel.decodeBytes(export.bytes).tables['Reports']!.rows;
      expect(
        data.first.map((c) => c?.value.toString()),
        containsAll(['Street', 'Photo']),
      );
      expect(
        data[1].map((c) => c?.value.toString()),
        containsAll(['Rizal Street', 'No photo']),
      );
      expect(data.length, 3);
    },
  );

  test('Excel export preserves typed cells and scoped email privacy', () {
    for (final includeEmail in [false, true]) {
      final rows = AdminCsvExporter.buildReportRows([
        activeRows.first,
      ], includeReporterEmail: includeEmail);
      rows[1][0] = '=1+1';
      final workbook = Excel.decodeBytes(buildAdminReportsWorkbook(rows));
      final sheet = workbook.tables['Reports']!;
      final header = sheet.rows.first.map((cell) => cell?.value.toString());
      expect(header.contains('Reporter Email'), includeEmail);
      expect(sheet.rows[1][0]?.value, TextCellValue('=1+1'));
      expect(sheet.rows[1][10]?.value, IntCellValue(1));
      expect(sheet.rows[1][15]?.value, isA<DoubleCellValue>());
    }
  });

  void configurePhoneViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  for (final size in [const Size(390, 844), const Size(700, 280)]) {
    testWidgets('Admin pages render without overflow at $size', (tester) async {
      configurePhoneViewport(tester, size);

      // 1. Overview
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminOverviewView(
              activeRows: activeRows,
              trashedRows: trashedRows,
              priorities: priorities,
              barangayInsights: insights,
              isAutoAccept: false,
              snapshotLoadedAt: DateTime(2026, 11, 25, 6, 45),
              onNavigateQueuePending: () {},
              onNavigateQueueSlaBreached: () {},
              onNavigateQueueApproved: () {},
              onNavigateQueueRejected: () {},
              onNavigateQueueHighSeverity: () {},
              onFilterByDefectClass: (_) {},
              onNavigateBarangayInsights: () {},
              onNavigateSettings: () {},
              onInspectHotspot: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Road Hazard Dashboard'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Review Queue
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminReviewQueueView(
              activeRows: activeRows,
              priorities: priorities,
              filter: const AdminReportFilter(statuses: {}),
              onFilterChanged: (_) {},
              selectedReportId: null,
              onSelectReportId: (_) {},
              isSuperAdmin: true,
              adminPosition: null,
              isFetchingAdminPosition: false,
              onRequestAdminPosition: () {},
              onLocateOnMap: (_, _) {},
              onSoftDelete: (_) async {},
              onBulkSoftDelete: (_) async => 0,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Export Excel (3)'), findsOneWidget);
      if (size.height < 480) {
        expect(find.text('Sort order'), findsNothing);
        await tester.tap(find.text('Filters'));
        await tester.pump();
        expect(find.text('Sort order'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);

      // 3. Duplicates
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminDuplicatesView(
              activeRows: activeRows,
              candidates: [
                AdminDuplicateCandidate(
                  primaryRow: activeRows[1],
                  candidateRow: activeRows[0],
                  kind: AdminDuplicateKind.combineAngleCandidate,
                  score: 75,
                  confidenceBand: AdminDuplicateConfidenceBand.moderate,
                  distanceMeters: 3,
                  effectiveRadiusMeters: 25,
                  hammingDistance: null,
                  similarityPercent: null,
                  sameDefectClass: true,
                  newDefectLabelsFromCandidate: const [],
                  reasons: const ['Same defect class'],
                ),
              ],
              priorities: priorities,
              onLocateOnMap: (_, _) {},
              onOpenInQueue: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Duplicates & Multi-Angle Combine'), findsOneWidget);
      final primary = find.text('EXISTING LIVE HAZARD (KEEP)');
      final candidate = find.text('CANDIDATE REPORT');
      await tester.scrollUntilVisible(
        candidate,
        120,
        scrollable: find
            .byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            )
            .first,
      );
      if (size.width > size.height) {
        expect(tester.getTopLeft(primary).dy, tester.getTopLeft(candidate).dy);
        expect(
          tester.getTopLeft(candidate).dx,
          greaterThan(tester.getTopLeft(primary).dx),
        );
      }
      expect(tester.takeException(), isNull);

      // 4. Barangay Insights
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminBarangayInsightsView(
              insights: insights,
              isGeocoding: false,
              geocodedDone: 0,
              geocodedTotal: 0,
              onStartGeocodeBackfill: () {},
              onStopGeocodeBackfill: () {},
              onViewReportsInBarangay: (_) {},
              onFocusBarangayOnMap: (_, _, _) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Barangay & LGU Comparison'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 5. Trash
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminTrashView(trashedRows: trashedRows)),
        ),
      );
      await tester.pump();
      expect(find.text('Restore'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 6. Users & Settings
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminUsersSettingsView(
              activeRows: activeRows,
              priorities: priorities,
              isSuperAdmin: false,
              currentUid: 'admin-1',
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Active Submitters & Reports'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminMapView(
              activeRows: activeRows,
              priorities: priorities,
              filter: const AdminReportFilter(statuses: {}),
              onFilterChanged: (_) {},
              selectedReportId: null,
              onSelectReportId: (_) {},
              requestedFocusLocation: null,
              focusRequestNonce: 0,
              onSoftDelete: (_) async {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byTooltip('Zoom in'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
