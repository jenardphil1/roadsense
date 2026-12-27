import 'report_status.dart';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:latlong2/latlong.dart';

import 'approval_priority.dart';
import 'barangay_forecast_panel.dart' show barangayKey;
import 'dpwh_standards.dart';
import 'image_dhash.dart';

/// Workflow statuses supported by Firestore rules for road-defect reports.
enum AdminReportStatus {
  pending('pending', 'Pending review'),
  approved('approved', 'Approved'),
  fixed('fixed', 'Fixed'),
  rejected('rejected', 'Rejected'),
  merged('merged', 'Combined'),
  deleted('deleted', 'Trash / Archived');

  final String wireValue;
  final String label;
  const AdminReportStatus(this.wireValue, this.label);

  static AdminReportStatus fromRaw(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'approved':
        return AdminReportStatus.approved;
      case 'fixed':
      case 'resolved':
      case 'closed':
        return AdminReportStatus.fixed;
      case 'rejected':
        return AdminReportStatus.rejected;
      case 'merged':
        return AdminReportStatus.merged;
      case 'deleted':
        return AdminReportStatus.deleted;
      case 'pending':
      default:
        return AdminReportStatus.pending;
    }
  }
}

/// Physical damage-magnitude severity stored on a report, explicitly separating
/// missing/unknown values from assessed severity levels.
enum AdminSeverity {
  high('high', 'High', 3),
  medium('medium', 'Medium', 2),
  low('low', 'Low', 1),
  notAssessed('not_assessed', 'Not assessed', 0);

  final String wireValue;
  final String label;
  final int rankDesc;

  const AdminSeverity(this.wireValue, this.label, this.rankDesc);

  static AdminSeverity fromRaw(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'high':
        return AdminSeverity.high;
      case 'medium':
        return AdminSeverity.medium;
      case 'low':
        return AdminSeverity.low;
      default:
        return AdminSeverity.notAssessed;
    }
  }
}

enum AdminReportSort {
  priority('Approval priority (Pending urgency)'),
  newest('Newest first'),
  oldest('Oldest first'),
  severityDesc('Severity: High to Low'),
  severityAsc('Severity: Low to High'),
  confidenceDesc('AI confidence: High to Low'),
  proximity('Closest to my location');

  final String label;
  const AdminReportSort(this.label);
}

enum AdminDatePreset {
  all('All dates'),
  last7d('Last 7 days'),
  last30d('Last 30 days'),
  last90d('Last 90 days');

  final String label;
  const AdminDatePreset(this.label);
}

/// Filter & sort state for the Admin Review Queue & synchronized map overlays.
class AdminReportFilter {
  /// Empty set means all non-deleted active reports (pending + approved + rejected).
  final Set<AdminReportStatus> statuses;
  final Set<AdminSeverity> severities;

  /// Defect class names matching [DpwhDefectClass.name], plus `'legacy'` for unclassified.
  final Set<String> defectClasses;
  final String? barangayFilterKey;
  final String? barangayDisplayLabel;
  final String? barangayCity;
  final String? street;
  final String? reporterUid;
  final String? reporterEmail;
  final String? reporterDisplayLabel;
  final String searchQuery;
  final AdminDatePreset datePreset;
  final bool onlySlaBreached;
  final AdminReportSort sort;

  const AdminReportFilter({
    this.statuses = const {AdminReportStatus.pending},
    this.severities = const {},
    this.defectClasses = const {},
    this.barangayFilterKey,
    this.barangayDisplayLabel,
    this.barangayCity,
    this.street,
    this.reporterUid,
    this.reporterEmail,
    this.reporterDisplayLabel,
    this.searchQuery = '',
    this.datePreset = AdminDatePreset.all,
    this.onlySlaBreached = false,
    this.sort = AdminReportSort.priority,
  });

  bool get hasReporterFilter =>
      (reporterUid != null && reporterUid!.trim().isNotEmpty) ||
      (reporterEmail != null && reporterEmail!.trim().isNotEmpty);

  int get activeFacetCount {
    int count = 0;
    count += severities.length;
    count += defectClasses.length;
    if (barangayFilterKey != null && barangayFilterKey!.isNotEmpty) count++;
    if (street != null) count++;
    if (hasReporterFilter) count++;
    if (datePreset != AdminDatePreset.all) count++;
    if (onlySlaBreached) count++;
    if (searchQuery.trim().isNotEmpty) count++;
    return count;
  }

  bool get hasActiveFilters => activeFacetCount > 0;

  AdminReportFilter copyWith({
    Set<AdminReportStatus>? statuses,
    Set<AdminSeverity>? severities,
    Set<String>? defectClasses,
    String? barangayFilterKey,
    String? barangayDisplayLabel,
    String? barangayCity,
    String? street,
    bool clearStreet = false,
    bool clearBarangay = false,
    String? reporterUid,
    String? reporterEmail,
    String? reporterDisplayLabel,
    bool clearReporter = false,
    String? searchQuery,
    AdminDatePreset? datePreset,
    bool? onlySlaBreached,
    AdminReportSort? sort,
  }) {
    return AdminReportFilter(
      statuses: statuses ?? this.statuses,
      severities: severities ?? this.severities,
      defectClasses: defectClasses ?? this.defectClasses,
      barangayFilterKey: clearBarangay
          ? null
          : (barangayFilterKey ?? this.barangayFilterKey),
      barangayDisplayLabel: clearBarangay
          ? null
          : (barangayDisplayLabel ?? this.barangayDisplayLabel),
      barangayCity: clearBarangay
          ? null
          : (barangayFilterKey != null ? barangayCity : this.barangayCity),
      street: clearBarangay || clearStreet || barangayFilterKey != null
          ? null
          : street ?? this.street,
      reporterUid: clearReporter ? null : (reporterUid ?? this.reporterUid),
      reporterEmail: clearReporter
          ? null
          : (reporterEmail ?? this.reporterEmail),
      reporterDisplayLabel: clearReporter
          ? null
          : (reporterDisplayLabel ?? this.reporterDisplayLabel),
      searchQuery: searchQuery ?? this.searchQuery,
      datePreset: datePreset ?? this.datePreset,
      onlySlaBreached: onlySlaBreached ?? this.onlySlaBreached,
      sort: sort ?? this.sort,
    );
  }

