import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'admin_report_inspector.dart' show showAdminFullScreenPhoto;
import 'admin_report_query.dart';
import 'admin_shared_widgets.dart';
import 'approval_priority.dart';
import 'cloud_service.dart';
import 'web_components.dart';
import 'web_design.dart';

enum _DuplicateViewFilter { all, combineAngle, exactDuplicate, highConfidence }

/// Dedicated Admin workspace for resolving duplicate reports and combining
/// multi-angle photos + detections into one canonical road defect record.
class AdminDuplicatesView extends StatefulWidget {
  final List<AdminReportRow> activeRows;
  final List<AdminDuplicateCandidate> candidates;
  final Map<String, ReportPriority> priorities;
  final void Function(LatLng location, AdminReportRow row) onLocateOnMap;
  final void Function(AdminReportRow row) onOpenInQueue;

  /// Optional test/dependency-injection hooks; default to CloudService.
  final Future<void> Function(
    AdminReportRow primary,
    AdminReportRow secondary,
    double? distanceMeters,
  )?
  onCombineOverride;
  final Future<void> Function(String reportIdA, String reportIdB)?
  onMarkNotDuplicateOverride;
  final Future<void> Function(AdminReportRow row, String reason)?
  onRejectOverride;

  const AdminDuplicatesView({
    super.key,
    required this.activeRows,
    required this.candidates,
    required this.priorities,
    required this.onLocateOnMap,
    required this.onOpenInQueue,
    this.onCombineOverride,
    this.onMarkNotDuplicateOverride,
    this.onRejectOverride,
  });

  @override
  State<AdminDuplicatesView> createState() => _AdminDuplicatesViewState();
}

class _AdminDuplicatesViewState extends State<AdminDuplicatesView> {
  _DuplicateViewFilter _filter = _DuplicateViewFilter.all;
  bool? _guideExpandedOverride;
  final Set<String> _swappedPairKeys = <String>{};
  final Set<String> _busyPairKeys = <String>{};

  AdminDuplicateCandidate _effectivePair(AdminDuplicateCandidate raw) {
    if (_swappedPairKeys.contains(raw.pairKey)) {
      return raw.swappedForPending();
    }
    return raw;
  }

  List<AdminDuplicateCandidate> get _filteredCandidates {
    return widget.candidates.where((raw) {
      switch (_filter) {
        case _DuplicateViewFilter.all:
          return true;
        case _DuplicateViewFilter.combineAngle:
          return raw.kind == AdminDuplicateKind.combineAngleCandidate;
        case _DuplicateViewFilter.exactDuplicate:
          return raw.kind == AdminDuplicateKind.exactOrNearDuplicate;
        case _DuplicateViewFilter.highConfidence:
          return raw.confidenceBand == AdminDuplicateConfidenceBand.high;
      }
    }).toList();
  }

