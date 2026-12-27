import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'admin_excel_export.dart';
import 'admin_export_street.dart';
import 'admin_report_query.dart';
import 'admin_shared_widgets.dart';
import 'approval_priority.dart';
import 'cloud_service.dart';
import 'web_components.dart';
import 'web_design.dart';

enum _ExportScope {
  approved('Approved live reports only'),
  pending('Pending review queue only'),
  rejected('Rejected reports only'),
  allActive('All active non-deleted reports');

  final String label;
  const _ExportScope(this.label);
}

enum _UserDirectorySort {
  mostReports('Most reports'),
  mostPending('Most pending'),
  nameAsc('Name (A-Z)');

  final String label;
  const _UserDirectorySort(this.label);
}

typedef AdminUserReportsNav =
    void Function({
      required String uid,
      required String email,
      required String displayName,
      bool onlyPending,
    });

typedef AdminUserMapNav =
    void Function({
      required String uid,
      required String email,
      required String displayName,
    });

/// Role-aware Users & Settings administration workspace:
/// - All verified admins: formula-safe scoped CSV export + clickable Top Reporters
///   directory to jump directly to a citizen's submissions or map pins.
/// - Super Admins only (`isSuperAdmin`): Full user directory & role management
///   with per-user telemetry, sort controls, and 1-click drill-down.
class AdminUsersSettingsView extends StatefulWidget {
  final List<AdminReportRow> activeRows;
  final Map<String, ReportPriority> priorities;
  final bool isSuperAdmin;
  final String currentUid;
  final Stream<bool>? autoAcceptStream;
  final AdminUserReportsNav? onViewUserReports;
  final AdminUserMapNav? onViewUserOnMap;
  final List<Map<String, dynamic>>? usersOverrideForTest;

  const AdminUsersSettingsView({
    super.key,
    required this.activeRows,
    required this.priorities,
    required this.isSuperAdmin,
    required this.currentUid,
    this.autoAcceptStream,
    this.onViewUserReports,
    this.onViewUserOnMap,
    this.usersOverrideForTest,
  });

  @override
  State<AdminUsersSettingsView> createState() => _AdminUsersSettingsViewState();
}

class _AdminUsersSettingsViewState extends State<AdminUsersSettingsView> {
  _ExportScope _exportScope = _ExportScope.approved;
  bool _includeEmails = false;
  String? _exportStreet;
  bool _exporting = false;
  String _userSearch = '';
  String _roleFilter = 'all';
  _UserDirectorySort _userSort = _UserDirectorySort.mostReports;
  final TextEditingController _userSearchCtrl = TextEditingController();

  @override
  void dispose() {
    _userSearchCtrl.dispose();
    super.dispose();
  }

  List<AdminReportRow> _rowsForScope() {
    return widget.activeRows.where((r) {
      return switch (_exportScope) {
        _ExportScope.approved => r.status == AdminReportStatus.approved,
        _ExportScope.pending => r.status == AdminReportStatus.pending,
        _ExportScope.rejected => r.status == AdminReportStatus.rejected,
        _ExportScope.allActive => true,
      };
    }).toList();
  }