  AdminReportFilter clearRefinements() {
    return AdminReportFilter(statuses: statuses, sort: sort);
  }
}

/// Evidence photo + detections merged from a nearby/different-angle report.
class AdminCombinedEvidence {
  final String sourceReportId;
  final String imageUrl;
  final String defectLabel;
  final String dpwhCode;
  final int? classId;
  final List<Map<String, dynamic>> detections;
  final double? maxConfidence;
  final String reporterName;
  final String reporterUid;
  final DateTime? timestamp;
  final LatLng? location;
  final double? distanceMeters;
  final DateTime? combinedAt;
  final String combinedBy;
  final String note;

  const AdminCombinedEvidence({
    required this.sourceReportId,
    required this.imageUrl,
    required this.defectLabel,
    required this.dpwhCode,
    required this.classId,
    required this.detections,
    required this.maxConfidence,
    required this.reporterName,
    required this.reporterUid,
    required this.timestamp,
    required this.location,
    required this.distanceMeters,
    required this.combinedAt,
    required this.combinedBy,
    required this.note,
  });

  bool get hasPhoto =>
      imageUrl.startsWith('https://') || imageUrl.startsWith('http://');

  factory AdminCombinedEvidence.fromMap(Map<String, dynamic> map) {
    final lat = (map['latitude'] as num?)?.toDouble();
    final lng = (map['longitude'] as num?)?.toDouble();
    final hasCoords =
        lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
    final detections =
        (map['detections'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];
    final rawConf = (map['maxConfidence'] as num?)?.toDouble();
    final extracted = AdminReportRow.extractMaxConfidence(detections);
    final rawDist = (map['distanceMeters'] as num?)?.toDouble();

    return AdminCombinedEvidence(
      sourceReportId: (map['sourceReportId'] as String? ?? '').trim(),
      imageUrl: (map['imageUrl'] as String? ?? '').trim(),
      defectLabel: (map['defectLabel'] as String? ?? '').trim(),
      dpwhCode: (map['dpwhCode'] as String? ?? '').trim(),
      classId: (map['classId'] as num?)?.toInt(),
      detections: detections,
      maxConfidence: (rawConf != null && rawConf.isFinite)
          ? rawConf
          : extracted,
      reporterName: (map['reporterName'] as String? ?? '').trim(),
      reporterUid: (map['reporterUid'] as String? ?? '').trim(),
      timestamp: AdminReportRow.parseTimestamp(map['timestamp']),
      location: hasCoords ? LatLng(lat, lng) : null,
      distanceMeters: (rawDist != null && rawDist.isFinite) ? rawDist : null,
      combinedAt: AdminReportRow.parseTimestamp(map['combinedAt']),
      combinedBy: (map['combinedBy'] as String? ?? '').trim(),
      note: (map['note'] as String? ?? '').trim(),
    );
  }

  Map<String, dynamic> toMap() => {
    'sourceReportId': sourceReportId,
    'imageUrl': imageUrl,
    'defectLabel': defectLabel,
    'dpwhCode': dpwhCode,
    if (classId != null) 'classId': classId,
    'detections': detections,
    if (maxConfidence != null) 'maxConfidence': maxConfidence,
    'reporterName': reporterName,
    'reporterUid': reporterUid,
    if (timestamp != null) 'timestamp': timestamp!.toUtc().toIso8601String(),
    if (location != null) 'latitude': location!.latitude,
    if (location != null) 'longitude': location!.longitude,
    if (distanceMeters != null) 'distanceMeters': distanceMeters,
    if (combinedAt != null) 'combinedAt': combinedAt!.toUtc().toIso8601String(),
    if (combinedBy.isNotEmpty) 'combinedBy': combinedBy,
    if (note.isNotEmpty) 'note': note,
  };
}

/// Normalized, test-friendly admin projection of a Firestore `potholes/{id}` document.
/// Keeps reported status, physical severity, AI confidence, DPWH statutory SLA,
/// and Approval Priority strictly separated.
class AdminReportRow {
  final String id;
  final String shortId;
  final LatLng? location;
  final String imageUrl;
  final String imageDHash;
  final double? gpsAccuracyMeters;
  final DateTime? timestamp;
  final AdminReportStatus status;
  final AdminSeverity severity;
  final int potholeCount;
  final DpwhDefectClass? defectClass;
  final String defectLabel;
  final String dpwhCode;
  final String responseTime;
  final String correctiveMeasure;

  /// Maximum AI detection confidence in `[0.0, 1.0]`, or `null` if no detections were stored.
  final double? maxConfidence;
  final List<Map<String, dynamic>> detections;
  final String reporterUid;
  final String reporterName;
  final String reporterEmail;
  final String reporterPhotoUrl;
  final String address;
  final String barangay;
  final String city;
  final String province;
  final String formattedAddress;
  final String note;
  final String rejectionReason;
  final DateTime? moderatedAt;
  final String moderatedBy;
  final String previousStatus;
  final DateTime? deletedAt;
  final String deletedBy;
  final bool autoApproved;
  final Set<String> notDuplicateIds;
  final String mergedIntoId;
  final int corroborationCount;
  final List<AdminCombinedEvidence> combinedEvidence;
  final List<String> additionalDefectClasses;
  final Map<String, dynamic> rawData;

