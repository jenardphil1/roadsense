import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'report_status.dart';

/// Observes the existing signed-in reporter query. Remember reports waiting
/// for a decision across app restarts, without replaying old approvals.
class ReportApprovalNotifications {
  Future<void> _tail = Future.value();
  String? _uid;
  Set<String> _waiting = {};

  Future<void> observe({
    required String uid,
    required Map<String, Map<String, dynamic>> reports,
    required void Function(List<String>) onApproved,
    required bool Function() isCurrent,
    bool fromCache = false,
  }) {
    // Take a snapshot before awaiting preferences. Firestore can publish a
    // local pending write and its server decision in quick succession.
    final statuses = {
      for (final entry in reports.entries)
        if (entry.value['reporterUid'] == uid)
          entry.key: reportStatus(entry.value),
    };
    return _tail = _tail
        .then((_) async {
          if (uid.isEmpty || !isCurrent()) return;
          final key = 'roadsense_pending_approvals_v1_$uid';
          SharedPreferences? prefs;
          try {
            prefs = await SharedPreferences.getInstance();
          } catch (_) {
            // In-session alerts still work when local storage is unavailable.
          }
          if (!isCurrent()) return;
          if (_uid != uid) {
            _uid = uid;
            _waiting = prefs?.getStringList(key)?.toSet() ?? {};
          }
          final approved = <String>[];
          final next = fromCache ? {..._waiting} : <String>{};
          for (final entry in statuses.entries) {
            final id = entry.key;
            if (entry.value == 'pending' || entry.value == 'rejected') {
              next.add(id);
            } else {
              next.remove(id);
              if (entry.value == 'approved' && _waiting.contains(id)) {
                approved.add(id);
              }
            }
          }
          if (_waiting.length == next.length && _waiting.containsAll(next)) {
            return;
          }
          _waiting = next;
          if (approved.isNotEmpty && isCurrent()) onApproved(approved);
          await prefs?.setStringList(key, next.toList());
        })
        .catchError((Object error) {
          debugPrint(
            'Could not update local approval alerts: ${error.runtimeType}',
          );
        });
  }
}

String approvalMessage(List<String> ids) {
  if (ids.length > 1) {
    return '${ids.length} of your road reports were approved.';
  }
  final id = ids.single;
  return 'Your report #${id.length > 8 ? id.substring(0, 8) : id} was approved.';
}

SnackBar approvalSnackBar(List<String> ids, {required VoidCallback onView}) =>
    SnackBar(
      content: Text(approvalMessage(ids)),
      duration: const Duration(seconds: 7),
      action: SnackBarAction(label: 'View reports', onPressed: onView),
    );
