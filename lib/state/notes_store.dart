import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/collection_icons.dart';
import '../models/note_models.dart';
import '../services/security_bridge.dart';
import '../services/vault_crypto.dart';

enum PinToggleStatus {
  pinned,
  unpinned,
  limitReached,
  proRequired,
  notFound,
}

class NotesStore extends ChangeNotifier {
  static const int maxFreeHomePins = 2;
  static const int maxProHomePins = 5;
  static const int maxProCollectionPins = 5;
  // v2 keys (single atomic public document + encrypted vault blob + PBKDF2 PIN meta)
  static const String _publicDocKey = 'slide_notes_public_v2';
  static const String _vaultBlobKey = 'slide_notes_vault_blob_v2';
  static const String _pinMetaKey = 'slide_notes_pin_meta_v2';
  static const String _wrappedKeyKey = 'slide_notes_hw_wrapped_key_v2';
  static const String _settingsKey = 'slide_notes_settings_v2';
  static const String _activeAccountKey = 'slide_notes_active_account_uid_v1';
  static const String _guestClaimedKey = 'slide_notes_guest_claimed_by_v1';

  // Legacy v1 keys (read once for migration, then deleted)
  static const String _v1NotesKey = 'slide_notes_items_v1';
  static const String _v1CollectionsKey = 'slide_notes_collections_v1';
  static const String _v1VaultPinKey = 'slide_notes_vault_pin_v1';
  static const String _v1VaultPasswordsKey = 'slide_notes_vault_passwords_v1';
  static const String _v1SeededKey = 'slide_notes_seeded_v1';
  static const String _v1DarkModeKey = 'slide_notes_dark_mode_v1';
  static const String _v1FirstLaunchKey = 'slide_notes_first_launch_ms_v1';
  static const String _v1LastPromptKey = 'slide_notes_last_prompt_ms_v1';

  static const Duration backupReminderInterval = Duration(hours: 36);
  static const Duration backupFreshnessInterval = Duration(days: 7);
  static const Duration trashRetention = Duration(days: 30);

  final SharedPreferences? _prefs;
  final SecurityBridge _securityBridge;
  final bool _useCryptoIsolate;

  List<StickyNote> _publicNotes = [];
  List<NoteCollection> _collections = [];

  // Vault contents live in memory ONLY while unlocked.
  List<StickyNote> _vaultNotes = [];
  List<VaultPasswordEntry> _vaultPasswords = [];
  bool _vaultUnlocked = false;
  int _cachedVaultCount = 0;

  // PIN metadata (salted PBKDF2 hash + lockout counters)
  String? _pinHashB64;
  String? _pinSaltB64;
  int _pinLength = 4;
  int _failedPinAttempts = 0;
  int _lockedUntilMs = 0;

  // Preferences & backup tracking
  bool _isDarkMode = true;
  bool _adminForceFree = false;
  NotesViewMode _viewMode = NotesViewMode.grid2;
  DateTime? _lastBackupAt;
  int _firstLaunchMs = 0;
  int _lastPromptMs = 0;
  int _idCounter = 1000;
  String? loadRecoveryWarning;
  VoidCallback? onPublicDataChanged;
  Map<String, int> _dailyActions = {};
  Map<String, int> _dailySeconds = {};
  int _unsavedActiveSeconds = 0;
  final Set<String> _deletedCollectionIds = {};
  final Set<String> _deletedNoteIds = {};

  Timer? _persistTimer;
  Future<void>? _activeIo;
  List<int>? _inMemoryMasterKey;
  String? _activeAccountUid;
  String? _inMemoryGuestClaimedBy;
  bool _pinMetaCorrupted = false;
  final ValueNotifier<bool> darkModeNotifier = ValueNotifier<bool>(true);
  final Map<String, _AccountWorkspaceSnapshot> _memoryWorkspaces = {};
  Future<void>? _workspaceSwitchInFlight;

  Future<T> _enqueueIo<T>(Future<T> Function() action) async {
    final prev = _activeIo;
    final gate = Completer<void>();
    final myFuture = gate.future;
    _activeIo = myFuture;
    try {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      return await action();
    } finally {
      if (identical(_activeIo, myFuture)) {
        _activeIo = null;
      }
      gate.complete();
    }
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    _persistTimer = null;
    darkModeNotifier.dispose();
    super.dispose();
  }

  String? get activeAccountUid => _activeAccountUid;

  static String _scopedKey(String baseKey, String? uid) {
    final trimmed = uid?.trim();
    if (trimmed == null || trimmed.isEmpty) return baseKey;
    return '${baseKey}__uid_$trimmed';
  }

  String _k(String baseKey) => _scopedKey(baseKey, _activeAccountUid);

  static String _bucketFor(String? uid) {
    final trimmed = uid?.trim();
    return (trimmed == null || trimmed.isEmpty) ? '__guest__' : trimmed;
  }

  NotesStore({
    SharedPreferences? prefs,
    SecurityBridge? securityBridge,
    bool useCryptoIsolate = true,
  })  : _prefs = prefs,
        _securityBridge = securityBridge ?? SecurityBridge(),
        _useCryptoIsolate = useCryptoIsolate;

  static Future<NotesStore> create() async {
    final prefs = await SharedPreferences.getInstance();
    final store = NotesStore(prefs: prefs);
    await store.load();
    return store;
  }

  /// All active (non-deleted) public notes + unlocked vault notes (primarily for tests/backup).
  List<StickyNote> get allNotesRaw {
    final vaultIds = _vaultNotes.map((v) => v.id).toSet();
    return List.unmodifiable([
      ..._publicNotes
          .where((n) => !n.isDeleted && !n.inVault && !vaultIds.contains(n.id)),
      if (_vaultUnlocked) ..._vaultNotes.where((n) => !n.isDeleted),
    ]);
  }

  Iterable<StickyNote> get _activePublicIterable {
    if (_vaultNotes.isEmpty) {
      return _publicNotes.where((n) => !n.isDeleted && !n.inVault);
    }
    final vaultIds = _vaultNotes.map((v) => v.id).toSet();
    return _publicNotes
        .where((n) => !n.isDeleted && !n.inVault && !vaultIds.contains(n.id));
  }

  List<StickyNote> get publicNotes => _sorted(
        _activePublicIterable,
        pinByHome: true,
      );

  List<StickyNote> get importantNotes => _sorted(
        _activePublicIterable.where(
          (n) => n.importance == NoteImportance.important,
        ),
        pinByHome: true,
      );

  List<StickyNote> get unreviewedNotes => _sorted(
        _activePublicIterable.where(
          (n) => n.importance == NoteImportance.unreviewed,
        ),
        pinByHome: true,
      );

  List<StickyNote> get unimportantNotes => _sorted(
        _activePublicIterable.where(
          (n) => n.importance == NoteImportance.unimportant,
        ),
        pinByHome: true,
      );

  List<StickyNote> get trashedNotes {
    final list = _publicNotes.where((n) => n.isDeleted && !n.inVault).toList();
    list.sort((a, b) =>
        (b.deletedAt ?? b.updatedAt).compareTo(a.deletedAt ?? a.updatedAt));
    return List.unmodifiable(list);
  }

  List<StickyNote> get vaultNotes => _vaultUnlocked
      ? _sorted(_vaultNotes.where((n) => !n.isDeleted))
      : const [];

  List<VaultPasswordEntry> get vaultPasswords =>
      _vaultUnlocked ? List.unmodifiable(_vaultPasswords) : const [];

  List<NoteCollection> get collections => List.unmodifiable(_collections);

  bool get hasVaultPin => _pinHashB64 != null && _pinSaltB64 != null;
  bool get pinMetaCorrupted => _pinMetaCorrupted;
  bool get hasEncryptedVaultOnDisk {
    if (_prefs == null) return false;
    final blob = _prefs!.getString(_k(_vaultBlobKey));
    return blob != null && blob.isNotEmpty;
  }

  int get pinLength => _pinLength;
  bool get isVaultUnlocked => _vaultUnlocked;
  bool get isDarkMode => _isDarkMode;
  NotesViewMode get viewMode => _viewMode;
  List<StickyNote> get allPublicNotesIncludingDeleted =>
      List.unmodifiable(_publicNotes);
  Set<String> get deletedCollectionIds =>
      Set.unmodifiable(_deletedCollectionIds);
  Set<String> get deletedNoteIds => Set.unmodifiable(_deletedNoteIds);

  StickyNote? get pinnedLockScreenNote {
    for (final n in _publicNotes) {
      if (!n.isDeleted &&
          !n.inVault &&
          n.pinnedToLockScreen &&
          n.hasChecklist) {
        return n;
      }
    }
    return null;
  }

  void setPinnedToLockScreen(String noteId, bool pinned) {
    final now = DateTime.now();
    var changed = false;
    for (var i = 0; i < _publicNotes.length; i++) {
      final n = _publicNotes[i];
      if (n.isDeleted || n.inVault) continue;
      if (n.id == noteId) {
        final nextPin = pinned && n.hasChecklist;
        if (n.pinnedToLockScreen != nextPin) {
          _publicNotes[i] = n.copyWith(
            pinnedToLockScreen: nextPin,
            updatedAt: now,
          );
          changed = true;
        }
      } else if (pinned && n.pinnedToLockScreen) {
        _publicNotes[i] = n.copyWith(
          pinnedToLockScreen: false,
          updatedAt: now,
        );
        changed = true;
      }
    }
    if (changed) {
      _schedulePersistPublic();
      notifyListeners();
    }
  }

  void clearSyncedDeletionTombstones({
    Iterable<String> collections = const [],
    Iterable<String> notes = const [],
  }) {
    final beforeCols = _deletedCollectionIds.length;
    final beforeNotes = _deletedNoteIds.length;
    _deletedCollectionIds.removeAll(collections);
    _deletedNoteIds.removeAll(notes);
    if (_deletedCollectionIds.length != beforeCols ||
        _deletedNoteIds.length != beforeNotes) {
      unawaited(_writePublicNow(targetUid: _activeAccountUid));
    }
  }

