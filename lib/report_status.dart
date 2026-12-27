/// Normalize current and legacy repair records without reviving archived rows.
String reportStatus(Map<String, dynamic> data) {
  final status = (data['status'] as String? ?? 'pending').trim().toLowerCase();
  if (status == 'deleted' || status == 'merged' || status == 'rejected') {
    return status;
  }
  if (status == 'fixed' ||
      status == 'resolved' ||
      status == 'closed' ||
      data['resolved'] == true ||
      data['isResolved'] == true) {
    return 'fixed';
  }
  return status;
}

/// Called inside the transaction so a stale inspector cannot undo moderation.
Map<String, dynamic> repairStatusUpdate(
  Map<String, dynamic> current, {
  required bool fixed,
  required String actor,
  required Object timestamp,
  String? beforeUrl,
  String? afterUrl,
}) {
  final from = fixed ? 'approved' : 'fixed';
  if (reportStatus(current) != from) {
    throw StateError('Report status changed. Refresh the list and try again.');
  }
  final previous = RepairPhotos.fromMap(current);
  return {
    'status': fixed ? 'fixed' : 'approved',
    'resolved': fixed,
    if (current.containsKey('isResolved')) 'isResolved': fixed,
    if (fixed) ...{
      'fixedAt': timestamp,
      'fixedBy': actor,
      'repairBeforeUrl': beforeUrl ?? '',
      'repairAfterUrl': afterUrl ?? '',
      if (previous.hasEvidence)
        'repairHistory': [
          if (current['repairHistory'] is List)
            ...(current['repairHistory'] as List),
          {
            'repairBeforeUrl': previous.before,
            'repairAfterUrl': previous.after,
            'fixedAt': current['fixedAt'],
            'fixedBy': current['fixedBy'],
          },
        ],
    } else ...{
      'reopenedAt': timestamp,
      'reopenedBy': actor,
    },
  };
}

/// The citizen's original photo stays on the report, even when a crew adds
/// its own before photo. Only HTTPS media links are persisted for display.
class RepairPhotos {
  const RepairPhotos({this.before = '', this.after = ''});
  final String before;
  final String after;

  static String _url(Object? value) {
    if (value is! String) return '';
    final uri = Uri.tryParse(value.trim());
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? value.trim()
        : '';
  }

  factory RepairPhotos.fromMap(Map<String, dynamic> data) {
    final after = _url(data['repairAfterUrl']);
    var before = _url(data['repairBeforeUrl']);
    if (before.isEmpty && after.isNotEmpty) {
      before = _url(data['imageUrl']);
      if (before.isEmpty) before = _url(data['photoUrl']);
    }
    return RepairPhotos(before: before, after: after);
  }

  bool get hasEvidence => before.isNotEmpty || after.isNotEmpty;
}
