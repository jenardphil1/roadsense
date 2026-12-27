import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_flutter_app/report_approval_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);
  late ReportApprovalNotifications observer;
  final notices = <List<String>>[];
  Future<void> feed(
    Map<String, String> statuses, {
    String uid = 'jen',
    bool cached = false,
    bool active = true,
  }) => observer.observe(
    uid: uid,
    fromCache: cached,
    isCurrent: () => active,
    onApproved: notices.add,
    reports: {
      for (final e in statuses.entries)
        e.key: {
          'reporterUid': e.key == 'other' ? 'someone' : uid,
          'status': e.value,
        },
    },
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    notices.clear();
    observer = ReportApprovalNotifications();
  });

  test(
    'Only new approvals of my reports notify, including a fast server response',
    () async {
      await feed({'old': 'approved', 'other': 'pending', 'done': 'fixed'});
      expect(notices, isEmpty);
      final queued = feed({
        'a': 'pending',
        'b': 'pending',
        'other': 'pending',
        'done': 'fixed',
      });
      final approved = feed({
        'a': 'approved',
        'b': 'approved',
        'other': 'approved',
        'done': 'approved',
      });
      await Future.wait([queued, approved]);
      await feed({'a': 'approved', 'b': 'approved'});
      expect(notices, [
        ['a', 'b'],
      ]);
      expect(approvalMessage(notices.first), contains('2 of your'));
    },
  );

  test(
    'Pending approval survives restart and incomplete cached snapshots',
    () async {
      await feed({'road': 'pending'});
      observer = ReportApprovalNotifications();
      await feed({}, cached: true);
      await feed({'road': 'approved'});
      observer = ReportApprovalNotifications();
      await feed({'road': 'approved'});
      expect(notices, [
        ['road'],
      ]);
    },
  );

  test(
    'Account switches, deletes, denied decisions and reopened repairs are isolated',
    () async {
      await feed({'a': 'pending', 'b': 'pending', 'c': 'pending'});
      await feed({'a': 'approved'}, uid: 'anotherUser');
      await feed({'a': 'approved'}, active: false);
      await feed({'a': 'pending', 'b': 'deleted', 'c': 'fixed'});
      await feed({'a': 'rejected', 'b': 'approved', 'c': 'approved'});
      expect(notices, isEmpty);
      await feed({'a': 'approved'});
      expect(notices, [
        ['a'],
      ]);
    },
  );

  testWidgets('Notification opens the citizen reports page', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => ScaffoldMessenger.of(ctx).showSnackBar(
                approvalSnackBar([
                  '12345678901234',
                ], onView: () => opened = true),
              ),
              child: const Text('test'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('test'));
    await tester.pumpAndSettle();
    expect(find.text('Your report #12345678 was approved.'), findsOneWidget);
    await tester.tap(find.text('View reports'));
    expect(opened, isTrue);
  });
}