  int get failedPinAttempts => _failedPinAttempts;
  int get vaultLockoutRemainingSeconds {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_lockedUntilMs <= nowMs) return 0;
    return ((_lockedUntilMs - nowMs) / 1000).ceil();
  }

  bool get isVaultLockedOut => vaultLockoutRemainingSeconds > 0;

  DateTime? get lastBackupAt => _lastBackupAt;
  bool get hasRecentBackup {
    if (_lastBackupAt == null) return false;
    return DateTime.now().difference(_lastBackupAt!) < backupFreshnessInterval;
  }

  bool get shouldShowBackupReminder =>
      shouldShowBackupReminderAt(DateTime.now());

  bool shouldShowBackupReminderAt(DateTime now) {
    if (_lastBackupAt != null &&
        now.difference(_lastBackupAt!) < backupFreshnessInterval) {
      return false;
    }
    final anchorMs = _lastPromptMs > 0 ? _lastPromptMs : _firstLaunchMs;
    if (anchorMs <= 0) return false;
    return (now.millisecondsSinceEpoch - anchorMs) >=
        backupReminderInterval.inMilliseconds;
  }

  int get totalPublicCount => _activePublicIterable.length;
  int get impCount => importantNotes.length;
  int get unreviewedCount => unreviewedNotes.length;
  int get unimportantCount => unimportantNotes.length;
  int get trashCount => trashedNotes.length;
  int get vaultCount => _vaultUnlocked
      ? (_vaultNotes.where((n) => !n.isDeleted).length +
          _vaultPasswords.length)
      : _cachedVaultCount;

  String get defaultCollectionId =>
      _collections.isNotEmpty ? _collections.first.id : 'general';

  String ensureValidCollection(String candidateId) {
    if (_collections.any((c) => c.id == candidateId)) return candidateId;
    return defaultCollectionId;
  }

  NoteCollection? collectionById(String id) {
    for (final c in _collections) {
      if (c.id == id) return c;
    }
    return null;
  }

  String collectionName(String id) {
    return collectionById(id)?.name ?? 'General';
  }

  List<StickyNote> _sorted(
    Iterable<StickyNote> source, {
    bool pinByHome = false,
    bool pinByCollection = false,
  }) {
    final list = source.toList();
    list.sort((a, b) {
      if (pinByHome && a.pinnedHome != b.pinnedHome) {
        return a.pinnedHome ? -1 : 1;
      }
      if (pinByCollection && a.pinnedInCollection != b.pinnedInCollection) {
        return a.pinnedInCollection ? -1 : 1;
      }
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return List.unmodifiable(list);
  }

  List<StickyNote> notesForCollection(
    String collectionId, {
    bool includeUnimportant = true,
  }) {
    return _sorted(
      _activePublicIterable.where(
        (n) =>
            n.collectionId == collectionId &&
            (includeUnimportant || n.importance != NoteImportance.unimportant),
      ),
      pinByCollection: true,
    );
  }

  int pinnedHomeCount() =>
      _activePublicIterable.where((n) => n.pinnedHome).length;

  int pinnedCollectionCount(String collectionId) => _activePublicIterable
      .where((n) => n.collectionId == collectionId && n.pinnedInCollection)
      .length;

  PinToggleStatus toggleHomePin(String noteId, {required bool hasPro}) {
    final idx = _publicNotes.indexWhere(
      (n) => n.id == noteId && !n.isDeleted && !n.inVault,
    );
    if (idx == -1) return PinToggleStatus.notFound;
    final current = _publicNotes[idx];
    if (current.pinnedHome) {
      _publicNotes[idx] = current.copyWith(
        pinnedHome: false,
        updatedAt: DateTime.now(),
      );
      _schedulePersistPublic();
      notifyListeners();
      return PinToggleStatus.unpinned;
    }
    final cap = hasPro ? maxProHomePins : maxFreeHomePins;
    if (pinnedHomeCount() >= cap) {
      return hasPro ? PinToggleStatus.limitReached : PinToggleStatus.proRequired;
    }
    _publicNotes[idx] = current.copyWith(
      pinnedHome: true,
      sortOrder: _nextTopSortOrder(_publicNotes),
      updatedAt: DateTime.now(),
    );
    _schedulePersistPublic();
    notifyListeners();
    return PinToggleStatus.pinned;
  }

  PinToggleStatus toggleCollectionPin(String noteId, {required bool hasPro}) {
    if (!hasPro) return PinToggleStatus.proRequired;
    final idx = _publicNotes.indexWhere(
      (n) => n.id == noteId && !n.isDeleted && !n.inVault,
    );
    if (idx == -1) return PinToggleStatus.notFound;
    final current = _publicNotes[idx];
    if (current.pinnedInCollection) {
      _publicNotes[idx] = current.copyWith(
        pinnedInCollection: false,
        updatedAt: DateTime.now(),
      );
      _schedulePersistPublic();
      notifyListeners();
      return PinToggleStatus.unpinned;
    }
    if (pinnedCollectionCount(current.collectionId) >= maxProCollectionPins) {
      return PinToggleStatus.limitReached;
    }
    _publicNotes[idx] = current.copyWith(
      pinnedInCollection: true,
      sortOrder: _nextTopSortOrder(_publicNotes),
      updatedAt: DateTime.now(),
    );
    _schedulePersistPublic();
    notifyListeners();
    return PinToggleStatus.pinned;
  }

  static String dayKeyFor(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  Map<String, int> get activityHeatmapCounts =>
      Map.unmodifiable(_dailyActions);

  int get todayActionsCount => _dailyActions[dayKeyFor(DateTime.now())] ?? 0;

  int get todayActiveSeconds => _dailySeconds[dayKeyFor(DateTime.now())] ?? 0;

  static DateTime _subtractCalendarDays(DateTime dt, int days) =>
      DateTime(dt.year, dt.month, dt.day - days);

  int get weekActiveSeconds {
    final now = DateTime.now();
    var sum = 0;
    for (var i = 0; i < 7; i++) {
      final key = dayKeyFor(_subtractCalendarDays(now, i));
      sum += _dailySeconds[key] ?? 0;
    }
    return sum;
  }

  int get totalActiveSeconds =>
      _dailySeconds.values.fold(0, (sum, v) => sum + v);

  List<int> lastNDaysActiveSeconds(int days) {
    final now = DateTime.now();
    return List.generate(days, (idx) {
      final d = _subtractCalendarDays(now, days - 1 - idx);
      return _dailySeconds[dayKeyFor(d)] ?? 0;
    });
  }

  bool _isDayActive(String key) =>
      (_dailyActions[key] ?? 0) > 0 || (_dailySeconds[key] ?? 0) >= 60;

  int get currentStreakDays {
    final today = DateTime.now();
    final todayOnly = DateTime(today.year, today.month, today.day);
    var streak = 0;
    var cursor = _isDayActive(dayKeyFor(todayOnly))
        ? todayOnly
        : _subtractCalendarDays(todayOnly, 1);
    while (_isDayActive(dayKeyFor(cursor))) {
      streak++;
      cursor = _subtractCalendarDays(cursor, 1);
      if (streak > 3650) break;
    }
    return streak;
  }

  int get bestStreakDays {
    final activeDates = <DateTime>[];
    final keys = {..._dailyActions.keys, ..._dailySeconds.keys};
    for (final k in keys) {
      if (_isDayActive(k)) {
        final parsed = DateTime.tryParse(k);
        if (parsed != null) {
          activeDates.add(DateTime(parsed.year, parsed.month, parsed.day));
        }
      }
    }
    if (activeDates.isEmpty) return 0;
    activeDates.sort();
    var best = 1;
    var run = 1;
    for (var i = 1; i < activeDates.length; i++) {
      final diff = activeDates[i].difference(activeDates[i - 1]).inDays;
      if (diff == 1) {
        run++;
        if (run > best) best = run;
      } else if (diff > 1) {
        run = 1;
      }
    }
    return best;
  }

  void recordAction({int count = 1, DateTime? at}) {
    if (count <= 0) return;
    final k = dayKeyFor(at ?? DateTime.now());
    _dailyActions[k] = (_dailyActions[k] ?? 0) + count;
    _pruneOldStats();
  }

  void recordActiveSeconds(int seconds, {DateTime? at}) {
    if (seconds <= 0) return;
    final k = dayKeyFor(at ?? DateTime.now());
    _dailySeconds[k] = (_dailySeconds[k] ?? 0) + seconds;
    _unsavedActiveSeconds += seconds;
    _pruneOldStats();
    if (_unsavedActiveSeconds >= 30) {
      _unsavedActiveSeconds = 0;
      unawaited(_writeSettingsNow());
    }
    notifyListeners();
  }

  void _pruneOldStats() {
    if (_dailyActions.length <= 180 && _dailySeconds.length <= 180) return;
    final cutoff = _subtractCalendarDays(DateTime.now(), 150);
    _dailyActions.removeWhere((k, _) {
      final dt = DateTime.tryParse(k);
      return dt != null && dt.isBefore(cutoff);
    });
    _dailySeconds.removeWhere((k, _) {
      final dt = DateTime.tryParse(k);
      return dt != null && dt.isBefore(cutoff);
    });
  }

  static Duration resurfaceIntervalFor(StickyNote note) {
    switch (note.importance) {
      case NoteImportance.unreviewed:
        return Duration.zero;
      case NoteImportance.unimportant:
        return const Duration(days: 3);
      case NoteImportance.important:
        final lvl = note.effectiveImpLevel;
        if (lvl <= 1) return const Duration(days: 1);
        if (lvl == 2) return const Duration(days: 3);
        return const Duration(days: 7);
    }
  }

  static bool isNoteDueForSlide(StickyNote note, {DateTime? now}) {
    if (note.importance == NoteImportance.unreviewed) return true;
    final ref = note.swipedAt ?? note.updatedAt;
    return (now ?? DateTime.now()).difference(ref) >=
        resurfaceIntervalFor(note);
  }

  List<StickyNote> smartDueDeckNotes({String? collectionId}) {
    final now = DateTime.now();
    final base = _activePublicIterable;
    final scoped = collectionId == null
        ? base
        : base.where((n) => n.collectionId == collectionId);

    final unrev = _sorted(
      scoped.where((n) => n.importance == NoteImportance.unreviewed),
    );
    final dueImp = scoped
        .where((n) =>
            n.importance == NoteImportance.important &&
            isNoteDueForSlide(n, now: now))
        .toList()
      ..sort((a, b) => (a.swipedAt ?? a.updatedAt)
          .compareTo(b.swipedAt ?? b.updatedAt));
    final dueLater = scoped
        .where((n) =>
            n.importance == NoteImportance.unimportant &&
            isNoteDueForSlide(n, now: now))
        .toList()
      ..sort((a, b) => (a.swipedAt ?? a.updatedAt)
          .compareTo(b.swipedAt ?? b.updatedAt));

    return [...unrev, ...dueImp, ...dueLater];
  }

  List<StickyNote> deckNotes({
    String? collectionId,
    bool unreviewedOnly = false,
    bool unimportantOnly = false,
  }) {
    final now = DateTime.now();
    final Iterable<StickyNote> base = _activePublicIterable;
    final Iterable<StickyNote> scoped = collectionId == null
        ? base
        : base.where((n) => n.collectionId == collectionId);

    if (unimportantOnly) {
      return _sorted(
        scoped.where((n) => n.importance == NoteImportance.unimportant),
      );
    }
    if (unreviewedOnly) {
      return _sorted(
        scoped.where((n) => n.importance == NoteImportance.unreviewed),
      );
    }

    // Smart Slide order:
    // 1) Unreviewed Inbox cards first
    // 2) Due Important cards (resurfaced for Level-Up!)
    // 3) Due Unimportant cards (resurfaced to reconsider)
    // 4) Remaining Important & Unimportant cards
    int bucketRank(StickyNote n) {
      if (n.importance == NoteImportance.unreviewed) return 0;
      final due = isNoteDueForSlide(n, now: now);
      if (n.importance == NoteImportance.important) return due ? 1 : 3;
      return due ? 2 : 4;
    }

    final list = scoped.toList();
    list.sort((a, b) {
      final rankCmp = bucketRank(a).compareTo(bucketRank(b));
      if (rankCmp != 0) return rankCmp;
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return list;
  }

  /// Fast startup loader: only parses public notes & settings (~5ms).
  /// Encrypted vault blob stays encrypted on disk until user enters their PIN.
  Future<void> load() async {
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    loadRecoveryWarning = null;

    if (_prefs == null) {
      _firstLaunchMs = nowMs;
      _seedDefaults(includeSampleVault: false);
      return;
    }

    final savedUid = _prefs!.getString(_activeAccountKey)?.trim();
    _activeAccountUid =
        (savedUid != null && savedUid.isNotEmpty) ? savedUid : null;

    _loadSettings(nowMs, allowV1Fallback: _activeAccountUid == null);
    _loadPinMeta();

    final hasV2Public = _prefs!.containsKey(_k(_publicDocKey));
    final hasV1Seeded = _activeAccountUid == null &&
        (_prefs!.getBool(_v1SeededKey) ?? false) &&
        _prefs!.containsKey(_v1NotesKey);

    if (hasV2Public) {
      _loadPublicV2(_prefs!.getString(_k(_publicDocKey))!);
    } else if (hasV1Seeded) {
      await _migrateFromV1();
    } else if (_activeAccountUid == null &&
        _prefs!.getString(_guestClaimedKey) == null) {
      _seedDefaults(includeSampleVault: false);
      await _writePublicNow();
      await _writeSettingsNow();
    } else {
      _resetWorkspaceToEmpty(preserveTheme: true);
      await _writePublicNow();
      await _writeSettingsNow();
    }

    _purgeExpiredTrash(now);
    _normalizeCollectionReferences();
    darkModeNotifier.value = _isDarkMode;
    notifyListeners();
  }

  void _loadSettings(int nowMs, {bool allowV1Fallback = true}) {
    final raw = _prefs!.getString(_k(_settingsKey));
    if (raw != null) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        _isDarkMode = m['isDarkMode'] as bool? ?? true;
        darkModeNotifier.value = _isDarkMode;
        _adminForceFree = m['adminForceFree'] as bool? ?? false;
        final modeStr = m['viewMode']?.toString();
        _viewMode = NotesViewMode.values.firstWhere(
          (v) => v.name == modeStr,
          orElse: () => NotesViewMode.grid2,
        );
        _firstLaunchMs = (m['firstLaunchMs'] as num?)?.toInt() ?? nowMs;
        _lastPromptMs = (m['lastPromptMs'] as num?)?.toInt() ?? 0;
        _cachedVaultCount = (m['cachedVaultCount'] as num?)?.toInt() ?? 0;
        final bStr = m['lastBackupAt'] as String?;
        _lastBackupAt = bStr != null ? DateTime.tryParse(bStr) : null;
        final rawActions = m['dailyActions'];
        if (rawActions is Map) {
          _dailyActions = rawActions.map(
            (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
          );
        }
        final rawSecs = m['dailySeconds'];
        if (rawSecs is Map) {
          _dailySeconds = rawSecs.map(
            (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
          );
        }
        return;
      } catch (_) {
        // Fall through to defaults/v1
      }
    }
    if (allowV1Fallback) {
      _isDarkMode = _prefs!.getBool(_v1DarkModeKey) ?? true;
      darkModeNotifier.value = _isDarkMode;
      _firstLaunchMs = _prefs!.getInt(_v1FirstLaunchKey) ?? nowMs;
      _lastPromptMs = _prefs!.getInt(_v1LastPromptKey) ?? 0;
    }
  }

  void _loadPinMeta() {
    _pinMetaCorrupted = false;
    final raw = _prefs!.getString(_k(_pinMetaKey));
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      _pinHashB64 = m['hash'] as String?;
      _pinSaltB64 = m['salt'] as String?;
      _pinLength = (m['len'] as num?)?.toInt() ?? 4;
      _failedPinAttempts = (m['fails'] as num?)?.toInt() ?? 0;
      _lockedUntilMs = (m['lockedUntilMs'] as num?)?.toInt() ?? 0;
    } catch (_) {
      // Preserve raw key and flag corruption so Vault PIN isn't silently reset
      _pinMetaCorrupted = true;
    }
  }

  void _loadPublicV2(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Root document is not a JSON object');
      }
      final rawCols = decoded['collections'];
      final rawNotes = decoded['notes'];

      _collections = _parseCollectionsTolerant(rawCols);
      if (_collections.isEmpty) {
        _collections = _defaultCollections();
      }
      _publicNotes = _parseNotesTolerant(rawNotes, inVaultDefault: false);
      final rawDelCols = decoded['deletedCollectionIds'];
      _deletedCollectionIds.clear();
      if (rawDelCols is List) {
        _deletedCollectionIds.addAll(rawDelCols.map((e) => e.toString()));
      }
      final rawDelNotes = decoded['deletedNoteIds'];
      _deletedNoteIds.clear();
      if (rawDelNotes is List) {
        _deletedNoteIds.addAll(rawDelNotes.map((e) => e.toString()));
      }
    } catch (_) {
      // P0-3: Never overwrite corrupt data with defaults; snapshot raw string first!
      final backupKey =
          'slide_notes_corrupt_${DateTime.now().millisecondsSinceEpoch}';
      _prefs!.setString(backupKey, raw);
      loadRecoveryWarning =
          'Some stored notes could not be read cleanly. A raw recovery copy was saved locally.';
      if (_collections.isEmpty) {
        _collections = _defaultCollections();
      }
    }
  }

  List<NoteCollection> _parseCollectionsTolerant(dynamic rawCols) {
    if (rawCols is! List) return [];
    final out = <NoteCollection>[];
    for (final item in rawCols) {
      try {
        if (item is Map<String, dynamic>) {
          out.add(NoteCollection.fromJson(item));
        }
      } catch (_) {
        loadRecoveryWarning ??=
            'Skipped a damaged collection entry while loading.';
      }
    }
    return out;
  }

  List<StickyNote> _parseNotesTolerant(
    dynamic rawNotes, {
    required bool inVaultDefault,
  }) {
    if (rawNotes is! List) return [];
    final out = <StickyNote>[];
    for (var i = 0; i < rawNotes.length; i++) {
      final item = rawNotes[i];
      try {
        if (item is Map<String, dynamic>) {
          final parsed = StickyNote.fromJson(
            item,
            fallbackSortOrder: i.toDouble(),
          );
          if (parsed.inVault == inVaultDefault) {
            out.add(parsed);
          }
        }
      } catch (_) {
        loadRecoveryWarning ??=
            'Skipped one unreadable note while keeping all valid notes.';
      }
    }
    return out;
  }

  Future<void> _migrateFromV1() async {
    final colsStr = _prefs!.getString(_v1CollectionsKey);
    final notesStr = _prefs!.getString(_v1NotesKey);
    final pwdStr = _prefs!.getString(_v1VaultPasswordsKey);
    final oldPin = _prefs!.getString(_v1VaultPinKey);

    try {
      if (colsStr != null) {
        _collections = _parseCollectionsTolerant(jsonDecode(colsStr));
      }
      if (_collections.isEmpty) _collections = _defaultCollections();

      final migratedPublic = <StickyNote>[];
      final migratedVault = <StickyNote>[];
      if (notesStr != null) {
        final list = jsonDecode(notesStr);
        if (list is List) {
          for (var i = 0; i < list.length; i++) {
            try {
              final n = StickyNote.fromJson(
                list[i] as Map<String, dynamic>,
                fallbackSortOrder: i.toDouble(),
              );
              if (n.inVault) {
                migratedVault.add(n);
              } else {
                migratedPublic.add(n);
              }
            } catch (_) {
              loadRecoveryWarning ??=
                  'One legacy note could not be migrated.';
            }
          }
        }
      }
      _publicNotes = migratedPublic;

      final migratedPwds = <VaultPasswordEntry>[];
      if (pwdStr != null) {
        final list = jsonDecode(pwdStr);
        if (list is List) {
          for (final item in list) {
            try {
              migratedPwds.add(
                VaultPasswordEntry.fromJson(item as Map<String, dynamic>),
              );
            } catch (_) {}
          }
        }
      }

      if (migratedVault.isNotEmpty || migratedPwds.isNotEmpty) {
        final masterKey = await _getOrCreateMasterKey();
        final blobPayload = jsonEncode({
          'v': 2,
          'notes': migratedVault.map((n) => n.toJson()).toList(),
          'passwords': migratedPwds.map((p) => p.toJson()).toList(),
        });
        final encrypted = await VaultCrypto.encryptString(blobPayload, masterKey);
        await _prefs!.setString(_k(_vaultBlobKey), encrypted);
        _cachedVaultCount = migratedVault.length + migratedPwds.length;
      }

      if (oldPin != null && RegExp(r'^\d{4,6}$').hasMatch(oldPin)) {
        await _setPinHashInternal(oldPin);
      }

      await _writePublicNow();
      await _writeSettingsNow();

      // Remove old plaintext v1 keys only after v2 writes succeeded
      await _prefs!.remove(_v1NotesKey);
      await _prefs!.remove(_v1CollectionsKey);
      await _prefs!.remove(_v1VaultPinKey);
      await _prefs!.remove(_v1VaultPasswordsKey);
      await _prefs!.remove(_v1SeededKey);
    } catch (_) {
      final backupKey =
          'slide_notes_v1_corrupt_${DateTime.now().millisecondsSinceEpoch}';
      if (notesStr != null) await _prefs!.setString(backupKey, notesStr);
      loadRecoveryWarning =
          'Legacy notes hit a read error; a backup snapshot was kept.';
    }
  }

  void _purgeExpiredTrash(DateTime now) {
    final before = _publicNotes.length;
    _publicNotes.removeWhere((n) =>
        n.deletedAt != null && now.difference(n.deletedAt!) >= trashRetention);
    if (_publicNotes.length != before) {
      _schedulePersistPublic();
    }
  }

  void _normalizeCollectionReferences() {
    if (_collections.isEmpty) _collections = _defaultCollections();
    final validIds = _collections.map((c) => c.id).toSet();
    final fallback = _collections.first.id;
    for (var i = 0; i < _publicNotes.length; i++) {
      if (!validIds.contains(_publicNotes[i].collectionId)) {
        _publicNotes[i] = _publicNotes[i].copyWith(collectionId: fallback);
      }
    }
  }

  Future<List<int>> _getOrCreateMasterKey({String? targetUid}) {
    final uid = targetUid ?? _activeAccountUid;
    if (_prefs == null) return _getOrCreateMasterKeyUnsafe(uid);
    return _enqueueIo(() => _getOrCreateMasterKeyUnsafe(uid));
  }

  Future<List<int>> _getOrCreateMasterKeyUnsafe(String? uid) async {
    if (_activeAccountUid == uid && _inMemoryMasterKey != null) {
      return _inMemoryMasterKey!;
    }
    if (_prefs == null) {
      final freshMem = VaultCrypto.randomBytes(32);
      if (_activeAccountUid == uid) {
        _inMemoryMasterKey = freshMem;
      }
      return freshMem;
    }
    final wrapped = _prefs!.getString(_scopedKey(_wrappedKeyKey, uid));
    if (wrapped != null && wrapped.isNotEmpty) {
      final plainB64 = await _securityBridge.unwrapKey(wrapped);
      final key = base64Decode(plainB64);
      if (_activeAccountUid == uid) {
        _inMemoryMasterKey = key;
      }
      return key;
    }
    final fresh = VaultCrypto.randomBytes(32);
    final newWrapped = await _securityBridge.wrapKey(base64Encode(fresh));
    await _prefs!.setString(_scopedKey(_wrappedKeyKey, uid), newWrapped);
    if (_activeAccountUid == uid) {
      _inMemoryMasterKey = fresh;
    }
    return fresh;
  }

  void _schedulePersistPublic() {
    onPublicDataChanged?.call();
    if (_prefs == null) return;
    final uid = _activeAccountUid;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 220), () {
      if (_activeAccountUid == uid) {
        _writePublicNow(targetUid: uid);
      }
    });
  }

  Future<void> flushPersist() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (_prefs == null) return;
    final uid = _activeAccountUid;
    await _writePublicNow(targetUid: uid);
    await _writeSettingsNow(targetUid: uid);
  }

  Future<void> _writePublicNow({String? targetUid}) {
    if (_prefs == null) return Future<void>.value();
    final uid = targetUid ?? _activeAccountUid;
    final payload = jsonEncode({
      'v': 2,
      'collections': _collections.map((c) => c.toJson()).toList(),
      'notes': _publicNotes.map((n) => n.toJson()).toList(),
      'deletedCollectionIds': _deletedCollectionIds.toList(),
      'deletedNoteIds': _deletedNoteIds.toList(),
    });
    return _enqueueIo(() async {
      await _prefs!.setString(_scopedKey(_publicDocKey, uid), payload);
    });
  }

  Future<void> _writeSettingsNow({String? targetUid}) {
    if (_prefs == null) return Future<void>.value();
    final uid = targetUid ?? _activeAccountUid;
    final payload = _encodeSettingsPayload();
    return _enqueueIo(() => _writeSettingsPayloadUnsafe(uid, payload));
  }

  String _encodeSettingsPayload() {
    return jsonEncode({
      'isDarkMode': _isDarkMode,
      'adminForceFree': _adminForceFree,
      'viewMode': _viewMode.name,
      'firstLaunchMs': _firstLaunchMs,
      'lastPromptMs': _lastPromptMs,
      'cachedVaultCount': _cachedVaultCount,
      'lastBackupAt': _lastBackupAt?.toIso8601String(),
      'dailyActions': _dailyActions,
      'dailySeconds': _dailySeconds,
    });
  }

  Future<void> _writeSettingsPayloadUnsafe(String? uid, String payload) async {
    if (_prefs == null) return;
    await _prefs!.setString(_scopedKey(_settingsKey, uid), payload);
  }

  Future<void> _writePinMetaNow({String? targetUid}) {
    if (_prefs == null) return Future<void>.value();
    final uid = targetUid ?? _activeAccountUid;
    final hash = _pinHashB64;
    final salt = _pinSaltB64;
    final encoded = (hash == null || salt == null)
        ? null
        : jsonEncode({
            'hash': hash,
            'salt': salt,
            'len': _pinLength,
            'fails': _failedPinAttempts,
            'lockedUntilMs': _lockedUntilMs,
          });
    return _enqueueIo(() async {
      final key = _scopedKey(_pinMetaKey, uid);
      if (encoded == null) {
        await _prefs!.remove(key);
      } else {
        await _prefs!.setString(key, encoded);
      }
    });
  }

  Future<void> _writeVaultEncryptedNow({String? targetUid}) {
    final uid = targetUid ?? _activeAccountUid;
    if (!_vaultUnlocked && _prefs != null) {
      final existingBlob = _prefs!.getString(_scopedKey(_vaultBlobKey, uid));
      if (existingBlob != null && existingBlob.isNotEmpty) {
        throw StateError('Refusing to overwrite encrypted Vault while locked.');
      }
    }
    final notesSnapshot = List<StickyNote>.from(_vaultNotes);
    final passwordsSnapshot = List<VaultPasswordEntry>.from(_vaultPasswords);
    _cachedVaultCount =
        notesSnapshot.where((n) => !n.isDeleted).length +
            passwordsSnapshot.length;
    if (_prefs == null) return Future<void>.value();
    final settingsPayload = _encodeSettingsPayload();
    return _enqueueIo(() async {
      final masterKey = await _getOrCreateMasterKeyUnsafe(uid);
      final payload = jsonEncode({
        'v': 2,
        'notes': notesSnapshot.map((n) => n.toJson()).toList(),
        'passwords': passwordsSnapshot.map((p) => p.toJson()).toList(),
      });
      final encrypted = await VaultCrypto.encryptString(payload, masterKey);
      await _prefs!.setString(_scopedKey(_vaultBlobKey, uid), encrypted);
      await _writeSettingsPayloadUnsafe(uid, settingsPayload);
    });
  }

  String _nextId(String prefix) {
    _idCounter++;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  double _nextTopSortOrder(List<StickyNote> list) {
    if (list.isEmpty) return 0.0;
    var minOrder = list.first.sortOrder;
    for (final n in list) {
      if (n.sortOrder < minOrder) minOrder = n.sortOrder;
    }
    return minOrder - 1.0;
  }

  bool get adminForceFree => _adminForceFree;

  void setAdminForceFree(bool value) {
    if (_adminForceFree == value) return;
    _adminForceFree = value;
    unawaited(_writeSettingsNow());
    notifyListeners();
  }

  void toggleAdminForceFree() => setAdminForceFree(!_adminForceFree);

  void toggleDarkMode([bool? value]) {
    _isDarkMode = value ?? !_isDarkMode;
    darkModeNotifier.value = _isDarkMode;
    unawaited(_writeSettingsNow());
    notifyListeners();
  }

  void setViewMode(NotesViewMode mode) {
    if (_viewMode == mode) return;
    _viewMode = mode;
    unawaited(_writeSettingsNow());
    notifyListeners();
  }

  /// Merges remote public collections and notes from Firestore by newest
  /// `updatedAt`, ignoring any note flagged with `inVault == true`.
  Future<void> mergeFromCloud({
    required List<NoteCollection> remoteCollections,
    required List<StickyNote> remoteNotes,
    String? expectedAccountUid,
  }) async {
    if (expectedAccountUid != null &&
        expectedAccountUid.trim() != _activeAccountUid) {
      return;
    }
    final existingColIdx = {
      for (var i = 0; i < _collections.length; i++) _collections[i].id: i,
    };
    var changed = false;

    for (final rc in remoteCollections) {
      if (_deletedCollectionIds.contains(rc.id)) continue;
      final idx = existingColIdx[rc.id];
      if (idx == null) {
        _collections.add(rc);
        existingColIdx[rc.id] = _collections.length - 1;
        changed = true;
      } else {
        final local = _collections[idx];
        if (rc.updatedAt.isAfter(local.updatedAt)) {
          _collections[idx] = rc;
          changed = true;
        }
      }
    }

    final localNoteIdx = {
      for (var i = 0; i < _publicNotes.length; i++) _publicNotes[i].id: i,
    };

    final vaultIds = _vaultNotes.map((v) => v.id).toSet();
    for (final rn in remoteNotes) {
      if (rn.inVault ||
          _deletedNoteIds.contains(rn.id) ||
          vaultIds.contains(rn.id)) {
        continue;
      }
      final safeColId = ensureValidCollection(rn.collectionId);
      final idx = localNoteIdx[rn.id];
      if (idx == null) {
        _publicNotes.add(rn.copyWith(collectionId: safeColId, inVault: false));
        changed = true;
      } else {
        final local = _publicNotes[idx];
        if (rn.updatedAt.isAfter(local.updatedAt)) {
          _publicNotes[idx] = rn.copyWith(
            collectionId: safeColId,
            inVault: false,
            pinnedToLockScreen: local.pinnedToLockScreen,
          );
          changed = true;
        }
      }
    }

    if (changed) {
      _purgeExpiredTrash(DateTime.now());
      _normalizeCollectionReferences();
      await _writePublicNow();
      notifyListeners();
    }
  }

  void snoozeBackupReminder([DateTime? now]) {
    _lastPromptMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    unawaited(_writeSettingsNow());
  }

  @visibleForTesting
  void setFirstLaunchForTest(DateTime time) {
    _firstLaunchMs = time.millisecondsSinceEpoch;
    _lastPromptMs = 0;
  }

  StickyNote addNote({
    required String title,
    required String content,
    required String collectionId,
    required String colorId,
    NoteImportance importance = NoteImportance.unreviewed,
    bool inVault = false,
    bool pinnedToLockScreen = false,
  }) {
    if (inVault &&
        !_vaultUnlocked &&
        (hasVaultPin || hasEncryptedVaultOnDisk)) {
      throw StateError('Vault must be unlocked before adding a Vault note.');
    }
    final now = DateTime.now();
    final validCol = ensureValidCollection(collectionId);
    final targetList = inVault ? _vaultNotes : _publicNotes;
    final cleanPin = !inVault &&
        pinnedToLockScreen &&
        NotePointParser.hasChecklistContent(content);
    if (cleanPin) {
      for (var i = 0; i < _publicNotes.length; i++) {
        if (_publicNotes[i].pinnedToLockScreen) {
          _publicNotes[i] = _publicNotes[i].copyWith(
            pinnedToLockScreen: false,
            updatedAt: now,
          );
        }
      }
    }
    final note = StickyNote(
      id: _nextId('note'),
      title: title.trim(),
      content: content.trim(),
      collectionId: validCol,
      colorId: colorId,
      importance: importance,
      impLevel: importance == NoteImportance.important ? 1 : 0,
      inVault: inVault,
      pinnedToLockScreen: cleanPin,
      sortOrder: _nextTopSortOrder(targetList),
      createdAt: now,
      updatedAt: now,
    );
    recordAction();
    if (inVault) {
      _deletedNoteIds.add(note.id);
      _vaultNotes.insert(0, note);
      unawaited(_writeVaultEncryptedNow());
    } else {
      _deletedNoteIds.remove(note.id);
      _publicNotes.insert(0, note);
      _schedulePersistPublic();
    }
    notifyListeners();
    return note;
  }

  static const List<StarterTemplateSpec> starterTemplates = [
    StarterTemplateSpec(
      id: 'anime_watchlist',
      badge: 'Points',
      title: 'Anime Watchlist',
      content:
          '• Attack on Titan (AoT)\n• My Hero Academia (MHA)\n• Mob Psycho 100\n• Demon Slayer\n• Jujutsu Kaisen',
      collectionId: 'weekly_ideas',
      colorId: 'violet',
      importance: NoteImportance.unreviewed,
    ),
    StarterTemplateSpec(
      id: 'morning_routine',
      badge: '5 Checklist',
      title: 'Daily Routine Checklist',
      content:
          '[ ] Jaldi utho (6:00 AM)\n[ ] Exercise & stretching (20 min)\n[ ] Healthy breakfast & water\n[ ] Plan top 3 priority tasks\n[ ] Night review & wind down',
      collectionId: 'personal_life',
      colorId: 'mint',
      importance: NoteImportance.unreviewed,
    ),
    StarterTemplateSpec(
      id: 'loan_imp',
      badge: 'IMP ★ Pinned',
      title: 'Loan bhar doo',
      content:
          'Monthly EMI / loan payment clear karna hai — due date miss mat karna!',
      collectionId: 'personal_life',
      colorId: 'peach',
      importance: NoteImportance.important,
      pinToHome: true,
    ),
    StarterTemplateSpec(
      id: 'weekend_reels',
      badge: 'Ideas',
      title: 'Weekend & Reels Ideas',
      content:
          '• Coffee walk & clean desk setup\n• Shoot a 30-sec transition reel\n• Shortlist top goals for Monday',
      collectionId: 'creative_reels',
      colorId: 'butter',
      importance: NoteImportance.unreviewed,
    ),
  ];

  StickyNote addStarterTemplate(StarterTemplateSpec spec) {
    final note = addNote(
      title: spec.title,
      content: spec.content,
      collectionId: spec.collectionId,
      colorId: spec.colorId,
      importance: spec.importance,
    );
    if (spec.pinToHome) {
      toggleHomePin(note.id, hasPro: false);
    }
    return note;
  }

  List<StickyNote> addAllStarterTemplates() {
    final added = <StickyNote>[];
    for (final spec in starterTemplates.reversed) {
      added.add(addStarterTemplate(spec));
    }
    return added;
  }

  bool updateNote(StickyNote updated) {
    final safeCol = ensureValidCollection(updated.collectionId);
    final resolvedLevel = updated.importance == NoteImportance.important
        ? (updated.impLevel > 0 ? updated.impLevel : 1)
        : 0;
    final allowPin = !updated.inVault &&
        !updated.isDeleted &&
        updated.pinnedToLockScreen &&
        NotePointParser.hasChecklistContent(updated.content);
    final now = DateTime.now();
    final cleaned = updated.copyWith(
      collectionId: safeCol,
      impLevel: resolvedLevel,
      pinnedToLockScreen: allowPin,
      updatedAt: now,
    );
    recordAction();

    if (allowPin) {
      for (var i = 0; i < _publicNotes.length; i++) {
        if (_publicNotes[i].id != cleaned.id &&
            _publicNotes[i].pinnedToLockScreen) {
          _publicNotes[i] = _publicNotes[i].copyWith(
            pinnedToLockScreen: false,
            updatedAt: now,
          );
        }
      }
    }

    final pubIdx = _publicNotes.indexWhere((n) => n.id == cleaned.id);
    if (pubIdx != -1) {
      if (_publicNotes[pubIdx].isDeleted) return false;
      if (cleaned.inVault) {
        if (!_vaultUnlocked && (hasVaultPin || hasEncryptedVaultOnDisk)) {
          return false;
        }
        _publicNotes.removeAt(pubIdx);
        _deletedNoteIds.add(cleaned.id);
        _vaultNotes.insert(
          0,
          cleaned.copyWith(
            pinnedToLockScreen: false,
            sortOrder: _nextTopSortOrder(_vaultNotes),
          ),
        );
        _schedulePersistPublic();
        unawaited(_writeVaultEncryptedNow());
      } else {
        _deletedNoteIds.remove(cleaned.id);
        _publicNotes[pubIdx] = cleaned;
        _schedulePersistPublic();
      }
      notifyListeners();
      return true;
    }

    if (_vaultUnlocked) {
      final vIdx = _vaultNotes.indexWhere((n) => n.id == cleaned.id);
      if (vIdx != -1) {
        if (!cleaned.inVault) {
          _vaultNotes.removeAt(vIdx);
          _deletedNoteIds.remove(cleaned.id);
          _publicNotes.insert(
            0,
            cleaned.copyWith(sortOrder: _nextTopSortOrder(_publicNotes)),
          );
          _schedulePersistPublic();
        } else {
          _vaultNotes[vIdx] = cleaned.copyWith(pinnedToLockScreen: false);
        }
        unawaited(_writeVaultEncryptedNow());
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  /// Soft-delete to Trash (returns true if moved to trash so UI can offer Undo).
  bool deleteNote(String id) {
    final pubIdx = _publicNotes.indexWhere((n) => n.id == id);
    if (pubIdx != -1) {
      _publicNotes[pubIdx] = _publicNotes[pubIdx].copyWith(
        deletedAt: DateTime.now(),
        pinnedToLockScreen: false,
        pinnedHome: false,
        pinnedInCollection: false,
        updatedAt: DateTime.now(),
      );
      _schedulePersistPublic();
      notifyListeners();
      return true;
    }

    if (_vaultUnlocked) {
      final before = _vaultNotes.length;
      _vaultNotes.removeWhere((n) => n.id == id);
      if (_vaultNotes.length != before) {
        unawaited(_writeVaultEncryptedNow());
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  void restoreFromTrash(String id) {
    final idx = _publicNotes.indexWhere((n) => n.id == id);
    if (idx == -1) return;
    _deletedNoteIds.remove(id);
    final note = _publicNotes[idx];
    // Clear pin flags on restore if pin caps could be exceeded (always clear lock-screen pin)
    final safePinnedHome =
        note.pinnedHome && pinnedHomeCount() < maxFreeHomePins;
    final safePinnedCol = note.pinnedInCollection &&
        pinnedCollectionCount(note.collectionId) < maxProCollectionPins;
    _publicNotes[idx] = note.copyWith(
      clearDeletedAt: true,
      pinnedToLockScreen: false,
      pinnedHome: safePinnedHome,
      pinnedInCollection: safePinnedCol,
      updatedAt: DateTime.now(),
    );
    _schedulePersistPublic();
    notifyListeners();
  }

  void permanentlyDeleteFromTrash(String id) {
    final existed = _publicNotes.any((n) => n.id == id && n.isDeleted);
    _publicNotes.removeWhere((n) => n.id == id && n.isDeleted);
    if (existed) {
      _deletedNoteIds.add(id);
    }
    _schedulePersistPublic();
    notifyListeners();
  }

  void emptyTrash() {
    for (final n in _publicNotes) {
      if (n.isDeleted) {
        _deletedNoteIds.add(n.id);
      }
    }
    _publicNotes.removeWhere((n) => n.isDeleted);
    _schedulePersistPublic();
    notifyListeners();
  }

  /// Reorders notes smoothly within the currently visible subset (P1-7),
  /// preserving order relative to hidden/filtered notes.
  void reorderNotesInView(
    List<StickyNote> visibleNotes,
    String draggedId,
    String targetId,
  ) {
    if (draggedId == targetId) return;
    final fromIdx = visibleNotes.indexWhere((n) => n.id == draggedId);
    final toIdx = visibleNotes.indexWhere((n) => n.id == targetId);
    if (fromIdx == -1 || toIdx == -1) return;

    final reordered = List<StickyNote>.from(visibleNotes);
    final moved = reordered.removeAt(fromIdx);
    reordered.insert(toIdx, moved);

    // Reassign the visible slice's sorted sortOrder slots to the reordered notes
    final sortedSlots =
        visibleNotes.map((n) => n.sortOrder).toList()..sort();

    // Guard against duplicate sortOrders
    for (var i = 1; i < sortedSlots.length; i++) {
      if (sortedSlots[i] <= sortedSlots[i - 1]) {
        sortedSlots[i] = sortedSlots[i - 1] + 1.0;
      }
    }

    final now = DateTime.now();
    var changedVault = false;
    var changedPublic = false;
    for (var i = 0; i < reordered.length; i++) {
      final noteId = reordered[i].id;
      final newOrder = sortedSlots[i];
      final pubIdx = _publicNotes.indexWhere((n) => n.id == noteId);
      if (pubIdx != -1) {
        _publicNotes[pubIdx] = _publicNotes[pubIdx].copyWith(
          sortOrder: newOrder,
          updatedAt: now,
        );
        changedPublic = true;
      } else if (_vaultUnlocked) {
        final vIdx = _vaultNotes.indexWhere((n) => n.id == noteId);
        if (vIdx != -1) {
          _vaultNotes[vIdx] = _vaultNotes[vIdx].copyWith(
            sortOrder: newOrder,
            updatedAt: now,
          );
          changedVault = true;
        }
      }
    }

    if (changedPublic) _schedulePersistPublic();
    if (changedVault) unawaited(_writeVaultEncryptedNow());
    notifyListeners();
  }

  VaultPasswordEntry addVaultPassword({
    required String title,
    String subtitle = '',
    required VaultSecretType type,
    List<int> patternPoints = const [],
    String secretValue = '',
    String colorId = 'violet',
  }) {
    if (!_vaultUnlocked && (hasVaultPin || hasEncryptedVaultOnDisk)) {
      throw StateError('Vault must be unlocked before adding passwords.');
    }
    final now = DateTime.now();
    final entry = VaultPasswordEntry(
      id: _nextId('vpwd'),
      title: title.trim(),
      subtitle: subtitle.trim(),
      type: type,
      patternPoints: List<int>.from(patternPoints),
      secretValue: secretValue.trim(),
      colorId: colorId,
      createdAt: now,
      updatedAt: now,
    );
    _vaultPasswords.insert(0, entry);
    unawaited(_writeVaultEncryptedNow());
    notifyListeners();
    return entry;
  }

  void updateVaultPassword(VaultPasswordEntry updated) {
    if (!_vaultUnlocked) return;
    final index = _vaultPasswords.indexWhere((p) => p.id == updated.id);
    if (index == -1) return;
    _vaultPasswords[index] = updated.copyWith(updatedAt: DateTime.now());
    unawaited(_writeVaultEncryptedNow());
    notifyListeners();
  }

  void deleteVaultPassword(String id) {
    if (!_vaultUnlocked) return;
    final before = _vaultPasswords.length;
    _vaultPasswords.removeWhere((p) => p.id == id);
    if (_vaultPasswords.length != before) {
      unawaited(_writeVaultEncryptedNow());
      notifyListeners();
    }
  }

  SwipeRecord? classifyNote(String noteId, NoteImportance importance) {
    final index = _publicNotes.indexWhere((n) => n.id == noteId);
    if (index == -1) return null;
    final prev = _publicNotes[index];
    final prevLevel = prev.effectiveImpLevel;
    final int nextLevel;
    if (importance == NoteImportance.important) {
      nextLevel = prev.importance == NoteImportance.important
          ? (prevLevel + 1).clamp(1, 5)
          : 1;
    } else {
      nextLevel = 0;
    }

    final record = SwipeRecord(
      noteId: noteId,
      previousImportance: prev.importance,
      previousImpLevel: prevLevel,
      previousSwipedAt: prev.swipedAt,
      newImportance: importance,
      newImpLevel: nextLevel,
    );
    final now = DateTime.now();
    _publicNotes[index] = prev.copyWith(
      importance: importance,
      impLevel: nextLevel,
      swipedAt: now,
      updatedAt: now,
    );
    recordAction();
    _schedulePersistPublic();
    notifyListeners();
    return record;
  }

  void restoreSwipe(SwipeRecord record) {
    final index = _publicNotes.indexWhere((n) => n.id == record.noteId);
    if (index == -1) return;
    _publicNotes[index] = _publicNotes[index].copyWith(
      importance: record.previousImportance,
      impLevel: record.previousImpLevel,
      swipedAt: record.previousSwipedAt,
      clearSwipedAt: record.previousSwipedAt == null,
      updatedAt: DateTime.now(),
    );
    _schedulePersistPublic();
    notifyListeners();
  }

  /// Soft-deletes multiple public notes into Trash cleanly. Returns count moved.
  int batchDeleteNotes(Iterable<String> noteIds) {
    final targetSet = noteIds.toSet();
    if (targetSet.isEmpty) return 0;
    final now = DateTime.now();
    var count = 0;
    for (var i = 0; i < _publicNotes.length; i++) {
      if (!_publicNotes[i].isDeleted &&
          targetSet.contains(_publicNotes[i].id)) {
        _publicNotes[i] = _publicNotes[i].copyWith(
          deletedAt: now,
          pinnedToLockScreen: false,
          pinnedHome: false,
          pinnedInCollection: false,
          updatedAt: now,
        );
        count++;
      }
    }
    if (count > 0) {
      recordAction(count: count);
      _schedulePersistPublic();
      notifyListeners();
    }
    return count;
  }

  /// Updates multiple public notes (color, collection, importance, or Vault) in batch.
  Future<int> batchUpdateNotes(
    Iterable<String> noteIds, {
    String? colorId,
    String? collectionId,
    NoteImportance? importance,
    bool? moveToVault,
  }) async {
    final targetSet = noteIds.toSet();
    if (targetSet.isEmpty) return 0;
    final now = DateTime.now();
    final validCol =
        collectionId != null ? ensureValidCollection(collectionId) : null;
    var count = 0;

    if (moveToVault == true) {
      if (!_vaultUnlocked) {
        throw StateError('Vault must be unlocked before moving notes to Vault.');
      }
      final toMove = <StickyNote>[];
      _publicNotes.removeWhere((n) {
        if (!n.isDeleted && targetSet.contains(n.id)) {
          toMove.add(n);
          return true;
        }
        return false;
      });
      for (final n in toMove) {
        _deletedNoteIds.add(n.id);
        _vaultNotes.insert(
          0,
          n.copyWith(
            inVault: true,
            colorId: colorId ?? n.colorId,
            collectionId: validCol ?? n.collectionId,
            importance: importance ?? n.importance,
            impLevel: (importance ?? n.importance) == NoteImportance.important
                ? (n.effectiveImpLevel > 0 ? n.effectiveImpLevel : 1)
                : 0,
            sortOrder: _nextTopSortOrder(_vaultNotes),
            updatedAt: now,
          ),
        );
        count++;
      }
      if (count > 0) {
        recordAction(count: count);
        _schedulePersistPublic();
        await _writeVaultEncryptedNow();
        notifyListeners();
      }
      return count;
    }

    for (var i = 0; i < _publicNotes.length; i++) {
      final n = _publicNotes[i];
      if (!n.isDeleted && targetSet.contains(n.id)) {
        final nextImp = importance ?? n.importance;
        final nextLevel = nextImp == NoteImportance.important
            ? (n.effectiveImpLevel > 0 ? n.effectiveImpLevel : 1)
            : 0;
        _publicNotes[i] = n.copyWith(
          colorId: colorId ?? n.colorId,
          collectionId: validCol ?? n.collectionId,
          importance: nextImp,
          impLevel: nextLevel,
          updatedAt: now,
        );
        count++;
      }
    }
    if (count > 0) {
      recordAction(count: count);
      _schedulePersistPublic();
      notifyListeners();
    }
    return count;
  }

  Future<void> toggleVault(String noteId, bool moveToVault) async {
    if (moveToVault) {
      if (!_vaultUnlocked && hasVaultPin) return;
      final pubIdx = _publicNotes.indexWhere((n) => n.id == noteId);
      if (pubIdx == -1) return;
      final note = _publicNotes.removeAt(pubIdx);
      _deletedNoteIds.add(note.id);
      _vaultNotes.insert(
        0,
        note.copyWith(
          inVault: true,
          sortOrder: _nextTopSortOrder(_vaultNotes),
          updatedAt: DateTime.now(),
        ),
      );
      _schedulePersistPublic();
      await _writeVaultEncryptedNow();
      notifyListeners();
    } else if (_vaultUnlocked) {
      final vIdx = _vaultNotes.indexWhere((n) => n.id == noteId);
      if (vIdx == -1) return;
      final note = _vaultNotes.removeAt(vIdx);
      _deletedNoteIds.remove(note.id);
      _publicNotes.insert(
        0,
        note.copyWith(
          inVault: false,
          sortOrder: _nextTopSortOrder(_publicNotes),
          updatedAt: DateTime.now(),
        ),
      );
      _schedulePersistPublic();
      await _writeVaultEncryptedNow();
      notifyListeners();
    }
  }

  /// Soft-deletes unimportant notes into Trash and returns count moved.
  int clearUnimportant() {
    final now = DateTime.now();
    var count = 0;
    for (var i = 0; i < _publicNotes.length; i++) {
      if (!_publicNotes[i].isDeleted &&
          _publicNotes[i].importance == NoteImportance.unimportant) {
        _publicNotes[i] = _publicNotes[i].copyWith(
          deletedAt: now,
          pinnedToLockScreen: false,
          pinnedHome: false,
          pinnedInCollection: false,
          updatedAt: now,
        );
        count++;
      }
    }
    if (count > 0) {
      _schedulePersistPublic();
      notifyListeners();
    }
    return count;
  }

  void restoreAllUnimportantToReview() {
    for (var i = 0; i < _publicNotes.length; i++) {
      if (!_publicNotes[i].isDeleted &&
          _publicNotes[i].importance == NoteImportance.unimportant) {
        _publicNotes[i] = _publicNotes[i].copyWith(
          importance: NoteImportance.unreviewed,
          clearSwipedAt: true,
        );
      }
    }
    _schedulePersistPublic();
    notifyListeners();
  }

  NoteCollection addCollection({
    required String name,
    required String emoji,
    required String colorId,
  }) {
    final col = NoteCollection(
      id: _nextId('col'),
      name: name.trim(),
      emoji: CollectionIcons.normalizeId(emoji),
      colorId: colorId,
      createdAt: DateTime.now(),
    );
    recordAction();
    _deletedCollectionIds.remove(col.id);
    _collections.add(col);
    _schedulePersistPublic();
    notifyListeners();
    return col;
  }

  void updateCollection(NoteCollection updated) {
    final idx = _collections.indexWhere((c) => c.id == updated.id);
    if (idx == -1) return;
    _collections[idx] = updated.copyWith(updatedAt: DateTime.now());
    _schedulePersistPublic();
    notifyListeners();
  }

  bool deleteCollection(String collectionId, {String? moveNotesToCollectionId}) {
    if (_collections.length <= 1) return false;
    final fallbackId = (moveNotesToCollectionId != null &&
            moveNotesToCollectionId != collectionId &&
            _collections.any((c) => c.id == moveNotesToCollectionId))
        ? moveNotesToCollectionId
        : _collections.firstWhere((c) => c.id != collectionId).id;

    final now = DateTime.now();
    for (var i = 0; i < _publicNotes.length; i++) {
      if (_publicNotes[i].collectionId == collectionId) {
        _publicNotes[i] = _publicNotes[i].copyWith(
          collectionId: fallbackId,
          updatedAt: now,
        );
      }
    }
    _collections.removeWhere((c) => c.id == collectionId);
    _deletedCollectionIds.add(collectionId);
    _schedulePersistPublic();
    notifyListeners();
    return true;
  }

  Future<void> _setPinHashInternal(String pin, {String? targetUid}) async {
    final uid = targetUid ?? _activeAccountUid;
    final salt = VaultCrypto.randomBytes(16);
    final hash = await VaultCrypto.derivePinHash(
      pin,
      salt,
      useIsolate: _useCryptoIsolate,
    );
    if (_activeAccountUid != uid) return;
    _pinSaltB64 = base64Encode(salt);
    _pinHashB64 = base64Encode(hash);
    _pinLength = pin.length;
    _failedPinAttempts = 0;
    _lockedUntilMs = 0;
    _pinMetaCorrupted = false;
    await _writePinMetaNow(targetUid: uid);
  }

  Future<void> setVaultPin(String pin) async {
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      throw ArgumentError('PIN must be 4 to 6 digits');
    }
    final hadExistingBlob = hasEncryptedVaultOnDisk;
    if (hadExistingBlob && !_vaultUnlocked) {
      throw StateError('Vault must be unlocked before changing PIN.');
    }
    final uid = _activeAccountUid;
    await _setPinHashInternal(pin, targetUid: uid);
    await _getOrCreateMasterKey(targetUid: uid);
    if (_activeAccountUid != uid) return;
    _vaultUnlocked = true;
    await _writeVaultEncryptedNow(targetUid: uid);
    notifyListeners();
  }

  Future<bool> checkPinOnly(String pin) async {
    if (!hasVaultPin) return false;
    if (isVaultLockedOut) return false;
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) return false;

    final uid = _activeAccountUid;
    final salt = base64Decode(_pinSaltB64!);
    final expected = base64Decode(_pinHashB64!);
    final actual = await VaultCrypto.derivePinHash(
      pin,
      salt,
      useIsolate: _useCryptoIsolate,
    );
    if (_activeAccountUid != uid) return false;
    final matches = VaultCrypto.constantTimeEquals(actual, expected);
    if (!matches) {
      _failedPinAttempts++;
      if (_failedPinAttempts >= 5) {
        final exponent = (_failedPinAttempts - 5).clamp(0, 10);
        final lockoutSecs = (30 * (1 << exponent)).clamp(30, 3600);
        _lockedUntilMs =
            DateTime.now().millisecondsSinceEpoch + lockoutSecs * 1000;
      }
      await _writePinMetaNow(targetUid: uid);
      notifyListeners();
      return false;
    }

    _failedPinAttempts = 0;
    _lockedUntilMs = 0;
    await _writePinMetaNow(targetUid: uid);
    return true;
  }

  Future<bool> verifyVaultPin(String pin) async {
    final ok = await checkPinOnly(pin);
    if (!ok) return false;

    await _unlockAndDecryptVault();
    notifyListeners();
    return true;
  }

  Future<void> _unlockAndDecryptVault() async {
    if (_prefs == null) {
      _vaultUnlocked = true;
      return;
    }
    final encrypted = _prefs!.getString(_k(_vaultBlobKey));
    if (encrypted == null || encrypted.isEmpty) {
      _vaultNotes = [];
      _vaultPasswords = [];
      _vaultUnlocked = true;
      return;
    }
    final masterKey = await _getOrCreateMasterKey();
    final jsonStr = await VaultCrypto.decryptString(encrypted, masterKey);
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    _vaultNotes = _parseNotesTolerant(decoded['notes'], inVaultDefault: true);
    if (_vaultNotes.isNotEmpty) {
      final vaultIds = _vaultNotes.map((v) => v.id).toSet();
      final beforePub = _publicNotes.length;
      _publicNotes.removeWhere((n) => vaultIds.contains(n.id));
      _deletedNoteIds.addAll(vaultIds);
      if (_publicNotes.length != beforePub) {
        _schedulePersistPublic();
      }
    }
    final rawPwds = decoded['passwords'];
    final pwds = <VaultPasswordEntry>[];
    if (rawPwds is List) {
      for (final item in rawPwds) {
        try {
          if (item is Map<String, dynamic>) {
            pwds.add(VaultPasswordEntry.fromJson(item));
          }
        } catch (_) {}
      }
    }
    _vaultPasswords = pwds;
    _vaultUnlocked = true;
    _cachedVaultCount = _vaultNotes.length + _vaultPasswords.length;
  }

  /// Locks Vault and scrubs decrypted notes & passwords from memory immediately.
  void lockVault() {
    if (!_vaultUnlocked && _vaultNotes.isEmpty && _vaultPasswords.isEmpty) {
      return;
    }
    _cachedVaultCount =
        _vaultNotes.where((n) => !n.isDeleted).length + _vaultPasswords.length;
    _vaultUnlocked = false;
    _vaultNotes = [];
    _vaultPasswords = [];
    notifyListeners();
  }

  /// Forgot-PIN recovery: permanently wipes encrypted Vault blob and resets PIN.
  Future<void> resetVaultCompletely() async {
    final uid = _activeAccountUid;
    _vaultUnlocked = false;
    _vaultNotes = [];
    _vaultPasswords = [];
    _cachedVaultCount = 0;
    _pinHashB64 = null;
    _pinSaltB64 = null;
    _pinLength = 4;
    _failedPinAttempts = 0;
    _lockedUntilMs = 0;
    _pinMetaCorrupted = false;
    _inMemoryMasterKey = null;
    if (_prefs != null) {
      await _enqueueIo(() async {
        await _prefs!.remove(_scopedKey(_vaultBlobKey, uid));
        await _prefs!.remove(_scopedKey(_pinMetaKey, uid));
        await _prefs!.remove(_scopedKey(_wrappedKeyKey, uid));
      });
      await _writeSettingsNow(targetUid: uid);
    }
    notifyListeners();
  }

  /// Passphrase-encrypted export (P0-5 & P1-2): never exports plaintext secrets!
  Future<String> exportEncryptedBackup(String passphrase) async {
    if (passphrase.trim().length < 4) {
      throw ArgumentError('Passphrase must be at least 4 characters.');
    }
    final jsonPayload = jsonEncode({
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'collections': _collections.map((c) => c.toJson()).toList(),
      'notes': _publicNotes.where((n) => !n.isDeleted).map((n) => n.toJson()).toList(),
      'vaultIncluded': _vaultUnlocked,
      if (_vaultUnlocked)
        'vaultNotes': _vaultNotes.where((n) => !n.isDeleted).map((n) => n.toJson()).toList(),
      if (_vaultUnlocked)
        'vaultPasswords': _vaultPasswords.map((p) => p.toJson()).toList(),
    });
    final encrypted = await VaultCrypto.encryptBackupWithPassphrase(
      jsonPayload,
      passphrase.trim(),
      useIsolate: _useCryptoIsolate,
    );
    _lastBackupAt = DateTime.now();
    await _writeSettingsNow();
    notifyListeners();
    return encrypted;
  }

  Future<int> importEncryptedBackup(
    String backupText,
    String passphrase, {
    required bool replaceExisting,
  }) async {
    final detail = await importEncryptedBackupDetailed(
      backupText,
      passphrase,
      replaceExisting: replaceExisting,
    );
    return detail.importedCount;
  }

  Future<BackupImportResult> importEncryptedBackupDetailed(
    String backupText,
    String passphrase, {
    required bool replaceExisting,
  }) async {
    final jsonStr = await VaultCrypto.decryptBackupWithPassphrase(
      backupText,
      passphrase.trim(),
      useIsolate: _useCryptoIsolate,
    );
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    final cols = _parseCollectionsTolerant(decoded['collections']);
    final notes = _parseNotesTolerant(decoded['notes'], inVaultDefault: false);

    if (replaceExisting) {
      if (cols.isNotEmpty) _collections = cols;
      _publicNotes = notes;
      _deletedCollectionIds.clear();
      _deletedNoteIds.clear();
    } else {
      final existingColIds = _collections.map((c) => c.id).toSet();
      for (final c in cols) {
        _deletedCollectionIds.remove(c.id);
        if (!existingColIds.contains(c.id)) {
          _collections.add(c);
          existingColIds.add(c.id);
        }
      }
      final existingNoteIds = _publicNotes.map((n) => n.id).toSet();
      for (final n in notes) {
        _deletedNoteIds.remove(n.id);
        if (!existingNoteIds.contains(n.id)) {
          _publicNotes.add(n);
          existingNoteIds.add(n.id);
        }
      }
    }

    var importedCount = notes.length;
    final backupHasVault = decoded['vaultIncluded'] == true;
    var vaultSkippedBecauseLocked = false;
    if (backupHasVault && !_vaultUnlocked) {
      vaultSkippedBecauseLocked = true;
    } else if (_vaultUnlocked && backupHasVault) {
      final vNotes =
          _parseNotesTolerant(decoded['vaultNotes'], inVaultDefault: true);
      final rawPwds = decoded['vaultPasswords'];
      final vPwds = <VaultPasswordEntry>[];
      if (rawPwds is List) {
        for (final item in rawPwds) {
          try {
            if (item is Map<String, dynamic>) {
              vPwds.add(VaultPasswordEntry.fromJson(item));
            }
          } catch (_) {}
        }
      }
      if (replaceExisting) {
        _vaultNotes = vNotes;
        _vaultPasswords = vPwds;
      } else {
        final eVIds = _vaultNotes.map((n) => n.id).toSet();
        for (final vn in vNotes) {
          if (!eVIds.contains(vn.id)) _vaultNotes.add(vn);
        }
        final ePIds = _vaultPasswords.map((p) => p.id).toSet();
        for (final vp in vPwds) {
          if (!ePIds.contains(vp.id)) _vaultPasswords.add(vp);
        }
      }
      importedCount += vNotes.length + vPwds.length;
      await _writeVaultEncryptedNow();
    }

    _normalizeCollectionReferences();
    _lastBackupAt = DateTime.now();
    await _writePublicNow();
    await _writeSettingsNow();
    notifyListeners();
    return BackupImportResult(
      importedCount: importedCount,
      vaultIncludedInBackup: backupHasVault,
      vaultSkippedLocked: vaultSkippedBecauseLocked,
    );
  }

  void resetToDemo() {
    _seedDefaults(includeSampleVault: false);
    _schedulePersistPublic();
    notifyListeners();
  }

  List<NoteCollection> _defaultCollections() {
    // Use a fixed baseline epoch so user-edited cloud collections always win in mergeFromCloud
    final seedEpoch = DateTime.utc(2024, 1, 1);
    return [
      NoteCollection(
        id: 'weekly_ideas',
        name: 'Weekly Ideas',
        emoji: 'ic_bulb',
        colorId: 'cloud',
        createdAt: seedEpoch,
      ),
      NoteCollection(
        id: 'creative_reels',
        name: 'Creative Reels',
        emoji: 'ic_movie',
        colorId: 'pink',
        createdAt: seedEpoch,
      ),
      NoteCollection(
        id: 'work_sprint',
        name: 'Work & Sprint',
        emoji: 'ic_bolt',
        colorId: 'violet',
        createdAt: seedEpoch,
      ),
      NoteCollection(
        id: 'personal_life',
        name: 'Personal',
        emoji: 'ic_leaf',
        colorId: 'butter',
        createdAt: seedEpoch,
      ),
    ];
  }

  void _seedDefaults({required bool includeSampleVault}) {
    final now = DateTime.now();
    _collections = _defaultCollections();

    _publicNotes = [
      StickyNote(
        id: 'seed_1',
        title: 'Thrift Store Fashion',
        content:
            'Showcase a thrift store shopping haul and recreate outfits using second-hand pieces.',
        collectionId: 'weekly_ideas',
        colorId: 'cloud',
        importance: NoteImportance.unreviewed,
        sortOrder: 0,
        createdAt: now.subtract(const Duration(hours: 2)),
        updatedAt: now.subtract(const Duration(hours: 2)),
      ),
      StickyNote(
        id: 'seed_2',
        title: 'Mirror effect',
        content:
            'Use mirrors to show different angles in a single shot for smooth transitions.',
        collectionId: 'creative_reels',
        colorId: 'pink',
        importance: NoteImportance.unreviewed,
        sortOrder: 1,
        createdAt: now.subtract(const Duration(hours: 4)),
        updatedAt: now.subtract(const Duration(hours: 4)),
      ),
      StickyNote(
        id: 'seed_3',
        title: 'to do:',
        content: '[ ] book stylist\n[ ] edit reels\n[x] caption\n[ ] post!',
        collectionId: 'work_sprint',
        colorId: 'violet',
        importance: NoteImportance.important,
        sortOrder: 2,
        createdAt: now.subtract(const Duration(hours: 6)),
        updatedAt: now.subtract(const Duration(hours: 6)),
        swipedAt: now.subtract(const Duration(hours: 5)),
      ),
      StickyNote(
        id: 'seed_4',
        title: 'Hair Inspiration',
        content:
            'Create a tutorial on how to style hair with vibrant colors and bold accessories.',
        collectionId: 'creative_reels',
        colorId: 'butter',
        importance: NoteImportance.unreviewed,
        sortOrder: 3,
        createdAt: now.subtract(const Duration(hours: 8)),
        updatedAt: now.subtract(const Duration(hours: 8)),
      ),
      StickyNote(
        id: 'seed_5',
        title: 'App Launch Points',
        content:
            '• Test swipe gestures\n• Verify dark mode contrast\n• Add Vault pattern lock\n• Export encrypted backup',
        collectionId: 'work_sprint',
        colorId: 'mint',
        importance: NoteImportance.important,
        sortOrder: 4,
        createdAt: now.subtract(const Duration(days: 1)),
        updatedAt: now.subtract(const Duration(days: 1)),
        swipedAt: now.subtract(const Duration(hours: 20)),
      ),
      StickyNote(
        id: 'seed_6',
        title: 'Surfboard Art',
        content:
            'Create a time-lapse video of your surfboard being waxed and decorated with unique designs.',
        collectionId: 'weekly_ideas',
        colorId: 'butter',
        importance: NoteImportance.unreviewed,
        sortOrder: 5,
        createdAt: now.subtract(const Duration(hours: 12)),
        updatedAt: now.subtract(const Duration(hours: 12)),
      ),
      StickyNote(
        id: 'seed_7',
        title: 'Weekend Coffee Walk',
        content:
            'Try the new pour-over spot downtown and sketch packaging concepts in notebook.',
        collectionId: 'personal_life',
        colorId: 'sky',
        importance: NoteImportance.unreviewed,
        sortOrder: 6,
        createdAt: now.subtract(const Duration(days: 1, hours: 5)),
        updatedAt: now.subtract(const Duration(days: 1, hours: 5)),
      ),
      StickyNote(
        id: 'seed_8',
        title: 'Golden Hour Portraits',
        content:
            'Shoot 50mm f/1.8 silhouettes right before sunset along the terrace railing.',
        collectionId: 'weekly_ideas',
        colorId: 'pink',
        importance: NoteImportance.unreviewed,
        sortOrder: 7,
        createdAt: now.subtract(const Duration(days: 2)),
        updatedAt: now.subtract(const Duration(days: 2)),
      ),
      StickyNote(
        id: 'seed_9',
        title: 'Minimal Desk Setup',
        content:
            '1. Cable tray mount\n2. Warm monitor lightbar\n3. Tactile keyboard sound test',
        collectionId: 'work_sprint',
        colorId: 'cloud',
        importance: NoteImportance.unreviewed,
        sortOrder: 8,
        createdAt: now.subtract(const Duration(days: 2, hours: 6)),
        updatedAt: now.subtract(const Duration(days: 2, hours: 6)),
      ),
      StickyNote(
        id: 'seed_10',
        title: 'Grocery & Meal Prep',
        content:
            '- avocados\n- sourdough\n- oat milk\n- roasted chickpeas',
        collectionId: 'personal_life',
        colorId: 'mint',
        importance: NoteImportance.unimportant,
        sortOrder: 9,
        createdAt: now.subtract(const Duration(days: 3)),
        updatedAt: now.subtract(const Duration(days: 3)),
        swipedAt: now.subtract(const Duration(days: 2)),
      ),
    ];

    if (!includeSampleVault) {
      _vaultNotes = [];
      _vaultPasswords = [];
    }
  }

  /// Switches the active local workspace to [nextUid] (`null` = signed out).
  /// Guarantees notes, collections, Vault items, PIN meta, and tombstones of
  /// one Google account never leak into another account or persist after sign-out.
  Future<void> switchAccountWorkspace(String? nextUid) async {
    final trimmed = nextUid?.trim();
    final normalizedNext =
        (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    while (_workspaceSwitchInFlight != null) {
      await _workspaceSwitchInFlight;
    }
    if (_activeAccountUid == normalizedNext) {
      return;
    }
    final op = _applyWorkspaceSwitch(normalizedNext);
    _workspaceSwitchInFlight = op;
    try {
      await op;
    } finally {
      if (identical(_workspaceSwitchInFlight, op)) {
        _workspaceSwitchInFlight = null;
      }
    }
  }

  Future<void> _applyWorkspaceSwitch(String? nextUid) async {
    final trimmed = nextUid?.trim();
    final normalizedNext =
        (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    if (_activeAccountUid == normalizedNext) return;

    _persistTimer?.cancel();
    _persistTimer = null;

    final prevUid = _activeAccountUid;
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;

    // 1. Flush / snapshot current account state and wait for all pending disk I/O
    //    before mutating _activeAccountUid so in-flight writes never contaminate nextUid.
    if (_prefs == null) {
      _memoryWorkspaces[_bucketFor(prevUid)] = _captureSnapshot();
    } else {
      await _writePublicNow(targetUid: prevUid);
      await _writeSettingsNow(targetUid: prevUid);
      await _writePinMetaNow(targetUid: prevUid);
      final pending = _activeIo;
      if (pending != null) await pending;
    }

    // Lock Vault & scrub decrypted secrets immediately on any account switch.
    _cachedVaultCount = _vaultUnlocked
        ? (_vaultNotes.where((n) => !n.isDeleted).length +
            _vaultPasswords.length)
        : _cachedVaultCount;
    _vaultUnlocked = false;
    _vaultNotes = [];
    _vaultPasswords = [];
    _inMemoryMasterKey = null;

    var guestClaimedBy = _prefs != null
        ? _prefs!.getString(_guestClaimedKey)
        : _inMemoryGuestClaimedBy;

    // 2. Switching to signed-out guest view: wipe previous user's notes from UI.
    if (normalizedNext == null) {
      if (prevUid != null && guestClaimedBy == null) {
        guestClaimedBy = prevUid;
        _inMemoryGuestClaimedBy = prevUid;
        if (_prefs != null) {
          await _prefs!.setString(_guestClaimedKey, prevUid);
        }
      }
      _activeAccountUid = null;
      if (_prefs != null) {
        await _prefs!.remove(_activeAccountKey);
      }
      _resetWorkspaceToEmpty(preserveTheme: true, nowMs: nowMs);
      if (_prefs != null) {
        await _writePublicNow();
        await _writeSettingsNow();
        await _writePinMetaNow();
      } else {
        _memoryWorkspaces[_bucketFor(null)] = _captureSnapshot();
      }
      notifyListeners();
      return;
    }

    // 3. Signing in or switching to a signed-in Google UID.
    final nextBucket = _bucketFor(normalizedNext);
    final hasSavedForNext = _prefs != null
        ? _prefs!.containsKey(_scopedKey(_publicDocKey, normalizedNext))
        : _memoryWorkspaces.containsKey(nextBucket);

    if (hasSavedForNext) {
      if (guestClaimedBy == null && prevUid != null) {
        guestClaimedBy = prevUid;
        _inMemoryGuestClaimedBy = prevUid;
        if (_prefs != null) {
          await _prefs!.setString(_guestClaimedKey, prevUid);
        }
      }
      _activeAccountUid = normalizedNext;
      if (_prefs != null) {
        await _prefs!.setString(_activeAccountKey, normalizedNext);
        _resetWorkspaceToEmpty(preserveTheme: true, nowMs: nowMs);
        _loadSettings(nowMs, allowV1Fallback: false);
        _loadPinMeta();
        _loadPublicV2(_prefs!.getString(_k(_publicDocKey))!);
        _purgeExpiredTrash(now);
        _normalizeCollectionReferences();
      } else {
        _restoreSnapshot(_memoryWorkspaces[nextBucket]!);
      }
      notifyListeners();
      return;
    }

    // 4. First time this UID signs in on this device:
    // Claim initial pre-login guest data ONLY if no other account ever used it.
    final canClaimGuest = prevUid == null && guestClaimedBy == null;
    if (canClaimGuest) {
      _inMemoryGuestClaimedBy = normalizedNext;
      _activeAccountUid = normalizedNext;
      if (_prefs != null) {
        await _prefs!.setString(_guestClaimedKey, normalizedNext);
        await _prefs!.setString(_activeAccountKey, normalizedNext);
        final legacyVault = _prefs!.getString(_vaultBlobKey);
        if (legacyVault != null && legacyVault.isNotEmpty) {
          await _prefs!.setString(_k(_vaultBlobKey), legacyVault);
        }
        final legacyWrapped = _prefs!.getString(_wrappedKeyKey);
        if (legacyWrapped != null && legacyWrapped.isNotEmpty) {
          await _prefs!.setString(_k(_wrappedKeyKey), legacyWrapped);
        }
        await _writePublicNow();
        await _writeSettingsNow();
        await _writePinMetaNow();
        // Scrub unscoped guest keys so future accounts never inherit them.
        await _prefs!.remove(_publicDocKey);
        await _prefs!.remove(_vaultBlobKey);
        await _prefs!.remove(_pinMetaKey);
        await _prefs!.remove(_wrappedKeyKey);
        await _prefs!.remove(_settingsKey);
      } else {
        final guestSnap = _memoryWorkspaces.remove(_bucketFor(null));
        if (guestSnap != null) {
          _restoreSnapshot(guestSnap);
        }
        _memoryWorkspaces[nextBucket] = _captureSnapshot();
      }
      notifyListeners();
      return;
    }

    // Subsequent account on this device: strictly isolated fresh empty workspace.
    if (guestClaimedBy == null) {
      final claimOwner = prevUid ?? normalizedNext;
      _inMemoryGuestClaimedBy = claimOwner;
      if (_prefs != null) {
        await _prefs!.setString(_guestClaimedKey, claimOwner);
      }
    }
    _activeAccountUid = normalizedNext;
    _resetWorkspaceToEmpty(preserveTheme: true, nowMs: nowMs);
    if (_prefs != null) {
      await _prefs!.setString(_activeAccountKey, normalizedNext);
      await _writePublicNow();
      await _writeSettingsNow();
      await _writePinMetaNow();
    } else {
      _memoryWorkspaces[nextBucket] = _captureSnapshot();
    }
    notifyListeners();
  }

  void _resetWorkspaceToEmpty({
    bool preserveTheme = true,
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _collections = _defaultCollections();
    _publicNotes = [];
    _deletedCollectionIds.clear();
    _deletedNoteIds.clear();
    _vaultNotes = [];
    _vaultPasswords = [];
    _vaultUnlocked = false;
    _cachedVaultCount = 0;
    _pinHashB64 = null;
    _pinSaltB64 = null;
    _pinLength = 4;
    _failedPinAttempts = 0;
    _lockedUntilMs = 0;
    _pinMetaCorrupted = false;
    _inMemoryMasterKey = null;
    if (!preserveTheme) {
      _isDarkMode = true;
      darkModeNotifier.value = true;
    }
    _adminForceFree = false;
    _viewMode = NotesViewMode.grid2;
    _lastBackupAt = null;
    _firstLaunchMs = ts;
    _lastPromptMs = 0;
    _dailyActions = {};
    _dailySeconds = {};
    _unsavedActiveSeconds = 0;
    loadRecoveryWarning = null;
  }

  _AccountWorkspaceSnapshot _captureSnapshot() {
    return _AccountWorkspaceSnapshot(
      publicNotes: List<StickyNote>.from(_publicNotes),
      collections: List<NoteCollection>.from(_collections),
      deletedCollectionIds: Set<String>.from(_deletedCollectionIds),
      deletedNoteIds: Set<String>.from(_deletedNoteIds),
      vaultNotes: List<StickyNote>.from(_vaultNotes),
      vaultPasswords: List<VaultPasswordEntry>.from(_vaultPasswords),
      cachedVaultCount: _cachedVaultCount,
      pinHashB64: _pinHashB64,
      pinSaltB64: _pinSaltB64,
      pinLength: _pinLength,
      failedPinAttempts: _failedPinAttempts,
      lockedUntilMs: _lockedUntilMs,
      isDarkMode: _isDarkMode,
      adminForceFree: _adminForceFree,
      viewMode: _viewMode,
      lastBackupAt: _lastBackupAt,
      firstLaunchMs: _firstLaunchMs,
      lastPromptMs: _lastPromptMs,
      dailyActions: Map<String, int>.from(_dailyActions),
      dailySeconds: Map<String, int>.from(_dailySeconds),
      unsavedActiveSeconds: _unsavedActiveSeconds,
    );
  }

  void _restoreSnapshot(_AccountWorkspaceSnapshot snap) {
    _publicNotes = List<StickyNote>.from(snap.publicNotes);
    _collections = List<NoteCollection>.from(snap.collections);
    _deletedCollectionIds
      ..clear()
      ..addAll(snap.deletedCollectionIds);
    _deletedNoteIds
      ..clear()
      ..addAll(snap.deletedNoteIds);
    _vaultNotes = List<StickyNote>.from(snap.vaultNotes);
    _vaultPasswords = List<VaultPasswordEntry>.from(snap.vaultPasswords);
    _vaultUnlocked = false;
    _cachedVaultCount = snap.cachedVaultCount;
    _pinHashB64 = snap.pinHashB64;
    _pinSaltB64 = snap.pinSaltB64;
    _pinLength = snap.pinLength;
    _failedPinAttempts = snap.failedPinAttempts;
    _lockedUntilMs = snap.lockedUntilMs;
    _isDarkMode = snap.isDarkMode;
    darkModeNotifier.value = _isDarkMode;
    _adminForceFree = snap.adminForceFree;
    _viewMode = snap.viewMode;
    _lastBackupAt = snap.lastBackupAt;
    _firstLaunchMs = snap.firstLaunchMs;
    _lastPromptMs = snap.lastPromptMs;
    _dailyActions = Map<String, int>.from(snap.dailyActions);
    _dailySeconds = Map<String, int>.from(snap.dailySeconds);
    _unsavedActiveSeconds = snap.unsavedActiveSeconds;
    _normalizeCollectionReferences();
  }
}

class _AccountWorkspaceSnapshot {
  final List<StickyNote> publicNotes;
  final List<NoteCollection> collections;
  final Set<String> deletedCollectionIds;
  final Set<String> deletedNoteIds;
  final List<StickyNote> vaultNotes;
  final List<VaultPasswordEntry> vaultPasswords;
  final int cachedVaultCount;
  final String? pinHashB64;
  final String? pinSaltB64;
  final int pinLength;
  final int failedPinAttempts;
  final int lockedUntilMs;
  final bool isDarkMode;
  final bool adminForceFree;
  final NotesViewMode viewMode;
  final DateTime? lastBackupAt;
  final int firstLaunchMs;
  final int lastPromptMs;
  final Map<String, int> dailyActions;
  final Map<String, int> dailySeconds;
  final int unsavedActiveSeconds;

  const _AccountWorkspaceSnapshot({
    required this.publicNotes,
    required this.collections,
    required this.deletedCollectionIds,
    required this.deletedNoteIds,
    required this.vaultNotes,
    required this.vaultPasswords,
    required this.cachedVaultCount,
    required this.pinHashB64,
    required this.pinSaltB64,
    required this.pinLength,
    required this.failedPinAttempts,
    required this.lockedUntilMs,
    required this.isDarkMode,
    required this.adminForceFree,
    required this.viewMode,
    required this.lastBackupAt,
    required this.firstLaunchMs,
    required this.lastPromptMs,
    required this.dailyActions,
    required this.dailySeconds,
    required this.unsavedActiveSeconds,
  });
}

class BackupImportResult {
  final int importedCount;
  final bool vaultIncludedInBackup;
  final bool vaultSkippedLocked;

  const BackupImportResult({
    required this.importedCount,
    required this.vaultIncludedInBackup,
    required this.vaultSkippedLocked,
  });
}

class StarterTemplateSpec {
  final String id;
  final String badge;
  final String title;
  final String content;
  final String collectionId;
  final String colorId;
  final NoteImportance importance;
  final bool pinToHome;

  const StarterTemplateSpec({
    required this.id,
    required this.badge,
    required this.title,
    required this.content,
    required this.collectionId,
    required this.colorId,
    required this.importance,
    this.pinToHome = false,
  });
}
