import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../theme/app_theme.dart';

enum AllNotesStatusFilter {
  all,
  unreviewed,
  unimportant,
}

extension NotesViewModeUi on NotesViewMode {
  String get shortLabel {
    switch (this) {
      case NotesViewMode.list:
        return 'Listing';
      case NotesViewMode.horizontal:
        return 'Horizontal';
      case NotesViewMode.grid1:
        return '1 Col';
      case NotesViewMode.grid2:
        return '2 Col';
      case NotesViewMode.grid3:
        return '3 Col';
    }
  }

  String get menuLabel {
    switch (this) {
      case NotesViewMode.list:
        return 'Listing View';
      case NotesViewMode.horizontal:
        return 'Horizontal Scroll';
      case NotesViewMode.grid1:
        return '1 Column';
      case NotesViewMode.grid2:
        return '2 Columns';
      case NotesViewMode.grid3:
        return '3 Columns';
    }
  }

  IconData get icon {
    switch (this) {
      case NotesViewMode.list:
        return Icons.view_agenda_outlined;
      case NotesViewMode.horizontal:
        return Icons.view_carousel_outlined;
      case NotesViewMode.grid1:
        return Icons.crop_portrait_rounded;
      case NotesViewMode.grid2:
        return Icons.grid_view_rounded;
      case NotesViewMode.grid3:
        return Icons.view_module_rounded;
    }
  }
}

extension NoteContentFilterUi on NoteContentFilter {
  String get label {
    switch (this) {
      case NoteContentFilter.all:
        return 'All Types';
      case NoteContentFilter.points:
        return 'Points';
      case NoteContentFilter.checklist:
        return 'Checkbox';
      case NoteContentFilter.plain:
        return 'Plain Text';
    }
  }

  IconData get icon {
    switch (this) {
      case NoteContentFilter.all:
        return Icons.filter_list_rounded;
      case NoteContentFilter.points:
        return Icons.format_list_bulleted_rounded;
      case NoteContentFilter.checklist:
        return Icons.check_box_outlined;
      case NoteContentFilter.plain:
        return Icons.notes_rounded;
    }
  }
}

class NotesFilterAndViewBar extends StatelessWidget {
  final AllNotesStatusFilter? statusFilter;
  final ValueChanged<AllNotesStatusFilter>? onStatusChanged;
  final int totalCount;
  final int inboxCount;
  final int laterCount;

  final NoteContentFilter contentFilter;
  final ValueChanged<NoteContentFilter> onContentChanged;
  final int pointsCount;
  final int checklistCount;
  final int plainCount;

  final NotesViewMode viewMode;
  final ValueChanged<NotesViewMode> onViewModeChanged;

  const NotesFilterAndViewBar({
    super.key,
    this.statusFilter,
    this.onStatusChanged,
    this.totalCount = 0,
    this.inboxCount = 0,
    this.laterCount = 0,
    required this.contentFilter,
    required this.onContentChanged,
    required this.pointsCount,
    required this.checklistCount,
    required this.plainCount,
    required this.viewMode,
    required this.onViewModeChanged,
  });