  const AdminReportRow({
    required this.id,
    required this.shortId,
    required this.location,
    required this.imageUrl,
    this.imageDHash = '',
    this.gpsAccuracyMeters,
    required this.timestamp,
    required this.status,
    required this.severity,
    required this.potholeCount,
    required this.defectClass,
    required this.defectLabel,
    required this.dpwhCode,
    required this.responseTime,
    required this.correctiveMeasure,
    required this.maxConfidence,
    required this.detections,
    required this.reporterUid,
    required this.reporterName,
    required this.reporterEmail,
    required this.reporterPhotoUrl,
    required this.address,
    required this.barangay,
    required this.city,
    required this.province,
    required this.formattedAddress,
    required this.note,
    required this.rejectionReason,
    required this.moderatedAt,
    required this.moderatedBy,
    required this.previousStatus,
    required this.deletedAt,
    required this.deletedBy,
    required this.autoApproved,
    this.notDuplicateIds = const <String>{},
    this.mergedIntoId = '',
    this.corroborationCount = 0,
    this.combinedEvidence = const <AdminCombinedEvidence>[],
    this.additionalDefectClasses = const <String>[],
    required this.rawData,
  });

  bool get hasValidCoordinates =>
      location != null &&
      location!.latitude.isFinite &&
      location!.longitude.isFinite &&
      location!.latitude >= -90 &&
      location!.latitude <= 90 &&
      location!.longitude >= -180 &&
      location!.longitude <= 180;

  bool get hasPhoto =>
      imageUrl.startsWith('https://') || imageUrl.startsWith('http://');

  String get previewUrl {
    if (hasPhoto) return imageUrl;
    final repair = RepairPhotos.fromMap(rawData);
    return repair.after.isNotEmpty ? repair.after : repair.before;
  }

  int get totalPhotoCount {
    final repair = RepairPhotos.fromMap(rawData);
    return (hasPhoto ? 1 : 0) +
        combinedEvidence.where((e) => e.hasPhoto).length +
        (repair.before.isNotEmpty && repair.before != imageUrl ? 1 : 0) +
        (repair.after.isNotEmpty ? 1 : 0);
  }

  List<String> get allDefectLabels {
    final labels = <String>[defectLabel];
    final seen = <String>{defectLabel.toLowerCase()};
    for (final extra in additionalDefectClasses) {
      final clean = extra.trim();
      if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
        labels.add(clean);
      }
    }
    return labels;
  }

  List<String> get allDistinctDetectionsLabels {
    final out = <String>[];
    final seen = <String>{};
    void addName(String raw) {
      final clean = raw.trim();
      if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
        out.add(clean);
      }
    }

    addName(defectLabel);
    for (final extra in additionalDefectClasses) {
      addName(extra);
    }
    for (final det in detections) {
      final name =
          (det['className'] ?? det['label'] ?? det['defectType'] ?? det['tag'])
              ?.toString() ??
          '';
      final cls = DpwhStandards.tryClassify(name);
      addName(cls?.name ?? name);
    }
    return out;
  }

  String get canonicalBarangayKey => barangayKey(barangay);

  String get streetName {
    for (final field in ['roadName', 'streetName']) {
      final name = rawData[field]?.toString().trim() ?? '';
      if (name.isNotEmpty) return name.replaceAll(RegExp(r'\s+'), ' ');
    }
    // Older reports sometimes stored the street only in the formatted address.
    for (final part in formattedAddress.split(',')) {
      final name = part.trim();
      if (_streetSuffix.hasMatch(name)) return name;
    }
    return '';
  }

  static final _streetSuffix = RegExp(
    r'\b(street|road|avenue|highway|boulevard|lane|drive|st|rd|ave|blvd)\.?$',
    caseSensitive: false,
  );

  String get displayLocation {
    final parts = <String>[
      if (barangay.isNotEmpty && barangay != 'Unassigned Barangay') barangay,
      if (city.isNotEmpty) city,
    ];
    if (parts.isNotEmpty) return parts.join(', ');
    if (formattedAddress.isNotEmpty) return formattedAddress;
    if (address.isNotEmpty) return address;
    if (hasValidCoordinates) {
      return '${location!.latitude.toStringAsFixed(5)}, ${location!.longitude.toStringAsFixed(5)}';
    }
    return 'Coordinates unavailable';
  }

  static DateTime? parseTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim());
    }
    return null;
  }

  static double? extractMaxConfidence(List<Map<String, dynamic>> detections) {
    double? best;
    for (final det in detections) {
      final rawConf = det['confidence'];
      if (rawConf is num) {
        final v = rawConf.toDouble();
        if (v.isFinite) {
          final normalized = v > 1.0
              ? (v / 100.0).clamp(0.0, 1.0)
              : v.clamp(0.0, 1.0);
          if (best == null || normalized > best) {
            best = normalized;
          }
        }
      }
    }
    return best;
  }

  factory AdminReportRow.fromMap(String id, Map<String, dynamic> data) {
    final lat = (data['latitude'] as num?)?.toDouble();
    final lng = (data['longitude'] as num?)?.toDouble();
    final hasCoords =
        lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
    final cls = DpwhStandards.classForReport(data);
    final rawCode = (data['primaryDpwhCode'] as String? ?? '').trim();
    final resolvedCode = rawCode.isNotEmpty
        ? rawCode
        : (cls?.code ?? 'UNCLASSIFIED');
    final fallbackInfo = rawCode.isNotEmpty
        ? DpwhStandards.getByCode(rawCode)
        : null;
    final maintenance = DpwhStandards.maintenanceForReport(
      data,
      cls ?? fallbackInfo,
    );
    final detections =
        (data['detections'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];

    final original = (data['imageUrl'] as String? ?? '').trim();
    final image = original.isNotEmpty
        ? original
        : (data['photoUrl'] as String? ?? '').trim();
    final rawAcc =
        (data['gpsAccuracyMeters'] as num?)?.toDouble() ??
        (data['gpsAccuracy'] as num?)?.toDouble();
    final notDupIds = <String>{
      for (final item in (data['notDuplicateIds'] as List?) ?? const [])
        if (item != null && item.toString().trim().isNotEmpty)
          item.toString().trim(),
    };
    final combined = <AdminCombinedEvidence>[
      for (final item in (data['combinedEvidence'] as List?) ?? const [])
        if (item is Map)
          AdminCombinedEvidence.fromMap(Map<String, dynamic>.from(item)),
    ];
    final additionalClasses = <String>[
      for (final item in (data['additionalDefectClasses'] as List?) ?? const [])
        if (item != null && item.toString().trim().isNotEmpty)
          item.toString().trim(),
    ];

    return AdminReportRow(
      id: id,
      shortId: id.length > 6
          ? id.substring(0, 6).toUpperCase()
          : id.toUpperCase(),
      location: hasCoords ? LatLng(lat, lng) : null,
      imageUrl: image,
      imageDHash: (data['imageDHash'] as String? ?? '').trim().toLowerCase(),
      gpsAccuracyMeters: (rawAcc != null && rawAcc.isFinite && rawAcc >= 0)
          ? rawAcc
          : null,
      timestamp: parseTimestamp(data['timestamp']),
      status: AdminReportStatus.fromRaw(reportStatus(data)),
      severity: AdminSeverity.fromRaw(data['overallSeverity'] as String?),
      potholeCount: ((data['potholeCount'] as num?)?.toInt() ?? 1).clamp(
        1,
        999,
      ),
      defectClass: cls,
      defectLabel: DpwhStandards.reportDefectName(data),
      dpwhCode: resolvedCode,
      responseTime: maintenance.responseTime,
      correctiveMeasure: maintenance.correctiveMeasure,
      maxConfidence: extractMaxConfidence(detections),
      detections: detections,
      reporterUid: (data['reporterUid'] as String? ?? '').trim(),
      reporterName: (data['reporterName'] as String? ?? '').trim().isNotEmpty
          ? (data['reporterName'] as String).trim()
          : 'Surveyor',
      reporterEmail: (data['reporterEmail'] as String? ?? '').trim(),
      reporterPhotoUrl: (data['reporterPhotoUrl'] as String? ?? '').trim(),
      address: (data['address'] as String? ?? '').trim(),
      barangay: (data['barangay'] as String? ?? '').trim(),
      city: (data['city'] as String? ?? '').trim(),
      province: (data['province'] as String? ?? '').trim(),
      formattedAddress: (data['formattedAddress'] as String? ?? '').trim(),
      note: (data['note'] as String? ?? '').trim(),
      rejectionReason: (data['rejectionReason'] as String? ?? '').trim(),
      moderatedAt: parseTimestamp(data['moderatedAt']),
      moderatedBy: (data['moderatedBy'] as String? ?? '').trim(),
      previousStatus: (data['previousStatus'] as String? ?? 'pending').trim(),
      deletedAt: parseTimestamp(data['deletedAt']),
      deletedBy: (data['deletedBy'] as String? ?? '').trim(),
      autoApproved: data['autoApproved'] == true,
      notDuplicateIds: notDupIds,
      mergedIntoId: (data['mergedIntoId'] as String? ?? '').trim(),
      corroborationCount: ((data['corroborationCount'] as num?)?.toInt() ?? 0)
          .clamp(0, 999),
      combinedEvidence: combined,
      additionalDefectClasses: additionalClasses,
      rawData: data,
    );
  }
}