  Future<void> _handleCombine(AdminDuplicateCandidate pair) async {
    if (_busyPairKeys.contains(pair.pairKey)) return;
    final eff = _effectivePair(pair);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    setState(() => _busyPairKeys.add(pair.pairKey));
    try {
      if (widget.onCombineOverride != null) {
        await widget.onCombineOverride!(
          eff.primaryRow,
          eff.candidateRow,
          eff.distanceMeters,
        );
      } else {
        await CloudService.instance.combineDuplicateReport(
          primary: eff.primaryRow,
          secondary: eff.candidateRow,
          distanceMeters: eff.distanceMeters,
        );
      }
      if (!mounted) return;
      final added = eff.newDefectLabelsFromCandidate.isEmpty
          ? ''
          : ' (+${eff.newDefectLabelsFromCandidate.join(', ')})';
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          'Combined #${eff.candidateRow.shortId} photo & detections into #${eff.primaryRow.shortId}$added. Status stays ${eff.primaryRow.status.label}.',
          isDark: isDark,
          tone: StatusTone.approved,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          'Could not combine reports: $e',
          isDark: isDark,
          tone: StatusTone.rejected,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyPairKeys.remove(pair.pairKey));
    }
  }

  Future<void> _handleNotDuplicate(AdminDuplicateCandidate pair) async {
    if (_busyPairKeys.contains(pair.pairKey)) return;
    final eff = _effectivePair(pair);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    setState(() => _busyPairKeys.add(pair.pairKey));
    try {
      if (widget.onMarkNotDuplicateOverride != null) {
        await widget.onMarkNotDuplicateOverride!(
          eff.primaryRow.id,
          eff.candidateRow.id,
        );
      } else {
        await CloudService.instance.markReportsNotDuplicate(
          reportIdA: eff.primaryRow.id,
          reportIdB: eff.candidateRow.id,
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          'Dismissed match — #${eff.candidateRow.shortId} stays ${eff.candidateRow.status.label} in Review Queue (not approved).',
          isDark: isDark,
          tone: StatusTone.info,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          'Could not dismiss match: $e',
          isDark: isDark,
          tone: StatusTone.rejected,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyPairKeys.remove(pair.pairKey));
    }
  }

  Future<void> _handleRejectNewer(AdminDuplicateCandidate pair) async {
    if (_busyPairKeys.contains(pair.pairKey)) return;
    final eff = _effectivePair(pair);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reason = widget.onRejectOverride != null
        ? 'Duplicate report'
        : await promptAdminRejectionReason(
            context,
            shortId: eff.candidateRow.shortId,
          );
    if (reason == null || !mounted) return;

    setState(() => _busyPairKeys.add(pair.pairKey));
    try {
      if (widget.onRejectOverride != null) {
        await widget.onRejectOverride!(eff.candidateRow, reason);
      } else {
        await CloudService.instance.updatePotholeStatus(
          eff.candidateRow.id,
          'rejected',
          rejectionReason: reason,
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          'Rejected #${eff.candidateRow.shortId}; #${eff.primaryRow.shortId} left unchanged.',
          isDark: isDark,
          tone: StatusTone.info,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          'Could not reject #${eff.candidateRow.shortId}: $e',
          isDark: isDark,
          tone: StatusTone.rejected,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyPairKeys.remove(pair.pairKey));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final all = widget.candidates;
    final angleCount = all
        .where((c) => c.kind == AdminDuplicateKind.combineAngleCandidate)
        .length;
    final dupCount = all
        .where((c) => c.kind == AdminDuplicateKind.exactOrNearDuplicate)
        .length;
    final highCount = all
        .where((c) => c.confidenceBand == AdminDuplicateConfidenceBand.high)
        .length;
    final combinedReportCount = widget.activeRows
        .where((r) => r.combinedEvidence.isNotEmpty)
        .length;
    final items = _filteredCandidates;

    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        final width = viewportConstraints.maxWidth;
        final isCompact = AdminLayout.isCompact(width) ||
            AdminLayout.isShortLandscape(MediaQuery.sizeOf(context));
        final guideExpanded = _guideExpandedOverride ?? !isCompact;

        final filterChips = <Widget>[
          ChoiceChip(
            label: Text('All matches (${all.length})'),
            selected: _filter == _DuplicateViewFilter.all,
            onSelected: (_) =>
                setState(() => _filter = _DuplicateViewFilter.all),
          ),
          ChoiceChip(
              label: Text('Different angle ($angleCount)'),
            selected: _filter == _DuplicateViewFilter.combineAngle,
            onSelected: (_) =>
                setState(() => _filter = _DuplicateViewFilter.combineAngle),
          ),
          ChoiceChip(
            label: Text('Likely Duplicate ($dupCount)'),
            selected: _filter == _DuplicateViewFilter.exactDuplicate,
            onSelected: (_) =>
                setState(() => _filter = _DuplicateViewFilter.exactDuplicate),
          ),
          ChoiceChip(
            label: Text('Stronger evidence ($highCount)'),
            selected: _filter == _DuplicateViewFilter.highConfidence,
            onSelected: (_) =>
                setState(() => _filter = _DuplicateViewFilter.highConfidence),
          ),
        ];

        return ListView(
          padding: AdminLayout.pagePadding(width),
          children: [
            // Top Header & Action Guide Toggle
            Wrap(
              spacing: WebDesign.space3,
              runSpacing: WebDesign.space2,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Duplicates & Multi-Angle Combine',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        fontSize: isCompact ? 20 : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Review nearby reports that share a defect type. The score ranks evidence for review. Confirm the same hazard before combining.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                Wrap(
                  spacing: WebDesign.space2,
                  runSpacing: WebDesign.space2,
                  children: [
                    if (combinedReportCount > 0)
                      StatusChip(
                        tone: StatusTone.info,
                        label: '$combinedReportCount multi-angle report(s)',
                      ),
                    OutlinedButton.icon(
                      onPressed: () => setState(
                        () => _guideExpandedOverride = !guideExpanded,
                      ),
                      icon: Icon(
                        guideExpanded
                            ? Icons.expand_less_rounded
                            : Icons.help_outline_rounded,
                        size: 16,
                      ),
                      label: Text(
                        guideExpanded ? 'Hide guide' : 'How it works',
                      ),
                    ),
                  ],
                ),
              ],
            ),

            if (guideExpanded) ...[
              const SizedBox(height: WebDesign.space4),
              WebCard(
                padding: const EdgeInsets.all(WebDesign.space4),
                child: Wrap(
                  spacing: WebDesign.space5,
                  runSpacing: WebDesign.space3,
                  children: [
                    _GuideItem(
                      icon: Icons.photo_library_outlined,
                      tone: StatusTone.approved,
                      title: 'Combine Photos & Detections',
                      body:
                          'Attaches the newer photo as an extra angle + merges any new AI detections onto the existing report. Keeps existing status unchanged.',
                    ),
                    _GuideItem(
                      icon: Icons.call_split_rounded,
                      tone: StatusTone.info,
                      title: 'Not a Duplicate (Keep Pending)',
                      body:
                          'Dismisses this suggestion permanently without approving either report. Pending reports stay Pending in Review Queue.',
                    ),
                    _GuideItem(
                      icon: Icons.cancel_outlined,
                      tone: StatusTone.rejected,
                      title: 'Reject Newer',
                      body:
                          'Rejects only the redundant/bad submission with a moderator reason instead of attaching its photo.',
                    ),
                  ],
                ),
              ),
            ],

            SizedBox(height: AdminLayout.sectionGap(width)),

            // Filter Strip
            AdminHorizontalFilterStrip(
              isCompact: isCompact,
              children: filterChips,
            ),

            SizedBox(height: AdminLayout.sectionGap(width)),

            if (items.isEmpty)
              WebCard(
                padding: const EdgeInsets.all(WebDesign.space6),
                child: EmptyState(
                  icon: Icons.verified_outlined,
                  title: all.isEmpty
                      ? 'No pending duplicate or multi-angle matches'
                      : 'No matches in this filter',
                  message: all.isEmpty
                      ? 'All high-confidence nearby or visual matches have been reviewed. Pending single reports remain in the Review Queue.'
                      : 'Switch filter tabs above to view other match types.',
                  action: ElevatedButton.icon(
                    onPressed: () {
                      if (widget.activeRows.isNotEmpty) {
                        widget.onOpenInQueue(widget.activeRows.first);
                      }
                    },
                    icon: const Icon(Icons.inbox_rounded, size: 16),
                    label: const Text('Go to Review Queue'),
                  ),
                ),
              )
            else
              for (final rawPair in items) ...[
                _buildPairCard(context, isDark, isCompact, rawPair),
                SizedBox(
                  height: isCompact ? WebDesign.space3 : WebDesign.space4,
                ),
              ],
          ],
        );
      },
    );
  }

  Widget _buildPairCard(
    BuildContext context,
    bool isDark,
    bool isCompact,
    AdminDuplicateCandidate rawPair,
  ) {
    final pair = _effectivePair(rawPair);
    final isSwapped = _swappedPairKeys.contains(rawPair.pairKey);
    final isBusy = _busyPairKeys.contains(rawPair.pairKey);
    final canSwap =
        pair.primaryRow.status == AdminReportStatus.pending &&
        pair.candidateRow.status == AdminReportStatus.pending;

    final theme = Theme.of(context);
    final scoreTone = pair.confidenceBand == AdminDuplicateConfidenceBand.high
        ? StatusTone.pending
        : StatusTone.info;
    final kindTone = pair.kind == AdminDuplicateKind.combineAngleCandidate
        ? StatusTone.approved
        : StatusTone.pending;

    final primary = pair.primaryRow;
    final secondary = pair.candidateRow;
    final nextAngleNum = primary.totalPhotoCount + 1;
    final primaryStatusActionText =
        'Keeps #${primary.shortId} as ${primary.status.label}.';
    final addedText = pair.newDefectLabelsFromCandidate.isNotEmpty
        ? 'Adds ${pair.newDefectLabelsFromCandidate.join(', ')} detection(s) and attaches Angle $nextAngleNum photo. '
        : 'Attaches #${secondary.shortId} photo as Angle $nextAngleNum and increments corroboration. ';
    final matchSummary = [
      '${pair.score} review points',
      if (pair.distanceMeters != null)
        '${pair.distanceMeters!.toStringAsFixed(1)} m apart',
    ].join(' • ');

    void openBothPhotos() {
      showAdminCompareBothPhotosDialog(
        context,
        primary: primary,
        secondary: secondary,
        matchSummary: matchSummary,
      );
    }

    return WebCard(
      padding: EdgeInsets.all(isCompact ? 12 : WebDesign.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Pair Summary Strip (+ desktop Maximize Both button)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: WebDesign.space2,
                  runSpacing: WebDesign.space2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusChip(
                      tone: scoreTone,
                      label: '${pair.confidenceBand.label} • ${pair.score} pts',
                      dense: isCompact,
                    ),
                    StatusChip(
                      tone: kindTone,
                      label: pair.kind.label,
                      dense: isCompact,
                    ),
                    if (pair.distanceMeters != null)
                      StatusChip(
                        tone: StatusTone.neutral,
                        label:
                            '${pair.distanceMeters!.toStringAsFixed(1)} m apart (radius ${pair.effectiveRadiusMeters.round()} m)',
                        dense: isCompact,
                      ),
                    for (final reason in pair.reasons)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          reason,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: WebDesign.textPrimary(isDark),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (!isCompact) ...[
                const SizedBox(width: WebDesign.space2),
                OutlinedButton.icon(
                  onPressed: openBothPhotos,
                  icon: const Icon(Icons.open_in_full_rounded, size: 15),
                  label: const Text('Maximize Both Photos'),
                ),
              ],
            ],
          ),

          SizedBox(height: isCompact ? WebDesign.space3 : WebDesign.space4),

          if (isCompact) ...[
            // Side-by-side quick photo comparison strip on Android / narrow screens
            _CompactDualPhotoStrip(
              primary: primary,
              secondary: secondary,
              onOpenBoth: openBothPhotos,
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: OutlinedButton.icon(
                onPressed: openBothPhotos,
                icon: const Icon(Icons.open_in_full_rounded, size: 17),
                label: const Text('Maximize Both Photos'),
              ),
            ),
            const SizedBox(height: WebDesign.space3),
          ],

          // Comparison Metadata (+ Photo Panels on desktop)
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCol = constraints.maxWidth >= (isCompact ? 520 : 880);
              final left = _ReportComparePanel(
                roleLabel: isSwapped
                    ? 'PRIMARY REPORT (SWAPPED)'
                    : primary.status == AdminReportStatus.approved
                    ? 'EXISTING LIVE HAZARD (KEEP)'
                    : 'PRIMARY PENDING REPORT',
                roleAccent: WebDesign.approveAction,
                row: primary,
                newDefectLabels: const [],
                showPhoto: !isCompact,
                onLocate: primary.hasValidCoordinates
                    ? () => widget.onLocateOnMap(primary.location!, primary)
                    : null,
                onInspectQueue: () => widget.onOpenInQueue(primary),
              );
              final right = _ReportComparePanel(
                roleLabel: 'CANDIDATE REPORT',
                roleAccent: WebDesign.brandOnSurface(isDark),
                row: secondary,
                newDefectLabels: pair.newDefectLabelsFromCandidate,
                showPhoto: !isCompact,
                onLocate: secondary.hasValidCoordinates
                    ? () => widget.onLocateOnMap(secondary.location!, secondary)
                    : null,
                onInspectQueue: () => widget.onOpenInQueue(secondary),
              );

              if (!twoCol) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    left,
                    const SizedBox(height: WebDesign.space3),
                    right,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: left),
                  const SizedBox(width: WebDesign.space4),
                  Expanded(child: right),
                ],
              );
            },
          ),

          const SizedBox(height: WebDesign.space3),

          // Plain-English Outcome Preview Banner
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: WebDesign.space3,
              vertical: WebDesign.space2 + 2,
            ),
            decoration: BoxDecoration(
              color: WebDesign.sunken(isDark),
              borderRadius: BorderRadius.circular(WebDesign.radiusMd),
              border: Border.all(color: WebDesign.border(isDark)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: WebDesign.brandOnSurface(isDark),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Combine result: $addedText$primaryStatusActionText "Not a Duplicate" keeps both reports in Review Queue without approving.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: WebDesign.textPrimary(isDark),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: WebDesign.space3),

          // Action Footer: stacked touch-friendly controls on Android, right-aligned Wrap on desktop
          if (isCompact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 44,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: WebDesign.approveAction,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: isBusy ? null : () => _handleCombine(rawPair),
                    icon: isBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 17,
                          ),
                    label: const Text('Combine Photos & Detections'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: isBusy
                        ? null
                        : () => _handleNotDuplicate(rawPair),
                    icon: const Icon(Icons.call_split_rounded, size: 17),
                    label: Text(
                      secondary.status == AdminReportStatus.pending
                          ? 'Not a Duplicate (Keep Pending)'
                          : 'Not a Duplicate (Keep Separate)',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (canSwap) ...[
                      Expanded(
                        child: SizedBox(
                          height: 40,
                          child: OutlinedButton.icon(
                            onPressed: isBusy
                                ? null
                                : () => setState(() {
                                    if (_swappedPairKeys.contains(
                                      rawPair.pairKey,
                                    )) {
                                      _swappedPairKeys.remove(rawPair.pairKey);
                                    } else {
                                      _swappedPairKeys.add(rawPair.pairKey);
                                    }
                                  }),
                            icon: const Icon(
                              Icons.swap_horiz_rounded,
                              size: 16,
                            ),
                            label: const Text('Swap Primary'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: WebDesign.danger(isDark),
                          ),
                          onPressed: isBusy
                              ? null
                              : () => _handleRejectNewer(rawPair),
                          icon: const Icon(Icons.cancel_outlined, size: 16),
                          label: Text('Reject #${secondary.shortId}'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            )
          else
            Wrap(
              spacing: WebDesign.space2,
              runSpacing: WebDesign.space2,
              alignment: WrapAlignment.end,
              children: [
                if (canSwap)
                  OutlinedButton.icon(
                    onPressed: isBusy
                        ? null
                        : () => setState(() {
                            if (_swappedPairKeys.contains(rawPair.pairKey)) {
                              _swappedPairKeys.remove(rawPair.pairKey);
                            } else {
                              _swappedPairKeys.add(rawPair.pairKey);
                            }
                          }),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                    label: const Text('Swap Primary'),
                  ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: WebDesign.danger(isDark),
                  ),
                  onPressed: isBusy ? null : () => _handleRejectNewer(rawPair),
                  icon: const Icon(Icons.cancel_outlined, size: 16),
                  label: Text('Reject #${secondary.shortId}'),
                ),
                OutlinedButton.icon(
                  onPressed: isBusy ? null : () => _handleNotDuplicate(rawPair),
                  icon: const Icon(Icons.call_split_rounded, size: 16),
                  label: Text(
                    secondary.status == AdminReportStatus.pending
                        ? 'Not a Duplicate (Keep Pending)'
                        : 'Not a Duplicate (Keep Separate)',
                  ),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: WebDesign.approveAction,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: isBusy ? null : () => _handleCombine(rawPair),
                  icon: isBusy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 16,
                        ),
                  label: const Text('Combine Photos & Detections'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _GuideItem extends StatelessWidget {
  final IconData icon;
  final StatusTone tone;
  final String title;
  final String body;

  const _GuideItem({
    required this.icon,
    required this.tone,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final style = WebDesign.statusStyle(tone, isDark);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: style.bg,
              borderRadius: BorderRadius.circular(WebDesign.radiusSm),
              border: Border.all(color: style.outline),
            ),
            child: Icon(icon, size: 16, color: style.fg),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(body, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportComparePanel extends StatelessWidget {
  final String roleLabel;
  final Color roleAccent;
  final AdminReportRow row;
  final List<String> newDefectLabels;
  final bool showPhoto;
  final VoidCallback? onLocate;
  final VoidCallback onInspectQueue;

  const _ReportComparePanel({
    required this.roleLabel,
    required this.roleAccent,
    required this.row,
    required this.newDefectLabels,
    this.showPhoto = true,
    required this.onLocate,
    required this.onInspectQueue,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final newSet = newDefectLabels.map((e) => e.toLowerCase()).toSet();

    return Container(
      padding: const EdgeInsets.all(WebDesign.space3),
      decoration: BoxDecoration(
        color: WebDesign.sunken(isDark),
        borderRadius: BorderRadius.circular(WebDesign.radiusMd),
        border: Border.all(color: roleAccent.withValues(alpha: 0.40)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            roleLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: roleAccent,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '#${row.shortId}',
                style: WebDesign.tabular(
                  theme.textTheme.titleMedium ?? const TextStyle(),
                ),
              ),
              AdminStatusBadge(status: row.status),
              if (row.totalPhotoCount > 1)
                StatusChip(
                  tone: StatusTone.info,
                  label: '${row.totalPhotoCount} photos already',
                  dense: true,
                ),
            ],
          ),
          if (showPhoto) ...[
            const SizedBox(height: WebDesign.space3),

            // Photo preview with zoom modal
            ClipRRect(
              borderRadius: BorderRadius.circular(WebDesign.radiusMd),
              child: Container(
                height: 200,
                width: double.infinity,
                color: WebDesign.surface(isDark),
                child: row.hasPhoto
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.network(
                            row.imageUrl,
                            fit: BoxFit.cover,
                            webHtmlElementStrategy:
                                WebHtmlElementStrategy.fallback,
                            errorBuilder: (_, _, _) => const Center(
                              child: Icon(
                                Icons.broken_image_outlined,
                                size: 34,
                              ),
                            ),
                          ),
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.black.withValues(
                                  alpha: 0.72,
                                ),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 34),
                              ),
                              onPressed: () => showAdminFullScreenPhoto(
                                context,
                                imageUrl: row.imageUrl,
                                title:
                                    'Report #${row.shortId} • ${row.defectLabel}',
                                subtitle: row.displayLocation,
                              ),
                              icon: const Icon(Icons.zoom_in_rounded, size: 15),
                              label: const Text(
                                'Zoom',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ],
                      )
                    : const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.image_not_supported_outlined, size: 30),
                            SizedBox(height: 6),
                            Text('No photo attached'),
                          ],
                        ),
                      ),
              ),
            ),
          ],

          const SizedBox(height: WebDesign.space3),

          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AdminDefectPill(row: row, compact: true),
              for (final label in row.allDistinctDetectionsLabels)
                if (newSet.contains(label.toLowerCase()))
                  StatusChip(
                    tone: StatusTone.approved,
                    label: '+ New detection: $label',
                    dense: true,
                  ),
              if (row.maxConfidence != null)
                StatusChip(
                  tone: StatusTone.neutral,
                  label: '${(row.maxConfidence! * 100).round()}% AI conf',
                  dense: true,
                ),
            ],
          ),

          const SizedBox(height: 8),
          Text(
            row.displayLocation,
            style: theme.textTheme.bodySmall?.copyWith(
              color: WebDesign.textPrimary(isDark),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Submitted ${formatAdminAbsoluteTimestamp(row.timestamp)} by ${row.reporterName}'
            '${row.gpsAccuracyMeters != null ? ' • GPS ±${row.gpsAccuracyMeters!.round()} m' : ''}',
            style: theme.textTheme.bodySmall,
          ),

          const SizedBox(height: WebDesign.space2),
          Wrap(
            spacing: 8,
            children: [
              if (onLocate != null)
                TextButton.icon(
                  onPressed: onLocate,
                  icon: const Icon(Icons.my_location_rounded, size: 15),
                  label: const Text('Locate on map'),
                ),
              TextButton.icon(
                onPressed: onInspectQueue,
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: const Text('Inspect in queue'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Side-by-side 2-column thumbnail comparison strip shown on compact/Android
/// viewports so both photos are immediately visible together.
class _CompactDualPhotoStrip extends StatelessWidget {
  final AdminReportRow primary;
  final AdminReportRow secondary;
  final VoidCallback onOpenBoth;

  const _CompactDualPhotoStrip({
    required this.primary,
    required this.secondary,
    required this.onOpenBoth,
  });

  Widget _tile(
    BuildContext context, {
    required AdminReportRow row,
    required String role,
    required Color accent,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: Semantics(
        button: true,
        label: 'Maximize comparison including $role report #${row.shortId}',
        child: InkWell(
          onTap: onOpenBoth,
          borderRadius: BorderRadius.circular(WebDesign.radiusMd),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(WebDesign.radiusMd),
            child: Container(
              height: AdminLayout.isShortLandscape(MediaQuery.sizeOf(context))
                  ? 112
                  : 132,
              decoration: BoxDecoration(
                color: WebDesign.surface(isDark),
                border: Border.all(color: accent.withValues(alpha: 0.6)),
                borderRadius: BorderRadius.circular(WebDesign.radiusMd),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (row.hasPhoto)
                    Image.network(
                      row.imageUrl,
                      fit: BoxFit.contain,
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(Icons.broken_image_outlined, size: 28),
                      ),
                    )
                  else
                    const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.image_not_supported_outlined, size: 24),
                          SizedBox(height: 4),
                          Text('No photo', style: TextStyle(fontSize: 11)),
                        ],
                      ),
                    ),
                  Positioned(
                    left: 6,
                    top: 6,
                    right: 6,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.8),
                          ),
                        ),
                        child: Text(
                          '$role #${row.shortId}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        row.defectLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        _tile(
          context,
          row: primary,
          role: 'PRIMARY',
          accent: WebDesign.approveAction,
        ),
        const SizedBox(width: 8),
        _tile(
          context,
          row: secondary,
          role: 'NEWER',
          accent: WebDesign.brandOnSurface(isDark),
        ),
      ],
    );
  }
}

/// Opens a full-screen dual-photo viewer showing both the primary and candidate
/// photos simultaneously so moderators can inspect the full uncropped frames.
Future<void> showAdminCompareBothPhotosDialog(
  BuildContext context, {
  required AdminReportRow primary,
  required AdminReportRow secondary,
  required String matchSummary,
}) {
  return showDialog<void>(
    context: context,
    useSafeArea: false,
    builder: (_) => _DualPhotoCompareDialog(
      primary: primary,
      secondary: secondary,
      matchSummary: matchSummary,
    ),
  );
}

class _DualPhotoCompareDialog extends StatefulWidget {
  final AdminReportRow primary;
  final AdminReportRow secondary;
  final String matchSummary;

  const _DualPhotoCompareDialog({
    required this.primary,
    required this.secondary,
    required this.matchSummary,
  });

  @override
  State<_DualPhotoCompareDialog> createState() =>
      _DualPhotoCompareDialogState();
}

class _DualPhotoCompareDialogState extends State<_DualPhotoCompareDialog> {
  bool? _sideBySideOverride;

  Widget _buildPane(
    BuildContext context, {
    required AdminReportRow row,
    required String roleLabel,
    required Color accent,
  }) {
    return Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (row.hasPhoto)
            InteractiveViewer(
              minScale: 1.0,
              maxScale: 4.0,
              child: Center(
                child: Image.network(
                  row.imageUrl,
                  fit: BoxFit.contain,
                  webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                  errorBuilder: (_, _, _) => const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 38,
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Could not load photo',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          else
            const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.image_not_supported_outlined,
                    color: Colors.white54,
                    size: 38,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'No photo attached',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          Positioned(
            top: 10,
            left: 10,
            right: 10,
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xCC0B1220),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withValues(alpha: 0.85)),
                ),
                child: Text(
                  '$roleLabel • #${row.shortId} • ${row.defectLabel} • ${row.status.label}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final sideBySide = _sideBySideOverride ?? (size.width > size.height);

    return Dialog(
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              color: const Color(0xFF0B1220),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.compare_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Compare Both Photos',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (widget.matchSummary.isNotEmpty)
                          Text(
                            widget.matchSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Switch split orientation',
                    onPressed: () =>
                        setState(() => _sideBySideOverride = !sideBySide),
                    icon: Icon(
                      sideBySide
                          ? Icons.view_stream_rounded
                          : Icons.view_column_rounded,
                      color: Colors.white,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close comparison',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, thickness: 1, color: Colors.white24),
            Expanded(
              child: sideBySide
                  ? Row(
                      children: [
                        Expanded(
                          child: _buildPane(
                            context,
                            row: widget.primary,
                            roleLabel: 'PRIMARY',
                            accent: WebDesign.approveAction,
                          ),
                        ),
                        const VerticalDivider(
                          width: 2,
                          thickness: 2,
                          color: Colors.white24,
                        ),
                        Expanded(
                          child: _buildPane(
                            context,
                            row: widget.secondary,
                            roleLabel: 'NEWER',
                            accent: const Color(0xFF38BDF8),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(
                          child: _buildPane(
                            context,
                            row: widget.primary,
                            roleLabel: 'PRIMARY',
                            accent: WebDesign.approveAction,
                          ),
                        ),
                        const Divider(
                          height: 2,
                          thickness: 2,
                          color: Colors.white24,
                        ),
                        Expanded(
                          child: _buildPane(
                            context,
                            row: widget.secondary,
                            roleLabel: 'NEWER',
                            accent: const Color(0xFF38BDF8),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