  Future<void> _runScopedExport(List<AdminReportRow> scoped) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      final result = await prepareAdminWorkbook(
        scoped,
        includeReporterEmail: widget.isSuperAdmin && _includeEmails,
        priorities: widget.priorities,
      );
      if (!mounted) return;
      downloadAdminFile(
        result.bytes,
        'roadsense_${_exportScope.name}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          exportSummary(scoped.length, result.unavailable),
          isDark: isDark,
          tone: StatusTone.approved,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        WebDesign.snack(
          'Excel download failed. Please try again.',
          isDark: isDark,
          tone: StatusTone.rejected,
        ),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _confirmRoleChange({
    required String uid,
    required String userName,
    required String currentRole,
    required String newRole,
  }) async {
    if (newRole == currentRole) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: WebDesign.surface(isDark),
        title: Text('Update Role for $userName?'),
        content: Text(
          'Change access role from "$currentRole" to "$newRole"? '
          'Changes take effect immediately in Firestore security rules.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: WebDesign.brand(isDark),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Update Role'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await CloudService.instance.updateUserRole(uid, newRole);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Updated $userName role to "$newRole".',
            isDark: isDark,
            tone: StatusTone.approved,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          WebDesign.snack(
            'Could not update role: $e',
            isDark: isDark,
            tone: StatusTone.rejected,
          ),
        );
      }
    }
  }

  String _safeInitial(String name, String email) {
    final cleanName = name.trim();
    if (cleanName.isNotEmpty) return cleanName[0].toUpperCase();
    final cleanEmail = email.trim();
    if (cleanEmail.isNotEmpty) return cleanEmail[0].toUpperCase();
    return 'U';
  }

  Widget _buildSearchAndSortBar({required bool includeRoleFilter}) {
    return Wrap(
      spacing: WebDesign.space3,
      runSpacing: WebDesign.space2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: TextField(
            controller: _userSearchCtrl,
            onChanged: (v) => setState(() => _userSearch = v),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search users by name or email...',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: _userSearch.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () {
                        _userSearchCtrl.clear();
                        setState(() => _userSearch = '');
                      },
                    )
                  : null,
            ),
          ),
        ),
        if (includeRoleFilter)
          for (final r in const [
            ('all', 'All roles'),
            ('user', 'Surveyor / User'),
            ('admin', 'Admin'),
            ('super_admin', 'Super Admin'),
          ])
            ChoiceChip(
              label: Text(r.$2),
              selected: _roleFilter == r.$1,
              onSelected: (_) => setState(() => _roleFilter = r.$1),
            ),
        DropdownButton<_UserDirectorySort>(
          value: _userSort,
          underline: const SizedBox.shrink(),
          items: [
            for (final mode in _UserDirectorySort.values)
              DropdownMenuItem(value: mode, child: Text('Sort: ${mode.label}')),
          ],
          onChanged: (next) {
            if (next != null) setState(() => _userSort = next);
          },
        ),
      ],
    );
  }

  List<_DirectoryEntry> _filterAndSortEntries(List<_DirectoryEntry> source) {
    final q = _userSearch.trim().toLowerCase();
    final filtered = source.where((e) {
      if (_roleFilter != 'all' && e.role.toLowerCase() != _roleFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final nameMatch = e.displayName.toLowerCase().contains(q);
        final emailMatch = e.email.toLowerCase().contains(q);
        if (!nameMatch && !emailMatch) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      switch (_userSort) {
        case _UserDirectorySort.mostReports:
          final cmp = b.stats.total.compareTo(a.stats.total);
          if (cmp != 0) return cmp;
          return b.stats.pending.compareTo(a.stats.pending);
        case _UserDirectorySort.mostPending:
          final cmp = b.stats.pending.compareTo(a.stats.pending);
          if (cmp != 0) return cmp;
          return b.stats.total.compareTo(a.stats.total);
        case _UserDirectorySort.nameAsc:
          return a.displayName.toLowerCase().compareTo(
            b.displayName.toLowerCase(),
          );
      }
    });
    return filtered;
  }

  Widget _buildDirectoryList(
    BuildContext context,
    bool isDark,
    List<_DirectoryEntry> entries, {
    required bool showRoleControls,
  }) {
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.group_off_outlined,
        title: 'No matching accounts',
        message: 'Adjust search keywords or role filter.',
        boxed: false,
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: entries.length,
      separatorBuilder: (_, _) =>
          Divider(height: 1, color: WebDesign.border(isDark)),
      itemBuilder: (context, idx) {
        final entry = entries[idx];
        final isSelf = entry.uid.isNotEmpty && entry.uid == widget.currentUid;
        Widget? roleTrailing;
        if (showRoleControls) {
          roleTrailing = isSelf
              ? const StatusChip(
                  tone: StatusTone.approved,
                  label: 'Super Admin',
                  dense: true,
                )
              : DropdownButton<String>(
                  value:
                      const {
                        'user',
                        'admin',
                        'super_admin',
                      }.contains(entry.role)
                      ? entry.role
                      : 'user',
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(
                      value: 'user',
                      child: Text('Surveyor / User'),
                    ),
                    DropdownMenuItem(value: 'admin', child: Text('Admin')),
                    DropdownMenuItem(
                      value: 'super_admin',
                      child: Text('Super Admin'),
                    ),
                  ],
                  onChanged: (nextRole) {
                    if (nextRole != null) {
                      _confirmRoleChange(
                        uid: entry.uid,
                        userName: entry.displayName,
                        currentRole: entry.role,
                        newRole: nextRole,
                      );
                    }
                  },
                );
        }

        return _UserDirectoryTile(
          entry: entry,
          isSelf: isSelf,
          initial: _safeInitial(entry.displayName, entry.email),
          onViewReports: widget.onViewUserReports,
          onViewOnMap: widget.onViewUserOnMap,
          roleControl: roleTrailing,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final width = MediaQuery.sizeOf(context).width;
    final isCompact = AdminLayout.isCompact(width);
    final EdgeInsets cardPadding = AdminLayout.cardPadding(width);
    final scopeRows = _rowsForScope();
    final scopedRows = reportsOnStreet(scopeRows, _exportStreet);
    final statsIndex = computeAdminReporterStats(widget.activeRows);

    return SingleChildScrollView(
      padding: AdminLayout.pagePadding(width),
      child: CenteredMaxWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WebCard(
              padding: cardPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeading(
                    title: 'Export reports to Excel',
                    subtitle:
                        'Choose which reports to include in the workbook.',
                  ),
                  const SizedBox(height: WebDesign.space4),
                  AdminHorizontalFilterStrip(
                    isCompact: isCompact,
                    children: [
                      for (final scope in _ExportScope.values)
                        ChoiceChip(
                          label: Text(scope.label),
                          selected: _exportScope == scope,
                          onSelected: (_) => setState(() {
                            _exportScope = scope;
                            _exportStreet = null;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: WebDesign.space3),
                  AdminExportStreet(
                    rows: scopeRows,
                    selected: _exportStreet,
                    onChanged: (value) => setState(() => _exportStreet = value),
                  ),
                  const SizedBox(height: WebDesign.space3),
                  if (widget.isSuperAdmin)
                    Material(
                      type: MaterialType.transparency,
                      child: CheckboxListTile(
                        value: _includeEmails,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          'Include reporter email addresses in exported file',
                          style: TextStyle(fontSize: 13.5),
                        ),
                        subtitle: const Text(
                          'Only enable for internal municipal audits; omit for external public briefs.',
                          style: TextStyle(fontSize: 12),
                        ),
                        onChanged: (v) =>
                            setState(() => _includeEmails = v ?? false),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(WebDesign.space3),
                      decoration: BoxDecoration(
                        color: WebDesign.sunken(isDark),
                        borderRadius: BorderRadius.circular(WebDesign.radiusSm),
                        border: Border.all(color: WebDesign.border(isDark)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.privacy_tip_outlined,
                            size: 16,
                            color: WebDesign.textSecondary(isDark),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Reporter email columns are omitted for standard admin exports to protect citizen PII.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: WebDesign.space4),
                  Wrap(
                    spacing: WebDesign.space4,
                    runSpacing: WebDesign.space2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: WebDesign.brand(isDark),
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _exporting || scopedRows.isEmpty
                            ? null
                            : () => _runScopedExport(scopedRows),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: Text(
                          _exporting
                              ? 'Preparing Excel?'
                              : 'Download Excel (${scopedRows.length})',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: WebDesign.space5),

            // 3. Role-Gated User Accounts & Reporter Drill-Down Directory
            if (!widget.isSuperAdmin) ...[
              WebCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.lock_outline_rounded,
                              color: WebDesign.textSecondary(isDark),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                'Role Management (Super Admin Only)',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const StatusChip(
                          tone: StatusTone.neutral,
                          label: 'Restricted by backend rules',
                          dense: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: WebDesign.space2),
                    Text(
                      'Your verified account holds the standard Admin role. Role promotion/demotion is restricted to Super Admin accounts, while reporter activity below lets you inspect any submitter\'s reports.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WebDesign.space4),
              WebCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeading(
                      eyebrow: 'REPORTER DIRECTORY',
                      title: 'Active Submitters & Reports',
                      subtitle:
                          'Click any reporter name or email to filter their submissions in Review Queue, jump straight to Pending, or view on Map.',
                    ),
                    const SizedBox(height: WebDesign.space4),
                    _buildSearchAndSortBar(includeRoleFilter: false),
                    const SizedBox(height: WebDesign.space3),
                    _buildDirectoryList(
                      context,
                      isDark,
                      _filterAndSortEntries(
                        statsIndex.allReporters
                            .map(
                              (s) => _DirectoryEntry(
                                uid: s.uid,
                                displayName: s.displayName.isNotEmpty
                                    ? s.displayName
                                    : (s.email.isNotEmpty
                                          ? s.email
                                          : 'Anonymous reporter'),
                                email: s.email,
                                role: 'user',
                                stats: s,
                              ),
                            )
                            .toList(),
                      ),
                      showRoleControls: false,
                    ),
                  ],
                ),
              ),
            ] else
              WebCard(
                padding: cardPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeading(
                      eyebrow: 'SUPER ADMIN ACCESS CONTROL',
                      title: 'User Accounts & Roles',
                      subtitle:
                          'Click any username or email to open their submitted reports in Review Queue, or manage roles (self-demotion blocked by backend checks).',
                    ),
                    const SizedBox(height: WebDesign.space4),
                    _buildSearchAndSortBar(includeRoleFilter: true),
                    const SizedBox(height: WebDesign.space4),
                    if (widget.usersOverrideForTest != null)
                      _buildDirectoryList(
                        context,
                        isDark,
                        _filterAndSortEntries(
                          widget.usersOverrideForTest!.map((data) {
                            final uid = (data['uid'] as String? ?? '').trim();
                            final rawName =
                                (data['displayName'] as String? ?? '').trim();
                            final email = (data['email'] as String? ?? '')
                                .trim();
                            final role = (data['role'] as String? ?? 'user')
                                .trim();
                            return _DirectoryEntry(
                              uid: uid,
                              displayName: rawName.isNotEmpty
                                  ? rawName
                                  : 'Unnamed user',
                              email: email,
                              role: role,
                              stats: statsIndex.statsForUser(
                                uid: uid,
                                email: email,
                              ),
                            );
                          }).toList(),
                        ),
                        showRoleControls: true,
                      )
                    else
                      StreamBuilder<QuerySnapshot>(
                        stream: Firebase.apps.isEmpty
                            ? const Stream<QuerySnapshot>.empty()
                            : CloudService.instance.streamAllUsers(),
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return EmptyState(
                              icon: Icons.error_outline_rounded,
                              title: 'Could not load user directory',
                              message: '${snapshot.error}',
                              boxed: false,
                            );
                          }
                          if (snapshot.connectionState ==
                                  ConnectionState.waiting &&
                              !snapshot.hasData) {
                            return const Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }

                          final entries = (snapshot.data?.docs ?? []).map((
                            userDoc,
                          ) {
                            final data =
                                userDoc.data() as Map<String, dynamic>? ?? {};
                            final uid = data['uid'] as String? ?? userDoc.id;
                            final rawName =
                                (data['displayName'] as String? ?? '').trim();
                            final email = (data['email'] as String? ?? '')
                                .trim();
                            final role = (data['role'] as String? ?? 'user')
                                .trim();
                            return _DirectoryEntry(
                              uid: uid,
                              displayName: rawName.isNotEmpty
                                  ? rawName
                                  : 'Unnamed user',
                              email: email,
                              role: role,
                              stats: statsIndex.statsForUser(
                                uid: uid,
                                email: email,
                              ),
                            );
                          }).toList();

                          return _buildDirectoryList(
                            context,
                            isDark,
                            _filterAndSortEntries(entries),
                            showRoleControls: true,
                          );
                        },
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

class _DirectoryEntry {
  final String uid;
  final String displayName;
  final String email;
  final String role;
  final AdminReporterStats stats;

  const _DirectoryEntry({
    required this.uid,
    required this.displayName,
    required this.email,
    required this.role,
    required this.stats,
  });
}

class _UserDirectoryTile extends StatelessWidget {
  final _DirectoryEntry entry;
  final bool isSelf;
  final String initial;
  final AdminUserReportsNav? onViewReports;
  final AdminUserMapNav? onViewOnMap;
  final Widget? roleControl;

  const _UserDirectoryTile({
    required this.entry,
    required this.isSelf,
    required this.initial,
    required this.onViewReports,
    required this.onViewOnMap,
    this.roleControl,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final stats = entry.stats;
    final canOpenReports =
        onViewReports != null &&
        (entry.uid.isNotEmpty || entry.email.isNotEmpty);

    void openReports({bool onlyPending = false}) {
      if (!canOpenReports) return;
      onViewReports!(
        uid: entry.uid,
        email: entry.email,
        displayName: entry.displayName,
        onlyPending: onlyPending,
      );
    }

    final StatusTone rateTone = stats.approvalRate >= 0.75
        ? StatusTone.approved
        : (stats.approvalRate >= 0.40
              ? StatusTone.pending
              : StatusTone.rejected);

    final identityAndTelemetry = Expanded(
      child: InkWell(
        onTap: canOpenReports ? () => openReports() : null,
        borderRadius: BorderRadius.circular(WebDesign.radiusSm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      entry.displayName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: canOpenReports
                            ? WebDesign.brandOnSurface(isDark)
                            : null,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (canOpenReports) ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.open_in_new_rounded,
                      size: 13,
                      color: WebDesign.brandOnSurface(isDark),
                    ),
                  ],
                  if (isSelf) ...[
                    const SizedBox(width: 6),
                    const StatusChip(
                      tone: StatusTone.info,
                      label: 'You',
                      dense: true,
                    ),
                  ],
                ],
              ),
              if (entry.email.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(
                  entry.email,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: canOpenReports
                        ? WebDesign.textPrimary(isDark)
                        : null,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    message: 'Open all reports by ${entry.displayName}',
                    child: InkWell(
                      onTap: canOpenReports ? () => openReports() : null,
                      borderRadius: BorderRadius.circular(WebDesign.radiusSm),
                      child: StatusChip(
                        tone: stats.total > 0
                            ? StatusTone.info
                            : StatusTone.neutral,
                        label:
                            '${stats.total} report${stats.total == 1 ? '' : 's'}',
                        dense: true,
                      ),
                    ),
                  ),
                  if (stats.pending > 0)
                    Tooltip(
                      message:
                          'Open ${stats.pending} pending report(s) by ${entry.displayName}',
                      child: InkWell(
                        onTap: canOpenReports
                            ? () => openReports(onlyPending: true)
                            : null,
                        borderRadius: BorderRadius.circular(WebDesign.radiusSm),
                        child: StatusChip(
                          tone: StatusTone.pending,
                          label: '${stats.pending} pending',
                          dense: true,
                        ),
                      ),
                    ),
                  if (stats.decidedCount >= 1)
                    StatusChip(
                      tone: rateTone,
                      label: '${(stats.approvalRate * 100).round()}% approved',
                      dense: true,
                    ),
                  if (stats.lastSubmittedAt != null)
                    Text(
                      'Last ${formatAdminRelativeTime(stats.lastSubmittedAt)}',
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final trailingControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stats.total > 0 && onViewOnMap != null)
          IconButton(
            tooltip: 'View user reports on map',
            onPressed: () => onViewOnMap!(
              uid: entry.uid,
              email: entry.email,
              displayName: entry.displayName,
            ),
            icon: const Icon(Icons.map_outlined, size: 18),
          ),
        if (roleControl != null) ...[const SizedBox(width: 4), roleControl!],
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560;
        final mainRow = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: CircleAvatar(
                radius: 18,
                backgroundColor: entry.role == 'super_admin'
                    ? WebDesign.brand(isDark)
                    : (entry.role == 'admin'
                          ? WebDesign.approveAction
                          : WebDesign.textSecondary(isDark)),
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            const SizedBox(width: WebDesign.space3),
            identityAndTelemetry,
            if (!compact) ...[
              const SizedBox(width: WebDesign.space3),
              trailingControls,
            ],
          ],
        );

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: WebDesign.space2),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    mainRow,
                    if (stats.total > 0 && onViewOnMap != null ||
                        roleControl != null)
                      Align(
                        alignment: Alignment.centerRight,
                        child: trailingControls,
                      ),
                  ],
                )
              : mainRow,
        );
      },
    );
  }
}