/// Filters and deterministically sorts normalized admin report rows.
List<AdminReportRow> filterAndSortAdminRows(
  List<AdminReportRow> rows, {
  required AdminReportFilter filter,
  Map<String, ReportPriority> priorities = const {},
  LatLng? adminPosition,
  DateTime? now,
}) {
  final clockNow = now ?? DateTime.now();
  final q = filter.searchQuery.trim().toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );

  final DateTime? cutoff = switch (filter.datePreset) {
    AdminDatePreset.all => null,
    AdminDatePreset.last7d => clockNow.subtract(const Duration(days: 7)),
    AdminDatePreset.last30d => clockNow.subtract(const Duration(days: 30)),
    AdminDatePreset.last90d => clockNow.subtract(const Duration(days: 90)),
  };

  final filtered = rows.where((row) {
    if (row.status == AdminReportStatus.deleted) return false;
    if ((row.status == AdminReportStatus.merged ||
            row.status == AdminReportStatus.fixed) &&
        !filter.statuses.contains(row.status)) {
      return false;
    }
    if (filter.statuses.isNotEmpty && !filter.statuses.contains(row.status)) {
      return false;
    }
    if (filter.severities.isNotEmpty &&
        !filter.severities.contains(row.severity)) {
      return false;
    }
    if (filter.defectClasses.isNotEmpty) {
      final cls = row.defectClass;
      final isSupported = cls != null && DpwhStandards.allClasses.contains(cls);
      final matchesLegacy =
          filter.defectClasses.contains('legacy') && !isSupported;
      final matchesClass =
          cls != null && filter.defectClasses.contains(cls.name);
      if (!matchesLegacy && !matchesClass) return false;
    }
    if (filter.barangayFilterKey != null &&
        filter.barangayFilterKey!.isNotEmpty) {
      if (row.canonicalBarangayKey != filter.barangayFilterKey) {
        return false;
      }
      if (filter.barangayCity != null &&
          row.city.toLowerCase() != filter.barangayCity) {
        return false;
      }
      if (filter.street != null &&
          row.streetName.toLowerCase() != filter.street) {
        return false;
      }
    }
    if (filter.hasReporterFilter) {
      final targetUid = (filter.reporterUid ?? '').trim();
      final targetEmail = (filter.reporterEmail ?? '').trim().toLowerCase();
      final uidMatches = targetUid.isNotEmpty && row.reporterUid == targetUid;
      final emailMatches =
          targetEmail.isNotEmpty &&
          row.reporterEmail.trim().toLowerCase() == targetEmail;
      if (!uidMatches && !emailMatches) {
        return false;
      }
    }
    if (cutoff != null) {
      if (row.timestamp == null || row.timestamp!.isBefore(cutoff)) {
        return false;
      }
    }
    if (filter.onlySlaBreached) {
      final p = priorities[row.id];
      if (p == null || !p.isSlaBreached) return false;
    }
    if (q.isNotEmpty) {
      final haystack = <String>[
        row.id,
        row.shortId,
        row.reporterName,
        row.reporterEmail,
        row.address,
        row.formattedAddress,
        row.streetName,
        row.barangay,
        row.city,
        row.province,
        row.dpwhCode,
        row.defectLabel,
        row.status.label,
        row.severity.label,
        row.note,
        if (row.location != null)
          '${row.location!.latitude.toStringAsFixed(5)}, ${row.location!.longitude.toStringAsFixed(5)}',
      ].join(' ').toLowerCase();
      if (!haystack.contains(q)) return false;
    }
    return true;
  }).toList();

  filtered.sort((a, b) {
    final cmp = _compareAdminRows(
      a,
      b,
      filter.sort,
      priorities: priorities,
      adminPosition: adminPosition,
    );
    if (cmp != 0) return cmp;
    return a.id.compareTo(b.id);
  });

  return filtered;
}

