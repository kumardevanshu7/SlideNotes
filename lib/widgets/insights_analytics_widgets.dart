import 'package:flutter/material.dart';
import '../services/pro_access.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';

class InsightsAnalyticsPanel extends StatelessWidget {
  final NotesStore store;
  final bool hasPro;
  final VoidCallback onRequestHeatmapPro;

  const InsightsAnalyticsPanel({
    super.key,
    required this.store,
    required this.hasPro,
    required this.onRequestHeatmapPro,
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

    final impNotes = store.importantNotes;
    final lvl1 = impNotes.where((n) => n.effectiveImpLevel == 1).length;
    final lvl2 = impNotes.where((n) => n.effectiveImpLevel == 2).length;
    final lvl3 = impNotes.where((n) => n.effectiveImpLevel >= 3).length;
    final dueSlideCount = store.smartDueDeckNotes().length;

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
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MiniStatTag(
                    label: 'IMP 1×: $lvl1',
                    color: const Color(0xFF34D378),
                  ),
                  _MiniStatTag(
                    label: 'IMP 2×: $lvl2',
                    color: const Color(0xFF16A34A),
                  ),
                  _MiniStatTag(
                    label: 'IMP 3×+: $lvl3',
                    color: const Color(0xFF059669),
                  ),
                ],
              ),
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
        final d = now.subtract(Duration(days: secondsPerDay.length - 1 - i));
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
    final gridEnd = today.add(Duration(days: endOffset));
    const totalCells = weeks * daysPerWeek;
    final gridStart = gridEnd.subtract(const Duration(days: totalCells - 1));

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
                final cellDate =
                    gridStart.add(Duration(days: w * daysPerWeek + d));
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
  final Color color;

  const _MiniStatTag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.16),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
