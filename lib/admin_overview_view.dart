import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'admin_forecast_metrics.dart';
import 'admin_report_query.dart';
import 'admin_shared_widgets.dart';
import 'approval_priority.dart';
import 'dpwh_standards.dart';
import 'road_hazard_marker.dart';
import 'web_components.dart';
import 'web_design.dart';

/// Modern BI municipal dashboard answering:
/// 1. What needs review now? 2. What is the intake & verification trend?
/// 3. Which defect types & hotspots need action first?
class AdminOverviewView extends StatefulWidget {
  final List<AdminReportRow> activeRows;
  final List<AdminReportRow> trashedRows;
  final Map<String, ReportPriority> priorities;
  final AdminBarangayInsightsResult barangayInsights;
  final bool isAutoAccept;
  final DateTime snapshotLoadedAt;
  final VoidCallback onNavigateQueuePending;
  final VoidCallback onNavigateQueueSlaBreached;
  final VoidCallback onNavigateQueueApproved;
  final VoidCallback onNavigateQueueRejected;
  final VoidCallback onNavigateQueueHighSeverity;
  final void Function(String defectClassName) onFilterByDefectClass;
  final VoidCallback onNavigateBarangayInsights;
  final VoidCallback onNavigateSettings;
  final void Function(LatLng center, AdminReportRow? leadReport)
  onInspectHotspot;

  const AdminOverviewView({
    super.key,
    required this.activeRows,
    required this.trashedRows,
    required this.priorities,
    required this.barangayInsights,
    required this.isAutoAccept,
    required this.snapshotLoadedAt,
    required this.onNavigateQueuePending,
    required this.onNavigateQueueSlaBreached,
    required this.onNavigateQueueApproved,
    required this.onNavigateQueueRejected,
    required this.onNavigateQueueHighSeverity,
    required this.onFilterByDefectClass,
    required this.onNavigateBarangayInsights,
    required this.onNavigateSettings,
    required this.onInspectHotspot,
  });

  @override
  State<AdminOverviewView> createState() => _AdminOverviewViewState();
}

class _AdminOverviewViewState extends State<AdminOverviewView> {
  int _rangeDays = 14;

