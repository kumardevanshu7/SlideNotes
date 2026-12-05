import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../state/notes_store.dart';

/// Bridges pinned checklist previews to an ongoing Android Lock Screen
/// notification (`Notification.VISIBILITY_PUBLIC`).
class LockScreenService {
  LockScreenService._();

  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/lockscreen');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String> updatePinnedNote(StickyNote note) async {
    if (!_isAndroid || note.inVault || note.isDeleted) return 'SKIPPED';
    final points =
        note.parsedPoints.where((p) => p.isChecklist).toList(growable: false);
    if (points.isEmpty) {
      await clearPinnedPreview();
      return 'CLEARED';
    }
    final doneCount = points.where((p) => p.isChecked).length;
    final ordered = [
      ...points.where((p) => !p.isChecked),
      ...points.where((p) => p.isChecked),
    ];
    final items = ordered
        .take(6)
        .map((p) => {'text': p.text, 'checked': p.isChecked})
        .toList(growable: false);

    try {
      final res = await _channel.invokeMethod<String>(
        'updateLockScreenChecklist',
        {
          'title': note.title.isEmpty ? 'Checklist' : note.title,
          'doneCount': doneCount,
          'totalCount': points.length,
          'remainingCount': points.length - doneCount,
          'items': items,
        },
      );
      return res ?? 'OK';
    } catch (_) {
      return 'UNSUPPORTED';
    }
  }

  static Future<void> clearPinnedPreview() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('clearLockScreenChecklist');
    } catch (_) {}
  }

  static Future<bool> requestNotificationPermission() async {
    if (!_isAndroid) return false;
    try {
      final ok =
          await _channel.invokeMethod<bool>('requestNotificationPermission');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openNotificationSettings() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('openNotificationSettings');
    } catch (_) {}
  }

  /// Keeps the Android lock screen synced with whichever non-Vault checklist
  /// note is currently pinned for Pro users; clears cleanly otherwise.
  static Future<String> syncPinnedFromStore(
    NotesStore store, {
    required bool hasPro,
  }) async {
    if (!_isAndroid) return 'SKIPPED';
    if (!hasPro) {
      await clearPinnedPreview();
      return 'CLEARED';
    }
    final pinned = store.pinnedLockScreenNote;
    if (pinned == null) {
      await clearPinnedPreview();
      return 'CLEARED';
    }
    return updatePinnedNote(pinned);
  }
}