int _compareAdminRows(
  AdminReportRow a,
  AdminReportRow b,
  AdminReportSort sort, {
  required Map<String, ReportPriority> priorities,
  LatLng? adminPosition,
}) {
  final aTime = a.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
  final bTime = b.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);

  switch (sort) {
    case AdminReportSort.priority:
      final aScore = priorities[a.id]?.score ?? 0.0;
      final bScore = priorities[b.id]?.score ?? 0.0;
      final cmp = bScore.compareTo(aScore);
      return cmp != 0 ? cmp : aTime.compareTo(bTime);

    case AdminReportSort.newest:
      return bTime.compareTo(aTime);

    case AdminReportSort.oldest:
      return aTime.compareTo(bTime);

    case AdminReportSort.severityDesc:
      // Always place unassessed items after assessed Low so missing data is never promoted.
      final cmp = b.severity.rankDesc.compareTo(a.severity.rankDesc);
      return cmp != 0 ? cmp : bTime.compareTo(aTime);

    case AdminReportSort.severityAsc:
      // Low (1) < Medium (2) < High (3); Not assessed (0) always stays at the end (rank 99).
      final aRank = a.severity == AdminSeverity.notAssessed
          ? 99
          : a.severity.rankDesc;
      final bRank = b.severity == AdminSeverity.notAssessed
          ? 99
          : b.severity.rankDesc;
      final cmp = aRank.compareTo(bRank);
      return cmp != 0 ? cmp : bTime.compareTo(aTime);

    case AdminReportSort.confidenceDesc:
      // Null/unavailable confidence always sorts after valid scores.
      final aConf = a.maxConfidence ?? -1.0;
      final bConf = b.maxConfidence ?? -1.0;
      final cmp = bConf.compareTo(aConf);
      return cmp != 0 ? cmp : bTime.compareTo(aTime);

    case AdminReportSort.proximity:
      if (adminPosition != null) {
        final aDist = a.hasValidCoordinates
            ? _haversineMeters(adminPosition, a.location!)
            : double.infinity;
        final bDist = b.hasValidCoordinates
            ? _haversineMeters(adminPosition, b.location!)
            : double.infinity;
        final cmp = aDist.compareTo(bDist);
        return cmp != 0 ? cmp : bTime.compareTo(aTime);
      }
      return bTime.compareTo(aTime);
  }
}

enum AdminDuplicateKind {
  combineAngleCandidate('Compare additional evidence'),
  exactOrNearDuplicate('Likely same-photo duplicate');

  final String label;
  const AdminDuplicateKind(this.label);
}

enum AdminDuplicateConfidenceBand {
  high('Stronger evidence'),
  moderate('Possible match');

  final String label;
  const AdminDuplicateConfidenceBand(this.label);
}

/// High-precision duplicate or multi-angle combine recommendation for Admin review.
class AdminDuplicateCandidate {
  final AdminReportRow primaryRow;
  final AdminReportRow candidateRow;
  final AdminDuplicateKind kind;
  final int score;
  final AdminDuplicateConfidenceBand confidenceBand;
  final double? distanceMeters;
  final double effectiveRadiusMeters;
  final int? hammingDistance;
  final int? similarityPercent;
  final bool sameDefectClass;
  final List<String> newDefectLabelsFromCandidate;
  final List<String> reasons;

  const AdminDuplicateCandidate({
    required this.primaryRow,
    required this.candidateRow,
    required this.kind,
    required this.score,
    required this.confidenceBand,
    required this.distanceMeters,
    required this.effectiveRadiusMeters,
    required this.hammingDistance,
    required this.similarityPercent,
    required this.sameDefectClass,
    required this.newDefectLabelsFromCandidate,
    required this.reasons,
  });

  String get pairKey => '${primaryRow.id}::${candidateRow.id}';

  AdminDuplicateCandidate swappedForPending() {
    if (primaryRow.status != AdminReportStatus.pending ||
        candidateRow.status != AdminReportStatus.pending) {
      return this;
    }
    final nextNewLabels = _diffDefectLabels(
      source: primaryRow,
      target: candidateRow,
    );
    return AdminDuplicateCandidate(
      primaryRow: candidateRow,
      candidateRow: primaryRow,
      kind: kind,
      score: score,
      confidenceBand: confidenceBand,
      distanceMeters: distanceMeters,
      effectiveRadiusMeters: effectiveRadiusMeters,
      hammingDistance: hammingDistance,
      similarityPercent: similarityPercent,
      sameDefectClass: sameDefectClass,
      newDefectLabelsFromCandidate: nextNewLabels,
      reasons: reasons,
    );
  }
}

List<String> _diffDefectLabels({
  required AdminReportRow source,
  required AdminReportRow target,
}) {
  final existing = target.allDistinctDetectionsLabels
      .map((e) => e.toLowerCase())
      .toSet();
  return [
    for (final label in source.allDistinctDetectionsLabels)
      if (!existing.contains(label.toLowerCase())) label,
  ];
}