  List<({DateTime day, int total, int approved, int pending})> _buildDailySeries(
    int daysCount,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = [
      for (int i = daysCount - 1; i >= 0; i--)
        today.subtract(Duration(days: i)),
    ];
    final totalByDay = <DateTime, int>{for (final d in days) d: 0};
    final approvedByDay = <DateTime, int>{for (final d in days) d: 0};
    final pendingByDay = <DateTime, int>{for (final d in days) d: 0};

    for (final r in widget.activeRows) {
      final ts = r.timestamp;
      if (ts == null) continue;
      final d = DateTime(ts.year, ts.month, ts.day);
      if (totalByDay.containsKey(d)) {
        totalByDay[d] = totalByDay[d]! + 1;
        if (r.status == AdminReportStatus.approved) {
          approvedByDay[d] = approvedByDay[d]! + 1;
        } else if (r.status == AdminReportStatus.pending) {
          pendingByDay[d] = pendingByDay[d]! + 1;
        }
      }
    }

    return [
      for (final d in days)
        (
          day: d,
          total: totalByDay[d] ?? 0,
          approved: approvedByDay[d] ?? 0,
          pending: pendingByDay[d] ?? 0,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final width = MediaQuery.sizeOf(context).width;

    final pending = widget.activeRows
        .where((r) => r.status == AdminReportStatus.pending)
        .toList();
    final approved = widget.activeRows
        .where((r) => r.status == AdminReportStatus.approved)
        .toList();
    final rejected = widget.activeRows
        .where((r) => r.status == AdminReportStatus.rejected)
        .toList();
    final slaBreached = pending
        .where((r) => widget.priorities[r.id]?.isSlaBreached == true)
        .length;

    final totalActive = widget.activeRows.isEmpty ? 1 : widget.activeRows.length;
    final pendingPct = (pending.length * 100 / totalActive).round();
    final approvedPct = (approved.length * 100 / totalActive).round();
    final rejectedPct = (rejected.length * 100 / totalActive).round();

    final series = _buildDailySeries(_rangeDays);
    final hotspots = computeAdminHotspots(
      widget.activeRows,
      radiusMeters: 300.0,
    ).where((h) => h.totalCount >= 2).take(5).toList();

    final hh = widget.snapshotLoadedAt.hour.toString().padLeft(2, '0');
    final mm = widget.snapshotLoadedAt.minute.toString().padLeft(2, '0');

    final kpiCards = [
      _BiKpiCard(
        title: 'Pending Review',
        value: '${pending.length}',
        badgeText: '$pendingPct% of active',
        badgeColor: const Color(0xFFD97706),
        subtitle: 'awaiting moderator check',
        onTap: widget.onNavigateQueuePending,
      ),
      _BiKpiCard(
        title: 'Urgent (>3 Days)',
        value: '$slaBreached',
        badgeText: slaBreached > 0 ? 'needs action' : 'on schedule',
        badgeColor: slaBreached > 0
            ? const Color(0xFFDC2626)
            : const Color(0xFF16A34A),
        subtitle: 'past 3-day priority window',
        onTap: widget.onNavigateQueueSlaBreached,
      ),
      _BiKpiCard(
        title: 'Live on Map',
        value: '${approved.length}',
        badgeText: '$approvedPct% verified',
        badgeColor: const Color(0xFF16A34A),
        subtitle: 'visible to motorists',
        onTap: widget.onNavigateQueueApproved,
      ),
      _BiKpiCard(
        title: 'Dismissed',
        value: '${rejected.length}',
        badgeText: '$rejectedPct% archived',
        badgeColor: WebDesign.textSecondary(isDark),
        subtitle: 'rejected or duplicate',
        onTap: widget.onNavigateQueueRejected,
      ),
    ];

    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        final layoutWidth = viewportConstraints.maxWidth.isFinite
            ? viewportConstraints.maxWidth
            : width;
        final isCompact = AdminLayout.isCompact(layoutWidth);
        return SingleChildScrollView(
          padding: AdminLayout.pagePadding(layoutWidth),
          child: CenteredMaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Clean BI Dashboard Header + Filter Bar
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: WebDesign.space3,
                    runSpacing: WebDesign.space3,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Road Hazard Dashboard',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                fontSize: isCompact ? 20 : null,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Brgy. Poblacion, Santa Maria · ${widget.activeRows.length} active reports · Refreshed $hh:$mm',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: WebDesign.textSecondary(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: WebDesign.brand(isDark),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                        ),
                        onPressed: widget.onNavigateQueuePending,
                        icon: const Icon(
                          Icons.playlist_add_check_rounded,
                          size: 18,
                        ),
                        label: Text('Review Pending (${pending.length})'),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: WebDesign.space3),

                // Filter Strip (matches BI reference top filter pills)
                AdminHorizontalFilterStrip(
                  isCompact: isCompact,
                  children: [
                    for (final days in const [7, 14, 30])
                      ChoiceChip(
                        label: Text('Last $days Days'),
                        selected: _rangeDays == days,
                        onSelected: (_) => setState(() => _rangeDays = days),
                      ),
                  ],
                ),

                SizedBox(height: AdminLayout.sectionGap(layoutWidth)),

                // Asymmetric Bento Grid: Left KPI Rail + Right Analytics Canvas
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isDesktop = constraints.maxWidth >= 980;
                    final barCard = _buildReportsBarChartCard(
                      context,
                      isDark,
                      series,
                    );
                    final stackedCard = _buildDefectStackedBarCard(
                      context,
                      isDark,
                    );
                    final areaCard = _buildSmoothAreaTrendCard(
                      context,
                      isDark,
                      series,
                    );

                    final analyticsCanvas = Column(
                      children: [
                        LayoutBuilder(
                          builder: (ctx, c) {
                            if (c.maxWidth >= 680) {
                              return IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: barCard),
                                    const SizedBox(width: WebDesign.space4),
                                    Expanded(child: stackedCard),
                                  ],
                                ),
                              );
                            }
                            return Column(
                              children: [
                                barCard,
                                const SizedBox(height: WebDesign.space4),
                                stackedCard,
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: WebDesign.space4),
                        areaCard,
                      ],
                    );

                    if (isDesktop) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 224,
                            child: Column(
                              children: [
                                for (int i = 0; i < kpiCards.length; i++) ...[
                                  kpiCards[i],
                                  if (i < kpiCards.length - 1)
                                    const SizedBox(height: WebDesign.space4),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: WebDesign.space4),
                          Expanded(child: analyticsCanvas),
                        ],
                      );
                    }

                    final Widget kpiSection =
                        (isCompact && constraints.maxWidth >= 340)
                        ? Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(child: kpiCards[0]),
                                  const SizedBox(width: 10),
                                  Expanded(child: kpiCards[1]),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(child: kpiCards[2]),
                                  const SizedBox(width: 10),
                                  Expanded(child: kpiCards[3]),
                                ],
                              ),
                            ],
                          )
                        : MetricGrid(desktopColumns: 2, children: kpiCards);

                    return Column(
                      children: [
                        kpiSection,
                        const SizedBox(height: WebDesign.space4),
                        analyticsCanvas,
                      ],
                    );
                  },
                ),

                SizedBox(height: AdminLayout.sectionGap(layoutWidth)),

                // Bottom Row: Road Defect Types (Recommended Action) + Priority Hotspots
                LayoutBuilder(
                  builder: (context, constraints) {
                    final sideBySide = constraints.maxWidth >= 960;
                    final defectCard = _buildDefectTypesCard(context, isDark);
                    final clusterCard = _buildHotspotClustersCard(
                      context,
                      isDark,
                      hotspots,
                    );
                    if (sideBySide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: defectCard),
                          const SizedBox(width: WebDesign.space4),
                          Expanded(child: clusterCard),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        defectCard,
                        const SizedBox(height: WebDesign.space4),
                        clusterCard,
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildReportsBarChartCard(
    BuildContext context,
    bool isDark,
    List<({DateTime day, int total, int approved, int pending})> series,
  ) {
    final theme = Theme.of(context);
    final maxY = series.fold<int>(
      4,
      (m, e) => e.total > m ? e.total : m,
    );
    final yInterval = math.max(1, (maxY / 4).ceil()).toDouble();
    final chartMaxY = (yInterval * 4).toDouble();
    final labelStep = _rangeDays <= 7 ? 1 : (_rangeDays <= 14 ? 2 : 5);

    return WebCard(
      padding: const EdgeInsets.all(WebDesign.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Reports Over Time',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: WebDesign.textPrimary(isDark),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Daily citizen submissions (last $_rangeDays days)',
            style: theme.textTheme.bodySmall?.copyWith(
              color: WebDesign.textSecondary(isDark),
            ),
          ),
          const SizedBox(height: WebDesign.space4),
          SizedBox(
            height: 210,
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                maxY: chartMaxY,
                minY: 0,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: yInterval,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: WebDesign.border(isDark),
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      interval: yInterval,
                      getTitlesWidget: (v, _) => Text(
                        '${v.toInt()}',
                        style: TextStyle(
                          fontSize: 11,
                          color: WebDesign.textSecondary(isDark),
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (v, _) {
                        final idx = v.toInt();
                        if (idx < 0 || idx >= series.length) {
                          return const SizedBox.shrink();
                        }
                        if (idx % labelStep != 0 && idx != series.length - 1) {
                          return const SizedBox.shrink();
                        }
                        final d = series[idx].day;
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${d.month}/${d.day}',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: WebDesign.textSecondary(isDark),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, _, rod, _) {
                      final d = series[group.x.toInt()].day;
                      return BarTooltipItem(
                        '${d.month}/${d.day}\n${rod.toY.toInt()} reports',
                        const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      );
                    },
                  ),
                ),
                barGroups: [
                  for (int i = 0; i < series.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: series[i].total.toDouble(),
                          width: _rangeDays <= 7
                              ? 20
                              : (_rangeDays <= 14 ? 13 : 7),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                          color: const Color(0xFF5B8DEF),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDefectStackedBarCard(BuildContext context, bool isDark) {
    final theme = Theme.of(context);
    final classes = DpwhStandards.allClasses;
    final pendingCounts = <int>[];
    final approvedCounts = <int>[];
    int maxTotal = 4;

    for (final cls in classes) {
      int p = 0;
      int a = 0;
      for (final r in widget.activeRows) {
        final matched = DpwhStandards.classifyByName(r.defectLabel);
        if (matched.classId == cls.classId) {
          if (r.status == AdminReportStatus.pending) p++;
          if (r.status == AdminReportStatus.approved) a++;
        }
      }
      pendingCounts.add(p);
      approvedCounts.add(a);
      if (p + a > maxTotal) maxTotal = p + a;
    }

    final yInterval = math.max(1, (maxTotal / 4).ceil()).toDouble();
    final chartMaxY = (yInterval * 4).toDouble();
    const shortLabels = ['Pothole', 'Alligator', 'Longit.', 'Transv.'];

    return WebCard(
      padding: const EdgeInsets.all(WebDesign.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Pending vs Approved by Defect',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: WebDesign.textPrimary(isDark),
                  ),
                ),
              ),
              _LegendDot(
                color: const Color(0xFFEF5350),
                label: 'Pending',
                isDark: isDark,
              ),
              const SizedBox(width: 10),
              _LegendDot(
                color: const Color(0xFF66BB6A),
                label: 'Approved',
                isDark: isDark,
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            'Queue backlog compared to live verified hazards',
            style: theme.textTheme.bodySmall?.copyWith(
              color: WebDesign.textSecondary(isDark),
            ),
          ),
          const SizedBox(height: WebDesign.space4),
          SizedBox(
            height: 210,
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                maxY: chartMaxY,
                minY: 0,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: yInterval,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: WebDesign.border(isDark),
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      interval: yInterval,
                      getTitlesWidget: (v, _) => Text(
                        '${v.toInt()}',
                        style: TextStyle(
                          fontSize: 11,
                          color: WebDesign.textSecondary(isDark),
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (v, _) {
                        final idx = v.toInt();
                        if (idx < 0 || idx >= classes.length) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            shortLabels[idx],
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: WebDesign.textSecondary(isDark),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, _, rod, _) {
                      final idx = group.x.toInt();
                      return BarTooltipItem(
                        '${classes[idx].name}\nPending: ${pendingCounts[idx]} · Approved: ${approvedCounts[idx]}',
                        const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      );
                    },
                  ),
                ),
                barGroups: [
                  for (int i = 0; i < classes.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: (pendingCounts[i] + approvedCounts[i])
                              .toDouble(),
                          width: 28,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                          rodStackItems: [
                            BarChartRodStackItem(
                              0,
                              pendingCounts[i].toDouble(),
                              const Color(0xFFEF5350),
                            ),
                            BarChartRodStackItem(
                              pendingCounts[i].toDouble(),
                              (pendingCounts[i] + approvedCounts[i])
                                  .toDouble(),
                              const Color(0xFF66BB6A),
                            ),
                          ],
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSmoothAreaTrendCard(
    BuildContext context,
    bool isDark,
    List<({DateTime day, int total, int approved, int pending})> series,
  ) {
    final theme = Theme.of(context);
    final maxY = series.fold<int>(
      4,
      (m, e) => e.total > m ? e.total : m,
    );
    final yInterval = math.max(1, (maxY / 4).ceil()).toDouble();
    final chartMaxY = (yInterval * 4).toDouble();
    final labelStep = _rangeDays <= 7 ? 1 : (_rangeDays <= 14 ? 2 : 4);

    return WebCard(
      padding: const EdgeInsets.all(WebDesign.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: WebDesign.space3,
            runSpacing: WebDesign.space1,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Submitted vs Approved Trend',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: WebDesign.textPrimary(isDark),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _LegendDot(
                    color: const Color(0xFF66BB6A),
                    label: 'Submitted',
                    isDark: isDark,
                  ),
                  const SizedBox(width: 12),
                  _LegendDot(
                    color: const Color(0xFFD85A5A),
                    label: 'Approved',
                    isDark: isDark,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: WebDesign.space4),
          SizedBox(
            height: 220,
            child: LineChart(
              LineChartData(
                minY: 0,
                maxY: chartMaxY,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: yInterval,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: WebDesign.border(isDark),
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      interval: yInterval,
                      getTitlesWidget: (v, _) => Text(
                        '${v.toInt()}',
                        style: TextStyle(
                          fontSize: 11,
                          color: WebDesign.textSecondary(isDark),
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      interval: 1,
                      getTitlesWidget: (v, _) {
                        final idx = v.toInt();
                        if (idx < 0 || idx >= series.length) {
                          return const SizedBox.shrink();
                        }
                        if (idx % labelStep != 0 && idx != series.length - 1) {
                          return const SizedBox.shrink();
                        }
                        final d = series[idx].day;
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${d.day}',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: WebDesign.textSecondary(isDark),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    isCurved: true,
                    preventCurveOverShooting: true,
                    color: const Color(0xFF66BB6A),
                    barWidth: 2.2,
                    dotData: const FlDotData(show: false),
                    belowBarData: BarAreaData(
                      show: true,
                      color: const Color(0xFF66BB6A).withValues(alpha: 0.32),
                    ),
                    spots: [
                      for (int i = 0; i < series.length; i++)
                        FlSpot(i.toDouble(), series[i].total.toDouble()),
                    ],
                  ),
                  LineChartBarData(
                    isCurved: true,
                    preventCurveOverShooting: true,
                    color: const Color(0xFFD85A5A),
                    barWidth: 2.0,
                    dotData: const FlDotData(show: false),
                    belowBarData: BarAreaData(
                      show: true,
                      color: const Color(0xFFD85A5A).withValues(alpha: 0.28),
                    ),
                    spots: [
                      for (int i = 0; i < series.length; i++)
                        FlSpot(i.toDouble(), series[i].approved.toDouble()),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDefectTypesCard(BuildContext context, bool isDark) {
    final counts = DpwhStandards.countSupportedReports(
      widget.activeRows.map((r) => r.rawData),
    );
    final supportedSum = counts.values.fold<int>(0, (a, b) => a + b);
    final legacyCount = widget.activeRows.length - supportedSum;
    final denom = widget.activeRows.isEmpty ? 1 : widget.activeRows.length;

    return WebCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeading(
            eyebrow: 'DEFECT CLASS BREAKDOWN',
            title: 'Road Defect Types',
            subtitle: 'Select any defect class to filter Review Queue records.',
          ),
          const SizedBox(height: WebDesign.space4),
          for (final cls in DpwhStandards.allClasses) ...[
            InkWell(
              borderRadius: BorderRadius.circular(WebDesign.radiusSm),
              onTap: () => widget.onFilterByDefectClass(cls.name),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        RoadDefectGlyph(
                          classId: cls.classId,
                          size: 18,
                          color: cls.color,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${cls.code} • ${cls.name}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        StatusChip(
                          tone: StatusTone.neutral,
                          label: cls.responseTime,
                          dense: true,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${counts[cls.classId] ?? 0}',
                          style: WebDesign.tabular(
                            Theme.of(context).textTheme.titleSmall ??
                                const TextStyle(),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: (counts[cls.classId] ?? 0) / denom,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(999),
                      backgroundColor: WebDesign.sunken(isDark),
                      color: cls.color,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Recommended Action: ${cls.correctiveMeasure}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        color: WebDesign.textSecondary(isDark),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
          if (legacyCount > 0) ...[
            const SizedBox(height: 6),
            InkWell(
              onTap: () => widget.onFilterByDefectClass('legacy'),
              child: Text(
                'Older / unclassified entries: $legacyCount (click to inspect)',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: WebDesign.brandOnSurface(isDark),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHotspotClustersCard(
    BuildContext context,
    bool isDark,
    List<AdminSpatialHotspot> hotspots,
  ) {
    final theme = Theme.of(context);
    return WebCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeading(
            eyebrow: 'SPATIAL CONCENTRATIONS (300 M RADIUS)',
            title: 'Recurring Defect Hotspots',
            subtitle:
                'Locations with 2+ nearby reports requiring coordinated field inspection.',
          ),
          const SizedBox(height: WebDesign.space4),
          if (hotspots.isEmpty)
            const EmptyState(
              icon: Icons.scatter_plot_outlined,
              title: 'No recurring spatial clusters',
              message:
                  'Active reports are isolated beyond 300 m. Review individual reports in the Review Queue.',
              boxed: false,
            )
          else
            for (final h in hotspots)
              Container(
                margin: const EdgeInsets.only(bottom: WebDesign.space2),
                padding: const EdgeInsets.all(WebDesign.space3),
                decoration: BoxDecoration(
                  color: WebDesign.sunken(isDark),
                  borderRadius: BorderRadius.circular(WebDesign.radiusMd),
                  border: Border.all(color: WebDesign.border(isDark)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color:
                            (h.highSeverityCount > 0
                                    ? WebDesign.danger(isDark)
                                    : WebDesign.brand(isDark))
                                .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(WebDesign.radiusSm),
                      ),
                      child: Text(
                        '${h.totalCount}',
                        style: WebDesign.tabular(
                          theme.textTheme.titleSmall?.copyWith(
                                color: h.highSeverityCount > 0
                                    ? WebDesign.danger(isDark)
                                    : WebDesign.brandOnSurface(isDark),
                              ) ??
                              const TextStyle(),
                        ),
                      ),
                    ),
                    const SizedBox(width: WebDesign.space3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${h.primaryDefect} cluster • ${h.locationLabel}',
                            style: theme.textTheme.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${h.approvedCount} approved • ${h.pendingCount} pending',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => widget.onInspectHotspot(
                        h.center,
                        h.items.isNotEmpty ? h.items.first : null,
                      ),
                      icon: const Icon(Icons.map_outlined, size: 15),
                      label: const Text('Inspect'),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _BiKpiCard extends StatelessWidget {
  final String title;
  final String value;
  final String badgeText;
  final Color badgeColor;
  final String subtitle;
  final VoidCallback onTap;

  const _BiKpiCard({
    required this.title,
    required this.value,
    required this.badgeText,
    required this.badgeColor,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return WebCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: WebDesign.space4,
        vertical: WebDesign.space4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              color: WebDesign.textSecondary(isDark),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            textAlign: TextAlign.center,
            style: WebDesign.tabular(
              theme.textTheme.headlineLarge?.copyWith(
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                    color: WebDesign.textPrimary(isDark),
                  ) ??
                  const TextStyle(fontSize: 34, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            badgeText,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: badgeColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 11,
              color: WebDesign.textSecondary(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final bool isDark;

  const _LegendDot({
    required this.color,
    required this.label,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: WebDesign.textSecondary(isDark),
          ),
        ),
      ],
    );
  }
}
