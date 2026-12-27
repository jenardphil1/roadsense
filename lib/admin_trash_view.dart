import 'package:flutter/material.dart';

import 'admin_report_inspector.dart';
import 'admin_report_query.dart';
import 'admin_shared_widgets.dart';
import 'cloud_service.dart';
import 'web_components.dart';
import 'web_design.dart';

/// Archived / Trashed road-defect reports with Restore & Permanent Purge controls.
class AdminTrashView extends StatefulWidget {
  final List<AdminReportRow> trashedRows;

  const AdminTrashView({super.key, required this.trashedRows});

  @override
  State<AdminTrashView> createState() => _AdminTrashViewState();
}

class _AdminTrashViewState extends State<AdminTrashView> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  bool _busy = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _restore(AdminReportRow r) async {
    if (_busy) return;
    setState(() => _busy = true);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      await CloudService.instance.restorePothole(
        r.id,
        targetStatus: r.previousStatus,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Restored #${r.shortId} to ${AdminReportStatus.fromRaw(r.previousStatus).label}.',
            isDark: isDark,
            tone: StatusTone.approved,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Restore failed: $e',
            isDark: isDark,
            tone: StatusTone.rejected,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteForever(AdminReportRow r) async {
    if (_busy) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: WebDesign.surface(isDark),
        title: Text('Permanently Delete #${r.shortId}?'),
        content: const Text(
          'This removes the report document permanently from Firestore and cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: WebDesign.danger(isDark),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete Forever'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await CloudService.instance.permanentDeletePothole(r.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Permanently deleted report #${r.shortId}.',
            isDark: isDark,
            tone: StatusTone.info,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Permanent deletion failed: $e',
            isDark: isDark,
            tone: StatusTone.rejected,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _emptyTrash(List<AdminReportRow> targets) async {
    if (_busy || targets.isEmpty) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: WebDesign.surface(isDark),
        title: Text(
          _query.trim().isEmpty ? 'Empty Trash?' : 'Delete matching reports?',
        ),
        content: Text(
          'This will permanently erase ${targets.length} archived report document(s) from Firestore. This action cannot be reversed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: WebDesign.danger(isDark),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Purge ${targets.length}'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await CloudService.instance.emptyTrashPotholes(
        targets.map((e) => e.id).toList(),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Purged ${targets.length} trashed report(s).',
            isDark: isDark,
            tone: StatusTone.info,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Empty trash failed: $e',
            isDark: isDark,
            tone: StatusTone.rejected,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final terms = _query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty);
    final hasSearch = terms.isNotEmpty;
    final visible =
        widget.trashedRows.where((report) {
          if (!hasSearch) return true;
          final searchable = [
            '#${report.id}',
            '#${report.shortId}',
            report.displayLocation,
            report.formattedAddress,
            report.address,
            report.allDefectLabels.join(' '),
            report.dpwhCode,
            report.reporterName,
            report.reporterEmail,
            report.deletedBy,
            AdminReportStatus.fromRaw(report.previousStatus).label,
          ].join(' ').toLowerCase();
          return terms.every(searchable.contains);
        }).toList()..sort((a, b) {
          final deletedOrder = (b.deletedAt?.millisecondsSinceEpoch ?? -1)
              .compareTo(a.deletedAt?.millisecondsSinceEpoch ?? -1);
          if (deletedOrder != 0) return deletedOrder;
          final submittedOrder = (b.timestamp?.millisecondsSinceEpoch ?? -1)
              .compareTo(a.timestamp?.millisecondsSinceEpoch ?? -1);
          return submittedOrder != 0 ? submittedOrder : a.id.compareTo(b.id);
        });

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final insets = AdminLayout.pagePadding(width);
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: insets.left,
                  vertical: WebDesign.space4,
                ),
                decoration: BoxDecoration(
                  color: WebDesign.surface(isDark),
                  border: Border(
                    bottom: BorderSide(color: WebDesign.border(isDark)),
                  ),
                ),
                child: Wrap(
                  spacing: WebDesign.space4,
                  runSpacing: WebDesign.space3,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: (width - insets.horizontal).clamp(0.0, 520.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _searchCtrl,
                            onChanged: (v) => setState(() => _query = v),
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: 'Search trash',
                              hintText: 'Report ID, defect, location or person',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: !hasSearch
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear search',
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() => _query = '');
                                      },
                                    ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${visible.length} of ${widget.trashedRows.length} trashed reports',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: WebDesign.danger(isDark),
                        side: BorderSide(color: WebDesign.danger(isDark)),
                      ),
                      onPressed: _busy || visible.isEmpty
                          ? null
                          : () => _emptyTrash(visible),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                      label: Text(
                        hasSearch
                            ? 'Delete matches (${visible.length})'
                            : 'Empty Trash (${visible.length})',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: insets,
              sliver: visible.isEmpty
                  ? SliverToBoxAdapter(
                      child: EmptyState(
                        icon: Icons.delete_outline_rounded,
                        title: hasSearch
                            ? 'No matching trashed reports'
                            : 'Trash is empty',
                        message: hasSearch
                            ? 'Try a different search or clear the filter.'
                            : 'Reports you move to Trash appear here.',
                      ),
                    )
                  : SliverList.separated(
                      itemCount: visible.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: WebDesign.space3),
                      itemBuilder: (context, index) =>
                          _buildReportCard(visible[index], theme),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildReportCard(AdminReportRow report, ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    final priorStatus = AdminReportStatus.fromRaw(report.previousStatus);
    final reporter = report.reporterName.isNotEmpty
        ? report.reporterName
        : report.reporterEmail;
    final archiveDate = report.deletedAt == null
        ? 'Date unavailable'
        : formatAdminAbsoluteTimestamp(report.deletedAt!.toLocal());
    final photoCount = report.totalPhotoCount;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '#${report.shortId}',
              style: WebDesign.tabular(
                theme.textTheme.titleSmall ?? const TextStyle(),
              ),
            ),
            AdminDefectPill(row: report, compact: true),
            StatusChip(
              tone: StatusTone.neutral,
              label: 'Restore to ${priorStatus.label}',
              dense: true,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          report.displayLocation,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (report.formattedAddress.isNotEmpty &&
            report.formattedAddress != report.displayLocation)
          Text(report.formattedAddress, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Text(
          'Moved to Trash · $archiveDate'
          '${report.deletedBy.isEmpty ? '' : ' · ${report.deletedBy}'}',
          style: theme.textTheme.bodySmall,
        ),
        Text(
          [
            if (reporter.isNotEmpty) 'Reported by $reporter',
            if (report.timestamp != null)
              formatAdminAbsoluteTimestamp(report.timestamp!.toLocal()),
            if (photoCount > 0)
              '$photoCount photo${photoCount == 1 ? '' : 's'}',
          ].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
    final actions = Wrap(
      spacing: WebDesign.space2,
      runSpacing: WebDesign.space2,
      children: [
        OutlinedButton.icon(
          onPressed: () => showAdminReportInspectorModal(
            context,
            row: report,
            priority: null,
          ),
          icon: const Icon(Icons.visibility_outlined, size: 16),
          label: const Text('View details'),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: WebDesign.approveAction,
            foregroundColor: Colors.white,
          ),
          onPressed: _busy ? null : () => _restore(report),
          icon: const Icon(Icons.restore_from_trash_rounded, size: 16),
          label: const Text('Restore'),
        ),
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: WebDesign.danger(isDark),
          ),
          onPressed: _busy ? null : () => _deleteForever(report),
          icon: const Icon(Icons.delete_forever_outlined, size: 16),
          label: const Text('Delete forever'),
        ),
      ],
    );

    final summary = !report.hasPhoto
        ? details
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(WebDesign.radiusMd),
                child: SizedBox.square(
                  dimension: 72,
                  child: ColoredBox(
                    color: WebDesign.sunken(isDark),
                    child: Image.network(
                      report.imageUrl,
                      fit: BoxFit.cover,
                      semanticLabel:
                          'Evidence photo for report #${report.shortId}',
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      errorBuilder: (_, _, _) => const Tooltip(
                        message: 'Photo could not load',
                        child: Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: WebDesign.space3),
              Expanded(child: details),
            ],
          );

    return WebCard(
      key: ValueKey(report.id),
      padding: const EdgeInsets.all(WebDesign.space4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          if (constraints.maxWidth < 920 * textScale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                summary,
                const SizedBox(height: WebDesign.space3),
                actions,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: summary),
              const SizedBox(width: WebDesign.space4),
              actions,
            ],
          );
        },
      ),
    );
  }
}