String _duplicateRoadName(AdminReportRow row) {
  final name = (row.rawData['roadName'] ?? '').toString().trim();
  final alias = (row.rawData['streetName'] ?? '').toString().trim();
  return (name.isEmpty ? alias : name).toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
}

/// Ranks pending reports for manual duplicate or additional-evidence review.
/// Location and a shared defect class establish eligibility. Photo, distance,
/// and context rank eligible pairs without implying a probability.
List<AdminDuplicateCandidate> computeRobustDuplicateCandidates(
  List<AdminReportRow> allRows, {
  int minScore = 55,
  Duration maxAgeGap = const Duration(days: 45),
}) {
  final references = allRows.where((row) {
    final data = row.rawData;
    return (row.status == AdminReportStatus.approved ||
            row.status == AdminReportStatus.pending) &&
        row.hasValidCoordinates &&
        data['resolved'] != true &&
        data['isResolved'] != true &&
        data['isAccessible'] != false &&
        data['accessible'] != false;
  }).toList();
  final candidates = references.where(
    (row) => row.status == AdminReportStatus.pending,
  );
  final defectsById = {
    for (final row in references)
      row.id: {
        for (final label in row.allDistinctDetectionsLabels)
          if (DpwhStandards.tryClassify(label) case final defect?)
            defect.classId,
      },
  };
  final roadsById = {
    for (final row in references) row.id: _duplicateRoadName(row),
  };
  final hashesById = {
    for (final row in references)
      if (hasReliableDHashEntropy(row.imageDHash)) row.id: row.imageDHash,
  };

  final results = <AdminDuplicateCandidate>[];

  for (final cand in candidates) {
    final candidateDefects = defectsById[cand.id]!;
    AdminDuplicateCandidate? bestMatch;
    int bestRank = -1;

    for (final ref in references) {
      if (ref.id == cand.id) continue;
      if (cand.notDuplicateIds.contains(ref.id) ||
          ref.notDuplicateIds.contains(cand.id)) {
        continue;
      }

      // Deterministic direction between two pending reports: older = primary.
      if (ref.status == AdminReportStatus.pending) {
        final candTime =
            cand.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
        final refTime = ref.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
        final cmp = refTime.compareTo(candTime);
        if (cmp > 0 || (cmp == 0 && ref.id.compareTo(cand.id) > 0)) {
          continue;
        }
      }

      final referenceDefects = defectsById[ref.id]!;
      if (!candidateDefects.any(referenceDefects.contains)) continue;

      final distMeters = _haversineMeters(cand.location!, ref.location!);
      final candAccuracy = cand.gpsAccuracyMeters ?? 8.0;
      final refAccuracy = ref.gpsAccuracyMeters ?? 8.0;
      final effectiveRadius =
          (cand.gpsAccuracyMeters == null && ref.gpsAccuracyMeters == null)
          ? 20.0
          : (candAccuracy + refAccuracy + 6.0).clamp(12.0, 30.0);
      if (distMeters > effectiveRadius) continue;

      final timeGap = (cand.timestamp != null && ref.timestamp != null)
          ? cand.timestamp!.difference(ref.timestamp!).abs()
          : null;
      if (timeGap != null && timeGap > maxAgeGap) continue;

      final candHash = hashesById[cand.id];
      final refHash = hashesById[ref.id];
      final hamming = candHash != null && refHash != null
          ? dHashHammingDistance(candHash, refHash)
          : null;
      final simPct = hamming == null
          ? null
          : ((64 - hamming) / 64 * 100).round();
      final strongPhotoMatch = hamming != null && hamming <= 10;
      final sameDefect =
          cand.defectClass != null &&
          cand.defectClass!.classId == ref.defectClass?.classId;
      final newLabels = _diffDefectLabels(source: cand, target: ref);

      // Widen the search for imprecise GPS while giving it less weight.
      final worstAccuracy = math.max(candAccuracy, refAccuracy);
      final gpsWeight = (12.0 / math.max(12.0, worstAccuracy)).clamp(0.35, 1.0);
      final distanceWeight = (1 - distMeters / 30.0).clamp(0.0, 1.0);
      int score = (48 * distanceWeight * gpsWeight).round();
      score += sameDefect ? 22 : 18;
      final sharedNames = candidateDefects
          .where(referenceDefects.contains)
          .map((id) => DpwhStandards.getById(id)?.name)
          .whereType<String>()
          .join(', ');
      final reasons = <String>[
        if (sharedNames.isNotEmpty) 'Both report $sharedNames',
        if (newLabels.isNotEmpty) 'Adds ${newLabels.join(', ')}',
        if (worstAccuracy > 12)
          'Reported GPS accuracy ${worstAccuracy.round()} m',
      ];

      if (hamming != null) {
        if (hamming <= 6) {
          score += 35;
        } else if (strongPhotoMatch) {
          score += 25;
        } else if (hamming <= 14) {
          score += 12;
        } else if (hamming >= 26 && distMeters > 12) {
          score -= 12;
        }
        if (hamming <= 14) reasons.add('Similar photo fingerprints');
      }

      if (timeGap != null) {
        if (timeGap <= const Duration(minutes: 15) &&
            cand.reporterUid.isNotEmpty &&
            cand.reporterUid == ref.reporterUid) {
          score += 8;
          reasons.add('Same reporter, ${timeGap.inMinutes} min apart');
        } else if (timeGap <= const Duration(hours: 1)) {
          score += 4;
        } else if (timeGap <= const Duration(days: 1)) {
          score += 2;
        }
      }

      final candRoad = roadsById[cand.id]!;
      final refRoad = roadsById[ref.id]!;
      final differentRoads =
          candRoad.isNotEmpty && refRoad.isNotEmpty && candRoad != refRoad;
      if (differentRoads) {
        score -= 12;
        reasons.add('Different reported streets');
      }

      final candBrgy = cand.canonicalBarangayKey;
      final refBrgy = ref.canonicalBarangayKey;
      if (candBrgy.isNotEmpty &&
          refBrgy.isNotEmpty &&
          candBrgy != 'unassigned' &&
          refBrgy != 'unassigned' &&
          candBrgy != refBrgy &&
          distMeters > 12.0) {
        score -= 15;
      }

      final canHaveStrongerEvidence =
          strongPhotoMatch &&
          worstAccuracy <= 15 &&
          distMeters <= 15 &&
          !differentRoads;
      final clampedScore = score.clamp(0, canHaveStrongerEvidence ? 100 : 79);
      if (clampedScore < minScore) continue;

      final kind = strongPhotoMatch && newLabels.isEmpty
          ? AdminDuplicateKind.exactOrNearDuplicate
          : AdminDuplicateKind.combineAngleCandidate;
      final band = clampedScore >= 80
          ? AdminDuplicateConfidenceBand.high
          : AdminDuplicateConfidenceBand.moderate;

      final int rank =
          clampedScore * 10 +
          (ref.status == AdminReportStatus.approved ? 5 : 0);
      if (rank > bestRank) {
        bestRank = rank;
        bestMatch = AdminDuplicateCandidate(
          primaryRow: ref,
          candidateRow: cand,
          kind: kind,
          score: clampedScore,
          confidenceBand: band,
          distanceMeters: distMeters,
          effectiveRadiusMeters: effectiveRadius,
          hammingDistance: hamming,
          similarityPercent: simPct,
          sameDefectClass: sameDefect,
          newDefectLabelsFromCandidate: newLabels,
          reasons: reasons,
        );
      }
    }

    if (bestMatch != null) {
      results.add(bestMatch);
    }
  }

  results.sort((a, b) {
    final scoreCmp = b.score.compareTo(a.score);
    if (scoreCmp != 0) return scoreCmp;
    final aDist = a.distanceMeters ?? double.infinity;
    final bDist = b.distanceMeters ?? double.infinity;
    final distCmp = aDist.compareTo(bDist);
    if (distCmp != 0) return distCmp;
    return a.candidateRow.id.compareTo(b.candidateRow.id);
  });

  return results;
}

