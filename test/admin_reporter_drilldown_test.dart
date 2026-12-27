import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:my_flutter_app/admin_report_query.dart';
import 'package:my_flutter_app/admin_users_settings_view.dart';
import 'package:my_flutter_app/approval_priority.dart';
import 'package:my_flutter_app/dpwh_standards.dart';

AdminReportRow _row({
  required String id,
  required String status,
  String reporterUid = '',
  String reporterEmail = '',
  String reporterName = 'Surveyor',
  DateTime? timestamp,
}) {
  return AdminReportRow(
    id: id,
    shortId: id,
    location: const LatLng(14.82, 120.96),
    imageUrl: '',
    timestamp: timestamp ?? DateTime.utc(2026, 11, 20, 8),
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
    reporterUid: reporterUid,
    reporterName: reporterName,
    reporterEmail: reporterEmail,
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
    previousStatus: '',
    deletedAt: null,
    deletedBy: '',
    autoApproved: false,
    rawData: const {},
  );
}

void main() {
  group('Reporter filter & stats aggregation', () {
    test('filters by reporterUid or reporterEmail and clears cleanly', () {
      final rows = [
        _row(
          id: 'r1',
          status: 'approved',
          reporterUid: 'u1',
          reporterEmail: 'ana@roadsense.ph',
          reporterName: 'Ana',
        ),
        _row(
          id: 'r2',
          status: 'pending',
          reporterUid: 'u1',
          reporterEmail: 'ana@roadsense.ph',
          reporterName: 'Ana',
        ),
        _row(
          id: 'r3',
          status: 'approved',
          reporterUid: 'u2',
          reporterEmail: 'ben@roadsense.ph',
          reporterName: 'Ben',
        ),
      ];

      final byAna = filterAndSortAdminRows(
        rows,
        filter: const AdminReportFilter(
          statuses: {},
          reporterUid: 'u1',
          reporterEmail: 'ana@roadsense.ph',
          reporterDisplayLabel: 'Ana',
        ),
      );
      expect(byAna.map((r) => r.id).toList(), ['r1', 'r2']);

      final byBenEmailOnly = filterAndSortAdminRows(
        rows,
        filter: const AdminReportFilter(
          statuses: {},
          reporterEmail: 'BEN@ROADSENSE.PH',
        ),
      );
      expect(byBenEmailOnly.map((r) => r.id).toList(), ['r3']);

      final cleared = const AdminReportFilter(
        statuses: {},
        reporterUid: 'u1',
        reporterEmail: 'ana@roadsense.ph',
        reporterDisplayLabel: 'Ana',
      ).copyWith(clearReporter: true);
      expect(cleared.hasReporterFilter, isFalse);
      expect(
        filterAndSortAdminRows(rows, filter: cleared).length,
        3,
      );
    });

    test('computes per-reporter totals, pending counts, and approval rate', () {
      final rows = [
        _row(
          id: 'r1',
          status: 'approved',
          reporterUid: 'u1',
          reporterEmail: 'ana@roadsense.ph',
          reporterName: 'Ana Reyes',
        ),
        _row(
          id: 'r2',
          status: 'pending',
          reporterUid: 'u1',
          reporterEmail: 'ana@roadsense.ph',
          reporterName: 'Ana Reyes',
        ),
        _row(
          id: 'r3',
          status: 'rejected',
          reporterUid: 'u1',
          reporterEmail: 'ana@roadsense.ph',
          reporterName: 'Ana Reyes',
        ),
        _row(
          id: 'r4',
          status: 'approved',
          reporterUid: 'u2',
          reporterEmail: 'ben@roadsense.ph',
          reporterName: 'Ben Cruz',
        ),
      ];

      final idx = computeAdminReporterStats(rows);
      final ana = idx.statsForUser(uid: 'u1', email: 'ana@roadsense.ph');
      expect(ana.total, 3);
      expect(ana.approved, 1);
      expect(ana.pending, 1);
      expect(ana.rejected, 1);
      expect(ana.approvalRate, closeTo(0.5, 0.001));
    });
  });

  group('AdminUsersSettingsView clickable drill-down', () {
    testWidgets(
      'Super Admin clicking username/email, pending badge, or map icon triggers navigation',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final rows = [
          _row(
            id: 'a1',
            status: 'pending',
            reporterUid: 'u-ana',
            reporterEmail: 'ana@roadsense.ph',
            reporterName: 'Ana Reyes',
          ),
          _row(
            id: 'a2',
            status: 'approved',
            reporterUid: 'u-ana',
            reporterEmail: 'ana@roadsense.ph',
            reporterName: 'Ana Reyes',
          ),
        ];

        ({String uid, String email, String displayName, bool onlyPending})?
        reportsNav;
        ({String uid, String email, String displayName})? mapNav;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminUsersSettingsView(
                activeRows: rows,
                priorities: const <String, ReportPriority>{},
                isSuperAdmin: true,
                currentUid: 'admin-self',
                usersOverrideForTest: const [
                  {
                    'uid': 'u-ana',
                    'displayName': 'Ana Reyes',
                    'email': 'ana@roadsense.ph',
                    'role': 'user',
                  },
                ],
                onViewUserReports: ({
                  required String uid,
                  required String email,
                  required String displayName,
                  bool onlyPending = false,
                }) {
                  reportsNav = (
                    uid: uid,
                    email: email,
                    displayName: displayName,
                    onlyPending: onlyPending,
                  );
                },
                onViewUserOnMap: ({
                  required String uid,
                  required String email,
                  required String displayName,
                }) {
                  mapNav = (uid: uid, email: email, displayName: displayName);
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Ana Reyes'), findsOneWidget);
        expect(find.text('2 reports'), findsOneWidget);
        expect(find.text('1 pending'), findsOneWidget);

        await tester.ensureVisible(find.text('ana@roadsense.ph'));
        await tester.tap(find.text('ana@roadsense.ph'));
        await tester.pump();
        expect(reportsNav?.uid, 'u-ana');
        expect(reportsNav?.onlyPending, isFalse);

        await tester.ensureVisible(find.text('1 pending'));
        await tester.tap(find.text('1 pending'));
        await tester.pump();
        expect(reportsNav?.uid, 'u-ana');
        expect(reportsNav?.onlyPending, isTrue);

        await tester.ensureVisible(find.byTooltip('View user reports on map'));
        await tester.tap(find.byTooltip('View user reports on map'));
        await tester.pump();
        expect(mapNav?.uid, 'u-ana');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Standard Admin sees Top Reporters directory with clickable reporter rows',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final rows = [
          _row(
            id: 'b1',
            status: 'approved',
            reporterUid: 'u-ben',
            reporterEmail: 'ben@roadsense.ph',
            reporterName: 'Ben Cruz',
          ),
        ];

        String? openedUid;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminUsersSettingsView(
                activeRows: rows,
                priorities: const <String, ReportPriority>{},
                isSuperAdmin: false,
                currentUid: 'std-admin',
                onViewUserReports: ({
                  required String uid,
                  required String email,
                  required String displayName,
                  bool onlyPending = false,
                }) {
                  openedUid = uid;
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Active Submitters & Reports'), findsOneWidget);
        await tester.tap(find.text('Ben Cruz'));
        await tester.pump();
        expect(openedUid, 'u-ben');
      },
    );
  });
}
