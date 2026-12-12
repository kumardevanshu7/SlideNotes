import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../services/pro_access.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';

class InsightsAnalyticsPanel extends StatelessWidget {
  final NotesStore store;
  final bool hasPro;
  final VoidCallback onRequestHeatmapPro;
  final VoidCallback? onOpenSmartSlide;

  const InsightsAnalyticsPanel({
    super.key,
    required this.store,
    required this.hasPro,
    required this.onRequestHeatmapPro,
    this.onOpenSmartSlide,
  });

  static String formatDuration(int totalSeconds) {
    if (totalSeconds <= 0) return '0m';
    final hours = totalSeconds ~/ 3600;
    final mins = (totalSeconds % 3600) ~/ 60;
    if (hours > 0) return '${hours}h ${mins}m';
    if (mins > 0) return '${mins}m';
    return '${totalSeconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    final streak = store.currentStreakDays;
    final bestStreak = store.bestStreakDays;
    final todaySecs = store.todayActiveSeconds;
    final weekSecs = store.weekActiveSeconds;
    final totalSecs = store.totalActiveSeconds;
    final last7 = store.lastNDaysActiveSeconds(7);
    final heatmapCounts = store.activityHeatmapCounts;

    final publicNotes = store.publicNotes;
    final totalPublic = publicNotes.length;
    final reviewedCount = publicNotes
        .where((n) => n.importance != NoteImportance.unreviewed)
        .length;
    final triagePct =
        totalPublic > 0 ? ((reviewedCount / totalPublic) * 100).round() : 0;

    final impNotes = store.importantNotes;
    final impSharePct =
        reviewedCount > 0 ? ((impNotes.length / reviewedCount) * 100).round() : 0;
    final lvl1 = impNotes.where((n) => n.effectiveImpLevel == 1).length;
    final lvl2 = impNotes.where((n) => n.effectiveImpLevel == 2).length;
    final lvl3 = impNotes.where((n) => n.effectiveImpLevel >= 3).length;
    final dueSlideCount = store.smartDueDeckNotes().length;

    // Checklist completion metrics across active notes
    var totalChecks = 0;
    var doneChecks = 0;
    for (final n in publicNotes) {
      for (final pt in n.parsedPoints) {
        if (pt.isChecklist) {
          totalChecks++;
          if (pt.isChecked) doneChecks++;
        }
      }
    }
    final checkPct =
        totalChecks > 0 ? ((doneChecks / totalChecks) * 100).round() : 0;

    // Weekly average & best focus day
    final activeDays7 = last7.where((s) => s > 0).length;
    final avgWeekSecs = activeDays7 > 0 ? (weekSecs ~/ activeDays7) : 0;

    // Top Collections distribution
    final colStats = <_ColMetric>[];
    for (final c in store.collections) {
      final count = publicNotes.where((n) => n.collectionId == c.id).length;
      if (count > 0) {
        colStats.add(_ColMetric(collection: c, count: count));
      }
    }
    colStats.sort((a, b) => b.count.compareTo(a.count));
    final topCols = colStats.take(4).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Streak & Time Spent Cards
        Row(
          children: [
            Expanded(
              child: Container(
                key: const Key('analytics_streak_card'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: softBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withOpacity(0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.local_fire_department_rounded,
                            size: 20,
                            color: Color(0xFFF59E0B),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          'Best ${bestStreak}d',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: inkSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${streak}d Streak',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${store.todayActionsCount} actions today',
                      style: TextStyle(fontSize: 11.5, color: inkSecondary),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                key: const Key('analytics_time_card'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: softBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: AppColors.impGreen.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.timer_outlined,
                            size: 19,
                            color: AppColors.impGreen,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '7d: ${formatDuration(weekSecs)}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: inkSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      formatDuration(todaySecs),
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Today · All-time ${formatDuration(totalSecs)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: inkSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // 2. Last 7 Days Time Bars & Smart Resurface Summary
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: softBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '7-Day Focus Time & IMP Levels',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: inkPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.impGreen.withOpacity(0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$dueSlideCount due in Slide',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.impGreen,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _WeeklyTimeBars(secondsPerDay: last7),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Avg ${formatDuration(avgWeekSecs)}/day ($activeDays7/7 active days)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: inkSecondary),
                    ),
                  ),
                  if (onOpenSmartSlide != null && dueSlideCount > 0)
                    GestureDetector(
                      onTap: onOpenSmartSlide,
                      child: const Text(
                        'Review Due →',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.impGreen,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _MiniStatTag(
                      label: 'IMP 1×',
                      count: '$lvl1',
                      color: const Color(0xFF34D378),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MiniStatTag(
                      label: 'IMP 2×',
                      count: '$lvl2',
                      color: const Color(0xFF16A34A),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MiniStatTag(
                      label: 'IMP 3×+',
                      count: '$lvl3',
                      color: const Color(0xFF059669),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // 2b. Productivity Health, Checklist Mastery & Collection Breakdown
        Container(
          key: const Key('analytics_health_card'),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: softBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Note Habits & Completion',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: inkPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$impSharePct% IMP rate',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.impGold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _MetricBarRow(
                label: 'Inbox Triaged',
                valueText: '$reviewedCount / $totalPublic ($triagePct%)',
                fraction: totalPublic > 0 ? reviewedCount / totalPublic : 0,
                color: AppColors.vaultIndigo,
                inkPrimary: inkPrimary,
                inkSecondary: inkSecondary,
              ),
              const SizedBox(height: 10),
              _MetricBarRow(
                label: 'Checklist Tasks Done',
                valueText: totalChecks > 0
                    ? '$doneChecks / $totalChecks ($checkPct%)'
                    : 'No checklists yet',
                fraction: totalChecks > 0 ? doneChecks / totalChecks : 0,
                color: AppColors.impGreen,
                inkPrimary: inkPrimary,
                inkSecondary: inkSecondary,
              ),
              if (topCols.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'Notes by Collection',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                for (final metric in topCols)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      children: [
                        Icon(
                          metric.collection.iconData,
                          size: 14,
                          color: AppColors.paletteOf(
                            context,
                            metric.collection.colorId,
                          ).foldColor,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            metric.collection.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: inkPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 68,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: totalPublic > 0
                                  ? (metric.count / totalPublic).clamp(0.05, 1.0)
                                  : 0,
                              minHeight: 6,
                              backgroundColor: borderSubtle,
                              color: AppColors.paletteOf(
                                context,
                                metric.collection.colorId,
                              ).foldColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${metric.count}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // 3. GitHub-Style Activity Heatmap (Pro Locked for non-admin!)
        GestureDetector(
          key: const Key('analytics_heatmap_card'),
          onTap: hasPro ? null : onRequestHeatmapPro,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Activity Heatmap (16 Weeks)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                    if (!hasPro) ...[
                      const SizedBox(width: 8),
                      const ProBadgePill(compact: true),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  hasPro
                      ? 'Notes created, edited, checked & triaged per day'
                      : 'Track daily consistency & visual contribution streaks',
                  style: TextStyle(fontSize: 12, color: inkSecondary),
                ),
                const SizedBox(height: 14),
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: hasPro ? 1.0 : 0.25,
                      child: _ActivityHeatmapGrid(
                        countsByDay: heatmapCounts,
                      ),
                    ),
                    if (!hasPro)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Container(
                          key: const Key('heatmap_pro_lock'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.canvasOf(context).withOpacity(0.92),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: const Color(0xFFF59E0B).withOpacity(0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.lock_outline_rounded,
                                size: 18,
                                color: Color(0xFFF59E0B),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Pro Heatmap',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: inkPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      'Less',
                      style: TextStyle(fontSize: 10.5, color: inkSecondary),
                    ),
                    const SizedBox(width: 6),
                    for (final lvl in [0, 1, 2, 4])
                      Container(
                        margin: const EdgeInsets.only(right: 4),
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: _heatmapColor(context, lvl),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    const SizedBox(width: 2),
                    Text(
                      'More',
                      style: TextStyle(fontSize: 10.5, color: inkSecondary),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static Color _heatmapColor(BuildContext context, int count) {
    final dark = AppColors.isDark(context);
    if (count <= 0) {
      return dark ? const Color(0xFF232532) : const Color(0xFFE6E8EF);
    }
    if (count == 1) {
      return dark ? const Color(0xFF15472B) : const Color(0xFFBBF7D0);
    }
    if (count <= 3) {
      return dark ? const Color(0xFF16A34A) : const Color(0xFF4ADE80);
    }
    return dark ? const Color(0xFF22C55E) : const Color(0xFF15803D);
  }
}

class _WeeklyTimeBars extends StatelessWidget {
  final List<int> secondsPerDay;

  const _WeeklyTimeBars({required this.secondsPerDay});

  @override
  Widget build(BuildContext context) {
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final maxSecs = secondsPerDay.fold(60, (m, v) => v > m ? v : m);
    final now = DateTime.now();
    const dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List.generate(secondsPerDay.length, (i) {
        final d = DateTime(
          now.year,
          now.month,
          now.day - (secondsPerDay.length - 1 - i),
        );
        final val = secondsPerDay[i];
        final frac = (val / maxSecs).clamp(0.08, 1.0);
        return Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 44,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: 14,
                    height: 44 * frac,
                    decoration: BoxDecoration(
                      color: val > 0
                          ? AppColors.impGreen
                          : AppColors.borderSubtleOf(context),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                dayLetters[d.weekday - 1],
                style: TextStyle(fontSize: 10.5, color: inkSecondary),
              ),
            ],
          ),
        );
      }),
    );
  }
}

class _ActivityHeatmapGrid extends StatelessWidget {
  final Map<String, int> countsByDay;

  const _ActivityHeatmapGrid({required this.countsByDay});

  @override
  Widget build(BuildContext context) {
    const weeks = 16;
    const daysPerWeek = 7;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final endOffset = DateTime.sunday - today.weekday;
    final gridEnd = DateTime(today.year, today.month, today.day + endOffset);
    const totalCells = weeks * daysPerWeek;
    final gridStart = DateTime(
      gridEnd.year,
      gridEnd.month,
      gridEnd.day - (totalCells - 1),
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: List.generate(weeks, (w) {
          return Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Column(
              children: List.generate(daysPerWeek, (d) {
                final cellDate = DateTime(
                  gridStart.year,
                  gridStart.month,
                  gridStart.day + (w * daysPerWeek + d),
                );
                final isFuture = cellDate.isAfter(today);
                final key = NotesStore.dayKeyFor(cellDate);
                final count = isFuture ? 0 : (countsByDay[key] ?? 0);

                return Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: isFuture
                        ? Colors.transparent
                        : InsightsAnalyticsPanel._heatmapColor(context, count),
                    borderRadius: BorderRadius.circular(3),
                  ),
                );
              }),
            ),
          );
        }),
      ),
    );
  }
}

class _MiniStatTag extends StatelessWidget {
  final String label;
  final String count;
  final Color color;

  const _MiniStatTag({
    required this.label,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            count,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _ColMetric {
  final NoteCollection collection;
  final int count;

  const _ColMetric({required this.collection, required this.count});
}

class _MetricBarRow extends StatelessWidget {
  final String label;
  final String valueText;
  final double fraction;
  final Color color;
  final Color inkPrimary;
  final Color inkSecondary;

  const _MetricBarRow({
    required this.label,
    required this.valueText,
    required this.fraction,
    required this.color,
    required this.inkPrimary,
    required this.inkSecondary,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: inkPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: inkSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: LinearProgressIndicator(
            value: fraction.clamp(0.0, 1.0),
            minHeight: 7,
            backgroundColor: AppColors.borderSubtleOf(context),
            color: color,
          ),
        ),
      ],
    );
  }
}
