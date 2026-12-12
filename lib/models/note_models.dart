import 'package:flutter/material.dart';
import 'collection_icons.dart';

enum NoteImportance {
  unreviewed,
  important,
  unimportant,
}

enum NotesViewMode {
  list,
  horizontal,
  grid1,
  grid2,
  grid3,
}

enum NoteContentFilter {
  all,
  points,
  checklist,
  plain,
}

enum HomeCategoryTab {
  allNotes,
  impNotes,
  collections,
  vault,
}

enum VaultSecretType {
  pattern,
  number,
  text,
}

enum NoteEditorAction {
  saved,
  deleted,
  cancelled,
}

class NoteEditorResult {
  final NoteEditorAction action;
  final StickyNote? note;

  const NoteEditorResult({required this.action, this.note});
}

class NoteCollection {
  final String id;
  final String name;
  final String emoji;
  final String colorId;
  final DateTime createdAt;
  final DateTime updatedAt;

  NoteCollection({
    required this.id,
    required this.name,
    required this.emoji,
    required this.colorId,
    required this.createdAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? createdAt;

  IconData get iconData => CollectionIcons.resolve(emoji);

  NoteCollection copyWith({
    String? id,
    String? name,
    String? emoji,
    String? colorId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return NoteCollection(
      id: id ?? this.id,
      name: name ?? this.name,
      emoji: emoji ?? this.emoji,
      colorId: colorId ?? this.colorId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'emoji': emoji,
      'colorId': colorId,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory NoteCollection.fromJson(Map<String, dynamic> json) {
    final rawId = json['id']?.toString().trim();
    final id = (rawId != null && rawId.isNotEmpty)
        ? rawId
        : 'col_rec_${DateTime.now().microsecondsSinceEpoch}';
    final rawName = json['name']?.toString().trim();
    final created =
        DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
            DateTime.now();
    return NoteCollection(
      id: id,
      name: (rawName != null && rawName.isNotEmpty) ? rawName : 'Notes',
      emoji: (json['emoji']?.toString().isNotEmpty ?? false)
          ? json['emoji'].toString()
          : '📝',
      colorId: json['colorId']?.toString() ?? 'cloud',
      createdAt: created,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? created,
    );
  }
}

class StickyNote {
  final String id;
  final String title;
  final String content;
  final String collectionId;
  final String colorId;
  final NoteImportance importance;
  final int impLevel;
  final bool inVault;
  final bool pinnedToLockScreen;
  final bool pinnedHome;
  final bool pinnedInCollection;
  final double sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? swipedAt;
  final DateTime? deletedAt;

  const StickyNote({
    required this.id,
    required this.title,
    required this.content,
    required this.collectionId,
    required this.colorId,
    this.importance = NoteImportance.unreviewed,
    this.impLevel = 0,
    this.inVault = false,
    this.pinnedToLockScreen = false,
    this.pinnedHome = false,
    this.pinnedInCollection = false,
    this.sortOrder = 0.0,
    required this.createdAt,
    required this.updatedAt,
    this.swipedAt,
    this.deletedAt,
  });

  int get effectiveImpLevel => importance == NoteImportance.important
      ? (impLevel > 0 ? impLevel : 1)
      : 0;

  bool get isDeleted => deletedAt != null;

  bool get isPointsNote => NotePointParser.isPointsContent(content);

  bool get hasChecklist => NotePointParser.hasChecklistContent(content);

  bool get hasBullets => NotePointParser.hasBulletOrNumberContent(content);

  List<NotePointLine> get parsedPoints => NotePointParser.parsePoints(content);

  StickyNote copyWith({
    String? id,
    String? title,
    String? content,
    String? collectionId,
    String? colorId,
    NoteImportance? importance,
    int? impLevel,
    bool? inVault,
    bool? pinnedToLockScreen,
    bool? pinnedHome,
    bool? pinnedInCollection,
    double? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? swipedAt,
    bool clearSwipedAt = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    final nextInVault = inVault ?? this.inVault;
    final nextColId = collectionId ?? this.collectionId;
    final colChanged = nextColId != this.collectionId;
    return StickyNote(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      collectionId: nextColId,
      colorId: colorId ?? this.colorId,
      importance: importance ?? this.importance,
      impLevel: impLevel ?? this.impLevel,
      inVault: nextInVault,
      pinnedToLockScreen:
          nextInVault ? false : (pinnedToLockScreen ?? this.pinnedToLockScreen),
      pinnedHome: nextInVault ? false : (pinnedHome ?? this.pinnedHome),
      pinnedInCollection: nextInVault
          ? false
          : (pinnedInCollection ??
              (colChanged ? false : this.pinnedInCollection)),
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      swipedAt: clearSwipedAt ? null : (swipedAt ?? this.swipedAt),
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'content': content,
      'collectionId': collectionId,
      'colorId': colorId,
      'importance': importance.name,
      'impLevel': effectiveImpLevel,
      'inVault': inVault,
      'pinnedToLockScreen': inVault ? false : pinnedToLockScreen,
      'pinnedHome': inVault ? false : pinnedHome,
      'pinnedInCollection': inVault ? false : pinnedInCollection,
      'sortOrder': sortOrder,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'swipedAt': swipedAt?.toIso8601String(),
      'deletedAt': deletedAt?.toIso8601String(),
    };
  }

  factory StickyNote.fromJson(
    Map<String, dynamic> json, {
    double fallbackSortOrder = 0.0,
  }) {
    final rawId = json['id']?.toString().trim();
    final id = (rawId != null && rawId.isNotEmpty)
        ? rawId
        : 'note_rec_${DateTime.now().microsecondsSinceEpoch}';
    final impStr = json['importance']?.toString() ?? 'unreviewed';
    final importance = NoteImportance.values.firstWhere(
      (e) => e.name == impStr,
      orElse: () => NoteImportance.unreviewed,
    );
    final rawLevel = json['impLevel'];
    final parsedLevel = rawLevel is num
        ? rawLevel.toInt()
        : (importance == NoteImportance.important ? 1 : 0);
    final rawSort = json['sortOrder'];
    final sortOrder =
        rawSort is num ? rawSort.toDouble() : fallbackSortOrder;
    return StickyNote(
      id: id,
      title: json['title']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      collectionId: json['collectionId']?.toString() ?? '',
      colorId: json['colorId']?.toString() ?? 'cloud',
      importance: importance,
      impLevel: importance == NoteImportance.important
          ? (parsedLevel > 0 ? parsedLevel : 1)
          : 0,
      inVault: json['inVault'] == true,
      pinnedToLockScreen:
          json['inVault'] != true && json['pinnedToLockScreen'] == true,
      pinnedHome: json['inVault'] != true && json['pinnedHome'] == true,
      pinnedInCollection:
          json['inVault'] != true && json['pinnedInCollection'] == true,
      sortOrder: sortOrder,
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
              DateTime.now(),
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
              DateTime.now(),
      swipedAt: json['swipedAt'] != null
          ? DateTime.tryParse(json['swipedAt'].toString())
          : null,
      deletedAt: json['deletedAt'] != null
          ? DateTime.tryParse(json['deletedAt'].toString())
          : null,
    );
  }
}

class NotePointLine {
  final int sourceLineIndex;
  final String marker;
  final String text;
  final bool isChecked;
  final bool isChecklist;

  const NotePointLine({
    required this.sourceLineIndex,
    required this.marker,
    required this.text,
    this.isChecked = false,
    this.isChecklist = false,
  });
}

class NotePointParser {
  NotePointParser._();

  static final RegExp _bulletRegex = RegExp(r'^(?:[-*]\s+|•\s*)(.*)$');
  static final RegExp _numberedRegex = RegExp(r'^(\d+[.)])\s+(.*)$');
  static final RegExp _checkRegex = RegExp(r'^\[([ xX])\](?:\s+(.*))?$');

  static bool isPointsContent(String content) {
    final lines = content
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return false;
    var pointCount = 0;
    for (final line in lines) {
      if (_bulletRegex.hasMatch(line) ||
          _numberedRegex.hasMatch(line) ||
          _checkRegex.hasMatch(line)) {
        pointCount++;
      }
    }
    return pointCount >= 2 || (lines.length == 1 && pointCount == 1);
  }

  static bool hasChecklistContent(String content) {
    for (final raw in content.split('\n')) {
      final line = raw.trim();
      if (line.isNotEmpty && _checkRegex.hasMatch(line)) {
        return true;
      }
    }
    return false;
  }

  static bool hasBulletOrNumberContent(String content) {
    for (final raw in content.split('\n')) {
      final line = raw.trim();
      if (line.isNotEmpty &&
          (_bulletRegex.hasMatch(line) || _numberedRegex.hasMatch(line))) {
        return true;
      }
    }
    return false;
  }

  static bool matchesContentFilter(StickyNote note, NoteContentFilter filter) {
    switch (filter) {
      case NoteContentFilter.all:
        return true;
      case NoteContentFilter.points:
        return note.hasBullets;
      case NoteContentFilter.checklist:
        return note.hasChecklist;
      case NoteContentFilter.plain:
        return !note.isPointsNote && !note.hasChecklist && !note.hasBullets;
    }
  }

  static List<NotePointLine> parsePoints(String content) {
    final rawLines = content.split('\n');
    final result = <NotePointLine>[];
    var displayNum = 0;
    for (var i = 0; i < rawLines.length; i++) {
      final line = rawLines[i].trim();
      if (line.isEmpty) continue;

      final checkMatch = _checkRegex.firstMatch(line);
      if (checkMatch != null) {
        final checked = checkMatch.group(1)?.toLowerCase() == 'x';
        result.add(NotePointLine(
          sourceLineIndex: i,
          marker: checked ? '✓' : '',
          text: (checkMatch.group(2) ?? '').trim(),
          isChecked: checked,
          isChecklist: true,
        ));
        continue;
      }

      final numMatch = _numberedRegex.firstMatch(line);
      if (numMatch != null) {
        displayNum++;
        result.add(NotePointLine(
          sourceLineIndex: i,
          marker: '$displayNum.',
          text: (numMatch.group(2) ?? '').trim(),
        ));
        continue;
      }

      final bulletMatch = _bulletRegex.firstMatch(line);
      if (bulletMatch != null) {
        result.add(NotePointLine(
          sourceLineIndex: i,
          marker: '•',
          text: (bulletMatch.group(1) ?? '').trim(),
        ));
        continue;
      }

      result.add(NotePointLine(
        sourceLineIndex: i,
        marker: '•',
        text: line,
      ));
    }
    return result;
  }

  /// Toggles `[ ]` <-> `[x]` on the given raw line index.
  static String toggleChecklistLine(String content, int sourceLineIndex) {
    final lines = content.split('\n');
    if (sourceLineIndex < 0 || sourceLineIndex >= lines.length) return content;
    final trimmed = lines[sourceLineIndex].trimLeft();
    final indent =
        lines[sourceLineIndex].substring(0, lines[sourceLineIndex].length - trimmed.length);
    final match = _checkRegex.firstMatch(trimmed);
    if (match == null) return content;
    final wasChecked = match.group(1)?.toLowerCase() == 'x';
    final rest = match.group(2) ?? '';
    lines[sourceLineIndex] =
        '$indent[${wasChecked ? ' ' : 'x'}]${rest.isEmpty ? '' : ' $rest'}';
    return lines.join('\n');
  }
}

class VaultPasswordEntry {
  final String id;
  final String title;
  final String subtitle;
  final VaultSecretType type;
  final List<int> patternPoints;
  final String secretValue;
  final String colorId;
  final DateTime createdAt;
  final DateTime updatedAt;

  const VaultPasswordEntry({
    required this.id,
    required this.title,
    this.subtitle = '',
    required this.type,
    this.patternPoints = const [],
    this.secretValue = '',
    this.colorId = 'violet',
    required this.createdAt,
    required this.updatedAt,
  });

  VaultPasswordEntry copyWith({
    String? id,
    String? title,
    String? subtitle,
    VaultSecretType? type,
    List<int>? patternPoints,
    String? secretValue,
    String? colorId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return VaultPasswordEntry(
      id: id ?? this.id,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      type: type ?? this.type,
      patternPoints: patternPoints ?? this.patternPoints,
      secretValue: secretValue ?? this.secretValue,
      colorId: colorId ?? this.colorId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'subtitle': subtitle,
      'type': type.name,
      'patternPoints': patternPoints,
      'secretValue': secretValue,
      'colorId': colorId,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory VaultPasswordEntry.fromJson(Map<String, dynamic> json) {
    final rawId = json['id']?.toString().trim();
    final id = (rawId != null && rawId.isNotEmpty)
        ? rawId
        : 'vpwd_rec_${DateTime.now().microsecondsSinceEpoch}';
    final typeStr = json['type']?.toString() ?? 'pattern';
    final type = VaultSecretType.values.firstWhere(
      (e) => e.name == typeStr,
      orElse: () => VaultSecretType.pattern,
    );
    final rawPts = (json['patternPoints'] is List)
        ? (json['patternPoints'] as List<dynamic>)
        : const [];
    final parsedPts = <int>[];
    for (final p in rawPts) {
      if (p is num) {
        final v = p.toInt();
        if (v >= 0 && v <= 8) parsedPts.add(v);
      }
    }
    return VaultPasswordEntry(
      id: id,
      title: json['title']?.toString() ?? '',
      subtitle: json['subtitle']?.toString() ?? '',
      type: type,
      patternPoints: parsedPts,
      secretValue: json['secretValue']?.toString() ?? '',
      colorId: json['colorId']?.toString() ?? 'violet',
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
              DateTime.now(),
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
              DateTime.now(),
    );
  }
}

class SwipeRecord {
  final String noteId;
  final NoteImportance previousImportance;
  final int previousImpLevel;
  final DateTime? previousSwipedAt;
  final NoteImportance newImportance;
  final int newImpLevel;

  const SwipeRecord({
    required this.noteId,
    required this.previousImportance,
    this.previousImpLevel = 0,
    required this.previousSwipedAt,
    required this.newImportance,
    this.newImpLevel = 0,
  });
}

/// Formats a compact human-friendly date/time string for a note's `updatedAt`.
String formatNoteEditedTime(DateTime dt) {
  final local = dt.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final targetDay = DateTime(local.year, local.month, local.day);
  final diffDays = today.difference(targetDay).inDays;

  final hour24 = local.hour;
  final hour12 = hour24 == 0 ? 12 : (hour24 > 12 ? hour24 - 12 : hour24);
  final minStr = local.minute.toString().padLeft(2, '0');
  final amPm = hour24 >= 12 ? 'PM' : 'AM';
  final timeStr = '$hour12:$minStr $amPm';

  if (diffDays == 0) return 'Today, $timeStr';
  if (diffDays == 1) return 'Yesterday, $timeStr';

  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final monthStr = months[local.month - 1];
  final yearPart = local.year == now.year ? '' : ' ${local.year}';
  return '${local.day} $monthStr$yearPart, $timeStr';
}