double _haversineMeters(LatLng a, LatLng b) {
  const r = 6371000.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180.0;
  final dLng = (b.longitude - a.longitude) * math.pi / 180.0;
  final la1 = a.latitude * math.pi / 180.0;
  final la2 = b.latitude * math.pi / 180.0;
  final h =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(la1) * math.cos(la2) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * r * math.atan2(math.sqrt(h), math.sqrt(math.max(0.0, 1.0 - h)));
}

class AdminPageSlice<T> {
  final List<T> items;
  final int pageIndex;
  final int pageSize;
  final int totalItems;
  final int totalPages;

  const AdminPageSlice({
    required this.items,
    required this.pageIndex,
    required this.pageSize,
    required this.totalItems,
    required this.totalPages,
  });

  int get startOrdinal => totalItems == 0 ? 0 : (pageIndex * pageSize) + 1;
  int get endOrdinal => math.min((pageIndex + 1) * pageSize, totalItems);
}

AdminPageSlice<T> paginateAdminItems<T>(
  List<T> items, {
  required int requestedPage,
  required int pageSize,
}) {
  final safeSize = pageSize < 1 ? 25 : pageSize;
  final total = items.length;
  final totalPages = math.max(1, (total / safeSize).ceil());
  final clampedPage = requestedPage.clamp(0, totalPages - 1);
  final start = clampedPage * safeSize;
  final end = math.min(start + safeSize, total);
  return AdminPageSlice<T>(
    items: start < total ? items.sublist(start, end) : <T>[],
    pageIndex: clampedPage,
    pageSize: safeSize,
    totalItems: total,
    totalPages: totalPages,
  );
}

/// Spreadsheet formula-injection safe CSV serializer and scoped report exporter.
class AdminCsvExporter {
  AdminCsvExporter._();

  static final RegExp _formulaLead = RegExp(r'^[\t\r\n ]*[=+\-@]');

  /// Neutralizes spreadsheet formula triggers (`=`, `+`, `-`, `@`, tab, CR) in
  /// string values while preserving numeric scalars such as negative GPS coords.
  static String formatCell(Object? value) {
    if (value == null) return '""';
    if (value is num) {
      if (!value.isFinite) return '""';
      return '"$value"';
    }
    if (value is bool) return '"$value"';

    var text = value.toString();
    if (_formulaLead.hasMatch(text)) {
      text = "'$text";
    } else if (text.isNotEmpty &&
        (text.startsWith('\t') || text.startsWith('\r'))) {
      text = "'$text";
    }
    final escaped = text.replaceAll('"', '""');
    return '"$escaped"';
  }

  static String encodeRows(List<List<Object?>> rows) {
    return rows.map((row) => row.map(formatCell).join(',')).join('\r\n');
  }

  static String buildReportsCsv(
    List<AdminReportRow> rows, {
    required bool includeReporterEmail,
    Map<String, ReportPriority> priorities = const {},
  }) => encodeRows(
    buildReportRows(
      rows,
      includeReporterEmail: includeReporterEmail,
      priorities: priorities,
    ),
  );