  String _statusLabel(AllNotesStatusFilter f) {
    switch (f) {
      case AllNotesStatusFilter.all:
        return 'All ($totalCount)';
      case AllNotesStatusFilter.unreviewed:
        return 'Inbox ($inboxCount)';
      case AllNotesStatusFilter.unimportant:
        return 'Later ($laterCount)';
    }
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (statusFilter != null && onStatusChanged != null)
                PopupMenuButton<AllNotesStatusFilter>(
                  key: const Key('status_filter_dropdown'),
                  color: canvasBg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  onSelected: onStatusChanged,
                  itemBuilder: (_) => [
                    for (final f in AllNotesStatusFilter.values)
                      PopupMenuItem<AllNotesStatusFilter>(
                        value: f,
                        child: Row(
                          children: [
                            Icon(
                              f == statusFilter
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded,
                              size: 17,
                              color: f == statusFilter
                                  ? AppColors.impGreen
                                  : inkSecondary,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              _statusLabel(f),
                              style: TextStyle(
                                fontWeight: f == statusFilter
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: inkPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  child: _DropdownPill(
                    icon: Icons.layers_outlined,
                    label: _statusLabel(statusFilter!),
                    active: statusFilter != AllNotesStatusFilter.all,
                    softBg: softBg,
                    inkPrimary: inkPrimary,
                    inkSecondary: inkSecondary,
                    borderSubtle: borderSubtle,
                  ),
                ),
              PopupMenuButton<NoteContentFilter>(
                key: const Key('content_filter_dropdown'),
                color: canvasBg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                onSelected: onContentChanged,
                itemBuilder: (_) {
                  final counts = {
                    NoteContentFilter.all:
                        pointsCount + checklistCount + plainCount,
                    NoteContentFilter.points: pointsCount,
                    NoteContentFilter.checklist: checklistCount,
                    NoteContentFilter.plain: plainCount,
                  };
                  return [
                    for (final f in NoteContentFilter.values)
                      PopupMenuItem<NoteContentFilter>(
                        key: Key('content_filter_opt_${f.name}'),
                        value: f,
                        child: Row(
                          children: [
                            Icon(
                              f.icon,
                              size: 18,
                              color: f == contentFilter
                                  ? AppColors.vaultIndigo
                                  : inkSecondary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                f.label,
                                style: TextStyle(
                                  fontWeight: f == contentFilter
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: inkPrimary,
                                ),
                              ),
                            ),
                            Text(
                              '${counts[f] ?? 0}',
                              style: TextStyle(
                                fontSize: 12,
                                color: inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ];
                },
                child: _DropdownPill(
                  icon: contentFilter.icon,
                  label: contentFilter.label,
                  active: contentFilter != NoteContentFilter.all,
                  softBg: softBg,
                  inkPrimary: inkPrimary,
                  inkSecondary: inkSecondary,
                  borderSubtle: borderSubtle,
                ),
              ),
            ],
          ),
          PopupMenuButton<NotesViewMode>(
            key: const Key('view_mode_dropdown'),
            color: canvasBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            onSelected: onViewModeChanged,
            itemBuilder: (_) => [
              for (final mode in NotesViewMode.values)
                PopupMenuItem<NotesViewMode>(
                  key: Key('view_mode_opt_${mode.name}'),
                  value: mode,
                  child: Row(
                    children: [
                      Icon(
                        mode.icon,
                        size: 18,
                        color:
                            mode == viewMode ? AppColors.impGreen : inkSecondary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          mode.menuLabel,
                          style: TextStyle(
                            fontWeight: mode == viewMode
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: inkPrimary,
                          ),
                        ),
                      ),
                      if (mode == viewMode)
                        const Icon(
                          Icons.check_rounded,
                          size: 17,
                          color: AppColors.impGreen,
                        ),
                    ],
                  ),
                ),
            ],
            child: _DropdownPill(
              icon: viewMode.icon,
              label: viewMode.shortLabel,
              active: viewMode != NotesViewMode.grid2,
              softBg: softBg,
              inkPrimary: inkPrimary,
              inkSecondary: inkSecondary,
              borderSubtle: borderSubtle,
            ),
          ),
        ],
      ),
    );
  }
}

class _DropdownPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color softBg;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color borderSubtle;

  const _DropdownPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.softBg,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.borderSubtle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: active ? inkPrimary.withOpacity(0.10) : softBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active ? inkPrimary.withOpacity(0.45) : borderSubtle,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 15.5,
            color: active ? inkPrimary : inkSecondary,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
              color: active ? inkPrimary : inkSecondary,
            ),
          ),
          const SizedBox(width: 3),
          Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 16,
            color: active ? inkPrimary : inkSecondary,
          ),
        ],
      ),
    );
  }
}