  static List<List<Object?>> buildReportRows(
    List<AdminReportRow> rows, {
    required bool includeReporterEmail,
    Map<String, ReportPriority> priorities = const {},
  }) {
    final data = <List<Object?>>[
      [
        'Report ID',
        'Status',
        'Defect Category',
        'Defect Code',
        'Max AI Confidence (%)',
        'Approval Priority Score',
        'Approval Priority Band',
        'Priority Flag',
        'Review Priority',
        'Corrective Measure',
        'Defect Count',
        'Barangay',
        'City / Municipality',
        'Province',
        'Address / Location',
        'Latitude',
        'Longitude',
        'Submitted Timestamp (ISO)',
        'Reporter Name',
        if (includeReporterEmail) 'Reporter Email',
        'Moderator Note / Rejection Reason',
      ],
    ];

    for (final r in rows) {
      final p = priorities[r.id];
      data.add([
        r.id,
        r.status.label,
        r.defectLabel,
        r.dpwhCode,
        r.maxConfidence != null
            ? (r.maxConfidence! * 100).toStringAsFixed(1)
            : 'Unavailable',
        p != null ? p.score.toStringAsFixed(1) : '',
        p?.bandLabel ?? '',
        p?.isSlaBreached ?? false,
        r.responseTime,
        r.correctiveMeasure,
        r.potholeCount,
        r.barangay,
        r.city,
        r.province,
        r.address.isNotEmpty ? r.address : r.formattedAddress,
        r.location?.latitude ?? '',
        r.location?.longitude ?? '',
        r.timestamp?.toUtc().toIso8601String() ?? '',
        r.reporterName,
        if (includeReporterEmail) r.reporterEmail,
        r.rejectionReason,
      ]);
    }

    return data;
  }
}

/// Aggregated report statistics for a single surveyor / user account.
class AdminReporterStats {
  final String uid;
  final String email;
  final String displayName;
  final int total;
  final int approved;
  final int pending;
  final int rejected;
  final DateTime? lastSubmittedAt;

  const AdminReporterStats({
    this.uid = '',
    this.email = '',
    this.displayName = '',
    this.total = 0,
    this.approved = 0,
    this.pending = 0,
    this.rejected = 0,
    this.lastSubmittedAt,
  });

  int get decidedCount => approved + rejected;

  double get approvalRate => decidedCount == 0 ? 0.0 : approved / decidedCount;
}

/// Computes per-reporter report totals, pending counts, approval rate, and
/// latest submission time from active (non-merged, non-deleted) reports.
class AdminReporterStatsIndex {
  final Map<String, AdminReporterStats> _byUid;
  final Map<String, AdminReporterStats> _byEmail;
  final List<AdminReporterStats> allReporters;

  const AdminReporterStatsIndex._(
    this._byUid,
    this._byEmail,
    this.allReporters,
  );

  factory AdminReporterStatsIndex.fromRows(List<AdminReportRow> rows) {
    final buckets = <String, _ReporterAccumulator>{};
    for (final r in rows) {
      if (r.status == AdminReportStatus.merged ||
          r.status == AdminReportStatus.deleted) {
        continue;
      }
      final uid = r.reporterUid.trim();
      final email = r.reporterEmail.trim().toLowerCase();
      final key = uid.isNotEmpty
          ? 'uid:$uid'
          : (email.isNotEmpty ? 'email:$email' : '');
      if (key.isEmpty) continue;
      final acc = buckets.putIfAbsent(
        key,
        () => _ReporterAccumulator(uid: uid, email: r.reporterEmail.trim()),
      );
      acc.add(r);
    }

    final byUid = <String, AdminReporterStats>{};
    final byEmail = <String, AdminReporterStats>{};
    final all = <AdminReporterStats>[];
    for (final acc in buckets.values) {
      final stats = acc.build();
      all.add(stats);
      if (stats.uid.isNotEmpty) {
        byUid[stats.uid] = stats;
      }
      if (stats.email.isNotEmpty) {
        byEmail[stats.email.toLowerCase()] = stats;
      }
    }
    all.sort((a, b) {
      final cmpTotal = b.total.compareTo(a.total);
      if (cmpTotal != 0) return cmpTotal;
      return b.pending.compareTo(a.pending);
    });
    return AdminReporterStatsIndex._(byUid, byEmail, all);
  }

  AdminReporterStats statsForUser({
    required String uid,
    required String email,
  }) {
    final cleanUid = uid.trim();
    if (cleanUid.isNotEmpty && _byUid.containsKey(cleanUid)) {
      return _byUid[cleanUid]!;
    }
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty && _byEmail.containsKey(cleanEmail)) {
      return _byEmail[cleanEmail]!;
    }
    return AdminReporterStats(uid: cleanUid, email: email.trim());
  }
}

class _ReporterAccumulator {
  String uid;
  String email;
  String displayName = '';
  int total = 0;
  int approved = 0;
  int pending = 0;
  int rejected = 0;
  DateTime? lastSubmittedAt;

  _ReporterAccumulator({required this.uid, required this.email});

  void add(AdminReportRow r) {
    if (uid.isEmpty && r.reporterUid.trim().isNotEmpty) {
      uid = r.reporterUid.trim();
    }
    if (email.isEmpty && r.reporterEmail.trim().isNotEmpty) {
      email = r.reporterEmail.trim();
    }
    if (r.reporterName.trim().isNotEmpty && r.reporterName != 'Anonymous') {
      displayName = r.reporterName.trim();
    } else if (displayName.isEmpty) {
      displayName = r.reporterName.trim();
    }
    total++;
    switch (r.status) {
      case AdminReportStatus.fixed:
      case AdminReportStatus.approved:
        approved++;
      case AdminReportStatus.pending:
        pending++;
      case AdminReportStatus.rejected:
        rejected++;
      case AdminReportStatus.merged:
      case AdminReportStatus.deleted:
        break;
    }
    final ts = r.timestamp;
    if (ts != null &&
        (lastSubmittedAt == null || ts.isAfter(lastSubmittedAt!))) {
      lastSubmittedAt = ts;
    }
  }

  AdminReporterStats build() => AdminReporterStats(
    uid: uid,
    email: email,
    displayName: displayName.isNotEmpty ? displayName : email,
    total: total,
    approved: approved,
    pending: pending,
    rejected: rejected,
    lastSubmittedAt: lastSubmittedAt,
  );
}

AdminReporterStatsIndex computeAdminReporterStats(List<AdminReportRow> rows) =>
    AdminReporterStatsIndex.fromRows(rows);
