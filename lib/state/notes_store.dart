import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/note_models.dart';
import '../services/security_bridge.dart';
import '../services/vault_crypto.dart';

class NotesStore extends ChangeNotifier {
  // v2 keys (single atomic public document + encrypted vault blob + PBKDF2 PIN meta)
  static const String _publicDocKey = 'slide_notes_public_v2';
  static const String _vaultBlobKey = 'slide_notes_vault_blob_v2';
  static const String _pinMetaKey = 'slide_notes_pin_meta_v2';
  static const String _wrappedKeyKey = 'slide_notes_hw_wrapped_key_v2';
  static const String _settingsKey = 'slide_notes_settings_v2';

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
  NotesViewMode _viewMode = NotesViewMode.grid2;
  DateTime? _lastBackupAt;
  int _firstLaunchMs = 0;
  int _lastPromptMs = 0;
  int _idCounter = 1000;
  String? loadRecoveryWarning;
  VoidCallback? onPublicDataChanged;

  Timer? _persistTimer;
  List<int>? _inMemoryMasterKey;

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
  List<StickyNote> get allNotesRaw => List.unmodifiable([
        ..._publicNotes.where((n) => !n.isDeleted),
        if (_vaultUnlocked) ..._vaultNotes.where((n) => !n.isDeleted),
      ]);

  List<StickyNote> get publicNotes => _sorted(
        _publicNotes.where((n) => !n.isDeleted),
      );

  List<StickyNote> get importantNotes => _sorted(
        _publicNotes.where(
          (n) => !n.isDeleted && n.importance == NoteImportance.important,
        ),
      );

  List<StickyNote> get unreviewedNotes => _sorted(
        _publicNotes.where(
          (n) => !n.isDeleted && n.importance == NoteImportance.unreviewed,
        ),
      );

  List<StickyNote> get unimportantNotes => _sorted(
        _publicNotes.where(
          (n) => !n.isDeleted && n.importance == NoteImportance.unimportant,
        ),
      );

  List<StickyNote> get trashedNotes {
    final list = _publicNotes.where((n) => n.isDeleted).toList();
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
  int get pinLength => _pinLength;
  bool get isVaultUnlocked => _vaultUnlocked;
  bool get isDarkMode => _isDarkMode;
  NotesViewMode get viewMode => _viewMode;
  List<StickyNote> get allPublicNotesIncludingDeleted =>
      List.unmodifiable(_publicNotes);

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

  int get totalPublicCount =>
      _publicNotes.where((n) => !n.isDeleted).length;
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

  List<StickyNote> _sorted(Iterable<StickyNote> source) {
    final list = source.toList();
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return List.unmodifiable(list);
  }

  List<StickyNote> notesForCollection(
    String collectionId, {
    bool includeUnimportant = true,
  }) {
    return _sorted(
      _publicNotes.where(
        (n) =>
            !n.isDeleted &&
            n.collectionId == collectionId &&
            (includeUnimportant || n.importance != NoteImportance.unimportant),
      ),
    );
  }

  List<StickyNote> deckNotes({
    String? collectionId,
    bool unreviewedOnly = false,
    bool unimportantOnly = false,
  }) {
    final Iterable<StickyNote> base =
        _publicNotes.where((n) => !n.isDeleted);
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
    final list = scoped.toList();
    list.sort((a, b) {
      final impCmp = a.importance.index.compareTo(b.importance.index);
      if (impCmp != 0) return impCmp;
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

    _loadSettings(nowMs);
    _loadPinMeta();

    final hasV2Public = _prefs!.containsKey(_publicDocKey);
    final hasV1Seeded = (_prefs!.getBool(_v1SeededKey) ?? false) &&
        _prefs!.containsKey(_v1NotesKey);

    if (hasV2Public) {
      _loadPublicV2(_prefs!.getString(_publicDocKey)!);
    } else if (hasV1Seeded) {
      await _migrateFromV1();
    } else {
      _seedDefaults(includeSampleVault: false);
      await _writePublicNow();
      await _writeSettingsNow();
    }

    _purgeExpiredTrash(now);
    _normalizeCollectionReferences();
    notifyListeners();
  }

  void _loadSettings(int nowMs) {
    final raw = _prefs!.getString(_settingsKey);
    if (raw != null) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        _isDarkMode = m['isDarkMode'] as bool? ?? true;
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
        return;
      } catch (_) {
        // Fall through to defaults/v1
      }
    }
    _isDarkMode = _prefs!.getBool(_v1DarkModeKey) ?? true;
    _firstLaunchMs = _prefs!.getInt(_v1FirstLaunchKey) ?? nowMs;
    _lastPromptMs = _prefs!.getInt(_v1LastPromptKey) ?? 0;
  }

  void _loadPinMeta() {
    final raw = _prefs!.getString(_pinMetaKey);
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      _pinHashB64 = m['hash'] as String?;
      _pinSaltB64 = m['salt'] as String?;
      _pinLength = (m['len'] as num?)?.toInt() ?? 4;
      _failedPinAttempts = (m['fails'] as num?)?.toInt() ?? 0;
      _lockedUntilMs = (m['lockedUntilMs'] as num?)?.toInt() ?? 0;
    } catch (_) {
      // Preserve raw key; don't delete PIN metadata silently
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
        await _prefs!.setString(_vaultBlobKey, encrypted);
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

  Future<List<int>> _getOrCreateMasterKey() async {
    if (_inMemoryMasterKey != null) return _inMemoryMasterKey!;
    if (_prefs == null) {
      _inMemoryMasterKey = VaultCrypto.randomBytes(32);
      return _inMemoryMasterKey!;
    }
    final wrapped = _prefs!.getString(_wrappedKeyKey);
    if (wrapped != null && wrapped.isNotEmpty) {
      final plainB64 = await _securityBridge.unwrapKey(wrapped);
      _inMemoryMasterKey = base64Decode(plainB64);
      return _inMemoryMasterKey!;
    }
    final fresh = VaultCrypto.randomBytes(32);
    final newWrapped = await _securityBridge.wrapKey(base64Encode(fresh));
    await _prefs!.setString(_wrappedKeyKey, newWrapped);
    _inMemoryMasterKey = fresh;
    return fresh;
  }

  void _schedulePersistPublic() {
    onPublicDataChanged?.call();
    if (_prefs == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 220), () {
      _writePublicNow();
    });
  }

  Future<void> flushPersist() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (_prefs == null) return;
    await _writePublicNow();
    await _writeSettingsNow();
  }

  Future<void> _writePublicNow() async {
    if (_prefs == null) return;
    final payload = jsonEncode({
      'v': 2,
      'collections': _collections.map((c) => c.toJson()).toList(),
      'notes': _publicNotes.map((n) => n.toJson()).toList(),
    });
    await _prefs!.setString(_publicDocKey, payload);
  }

  Future<void> _writeSettingsNow() async {
    if (_prefs == null) return;
    final payload = jsonEncode({
      'isDarkMode': _isDarkMode,
      'viewMode': _viewMode.name,
      'firstLaunchMs': _firstLaunchMs,
      'lastPromptMs': _lastPromptMs,
      'cachedVaultCount': _cachedVaultCount,
      'lastBackupAt': _lastBackupAt?.toIso8601String(),
    });
    await _prefs!.setString(_settingsKey, payload);
  }

  Future<void> _writePinMetaNow() async {
    if (_prefs == null) return;
    if (_pinHashB64 == null || _pinSaltB64 == null) {
      await _prefs!.remove(_pinMetaKey);
      return;
    }
    await _prefs!.setString(
      _pinMetaKey,
      jsonEncode({
        'hash': _pinHashB64,
        'salt': _pinSaltB64,
        'len': _pinLength,
        'fails': _failedPinAttempts,
        'lockedUntilMs': _lockedUntilMs,
      }),
    );
  }

  Future<void> _writeVaultEncryptedNow() async {
    _cachedVaultCount =
        _vaultNotes.where((n) => !n.isDeleted).length + _vaultPasswords.length;
    if (_prefs == null) return;
    final masterKey = await _getOrCreateMasterKey();
    final payload = jsonEncode({
      'v': 2,
      'notes': _vaultNotes.map((n) => n.toJson()).toList(),
      'passwords': _vaultPasswords.map((p) => p.toJson()).toList(),
    });
    final encrypted = await VaultCrypto.encryptString(payload, masterKey);
    await _prefs!.setString(_vaultBlobKey, encrypted);
    await _writeSettingsNow();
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

  void toggleDarkMode([bool? value]) {
    _isDarkMode = value ?? !_isDarkMode;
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
  }) async {
    final existingColMap = {for (final c in _collections) c.id: c};
    var changed = false;

    for (final rc in remoteCollections) {
      if (!existingColMap.containsKey(rc.id)) {
        _collections.add(rc);
        changed = true;
      }
    }

    final localNoteIdx = {
      for (var i = 0; i < _publicNotes.length; i++) _publicNotes[i].id: i,
    };

    for (final rn in remoteNotes) {
      if (rn.inVault) continue;
      final idx = localNoteIdx[rn.id];
      if (idx == null) {
        _publicNotes.add(rn);
        changed = true;
      } else {
        final local = _publicNotes[idx];
        if (rn.updatedAt.isAfter(local.updatedAt)) {
          _publicNotes[idx] = rn.copyWith(inVault: false);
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
  }) {
    final now = DateTime.now();
    final validCol = ensureValidCollection(collectionId);
    final targetList = inVault ? _vaultNotes : _publicNotes;
    final note = StickyNote(
      id: _nextId('note'),
      title: title.trim(),
      content: content.trim(),
      collectionId: validCol,
      colorId: colorId,
      importance: importance,
      inVault: inVault,
      sortOrder: _nextTopSortOrder(targetList),
      createdAt: now,
      updatedAt: now,
    );
    if (inVault) {
      _vaultNotes.insert(0, note);
      unawaited(_writeVaultEncryptedNow());
    } else {
      _publicNotes.insert(0, note);
      _schedulePersistPublic();
    }
    notifyListeners();
    return note;
  }

  bool updateNote(StickyNote updated) {
    final safeCol = ensureValidCollection(updated.collectionId);
    final cleaned = updated.copyWith(
      collectionId: safeCol,
      updatedAt: DateTime.now(),
    );

    final pubIdx = _publicNotes.indexWhere((n) => n.id == cleaned.id);
    if (pubIdx != -1) {
      if (_publicNotes[pubIdx].isDeleted) return false;
      if (cleaned.inVault) {
        _publicNotes.removeAt(pubIdx);
        _vaultNotes.insert(
          0,
          cleaned.copyWith(sortOrder: _nextTopSortOrder(_vaultNotes)),
        );
        _schedulePersistPublic();
        unawaited(_writeVaultEncryptedNow());
      } else {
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
          _publicNotes.insert(
            0,
            cleaned.copyWith(sortOrder: _nextTopSortOrder(_publicNotes)),
          );
          _schedulePersistPublic();
        } else {
          _vaultNotes[vIdx] = cleaned;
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
    _publicNotes[idx] = _publicNotes[idx].copyWith(
      clearDeletedAt: true,
      updatedAt: DateTime.now(),
    );
    _schedulePersistPublic();
    notifyListeners();
  }

  void permanentlyDeleteFromTrash(String id) {
    _publicNotes.removeWhere((n) => n.id == id && n.isDeleted);
    _schedulePersistPublic();
    notifyListeners();
  }

  void emptyTrash() {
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

    var changedVault = false;
    var changedPublic = false;
    for (var i = 0; i < reordered.length; i++) {
      final noteId = reordered[i].id;
      final newOrder = sortedSlots[i];
      final pubIdx = _publicNotes.indexWhere((n) => n.id == noteId);
      if (pubIdx != -1) {
        _publicNotes[pubIdx] = _publicNotes[pubIdx].copyWith(sortOrder: newOrder);
        changedPublic = true;
      } else if (_vaultUnlocked) {
        final vIdx = _vaultNotes.indexWhere((n) => n.id == noteId);
        if (vIdx != -1) {
          _vaultNotes[vIdx] = _vaultNotes[vIdx].copyWith(sortOrder: newOrder);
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
    final index = _vaultPasswords.indexWhere((p) => p.id == updated.id);
    if (index == -1) return;
    _vaultPasswords[index] = updated.copyWith(updatedAt: DateTime.now());
    unawaited(_writeVaultEncryptedNow());
    notifyListeners();
  }

  void deleteVaultPassword(String id) {
    _vaultPasswords.removeWhere((p) => p.id == id);
    unawaited(_writeVaultEncryptedNow());
    notifyListeners();
  }

  SwipeRecord? classifyNote(String noteId, NoteImportance importance) {
    final index = _publicNotes.indexWhere((n) => n.id == noteId);
    if (index == -1) return null;
    final prev = _publicNotes[index];
    final record = SwipeRecord(
      noteId: noteId,
      previousImportance: prev.importance,
      previousSwipedAt: prev.swipedAt,
      newImportance: importance,
    );
    _publicNotes[index] = prev.copyWith(
      importance: importance,
      swipedAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    _schedulePersistPublic();
    notifyListeners();
    return record;
  }

  void restoreSwipe(SwipeRecord record) {
    final index = _publicNotes.indexWhere((n) => n.id == record.noteId);
    if (index == -1) return;
    _publicNotes[index] = _publicNotes[index].copyWith(
      importance: record.previousImportance,
      swipedAt: record.previousSwipedAt,
      clearSwipedAt: record.previousSwipedAt == null,
      updatedAt: DateTime.now(),
    );
    _schedulePersistPublic();
    notifyListeners();
  }

  Future<void> toggleVault(String noteId, bool moveToVault) async {
    if (moveToVault) {
      if (!_vaultUnlocked && hasVaultPin) return;
      final pubIdx = _publicNotes.indexWhere((n) => n.id == noteId);
      if (pubIdx == -1) return;
      final note = _publicNotes.removeAt(pubIdx);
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
      emoji: emoji.trim().isEmpty ? '🗂️' : emoji.trim(),
      colorId: colorId,
      createdAt: DateTime.now(),
    );
    _collections.add(col);
    _schedulePersistPublic();
    notifyListeners();
    return col;
  }

  void updateCollection(NoteCollection updated) {
    final idx = _collections.indexWhere((c) => c.id == updated.id);
    if (idx == -1) return;
    _collections[idx] = updated;
    _schedulePersistPublic();
    notifyListeners();
  }

  void deleteCollection(String collectionId, {String? moveNotesToCollectionId}) {
    if (_collections.length <= 1) return;
    final fallbackId = (moveNotesToCollectionId != null &&
            moveNotesToCollectionId != collectionId &&
            _collections.any((c) => c.id == moveNotesToCollectionId))
        ? moveNotesToCollectionId
        : _collections.firstWhere((c) => c.id != collectionId).id;

    for (var i = 0; i < _publicNotes.length; i++) {
      if (_publicNotes[i].collectionId == collectionId) {
        _publicNotes[i] = _publicNotes[i].copyWith(collectionId: fallbackId);
      }
    }
    _collections.removeWhere((c) => c.id == collectionId);
    _schedulePersistPublic();
    notifyListeners();
  }

  Future<void> _setPinHashInternal(String pin) async {
    final salt = VaultCrypto.randomBytes(16);
    final hash = await VaultCrypto.derivePinHash(
      pin,
      salt,
      useIsolate: _useCryptoIsolate,
    );
    _pinSaltB64 = base64Encode(salt);
    _pinHashB64 = base64Encode(hash);
    _pinLength = pin.length;
    _failedPinAttempts = 0;
    _lockedUntilMs = 0;
    await _writePinMetaNow();
  }

  Future<void> setVaultPin(String pin) async {
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      throw ArgumentError('PIN must be 4 to 6 digits');
    }
    await _setPinHashInternal(pin);
    await _getOrCreateMasterKey();
    _vaultUnlocked = true;
    await _writeVaultEncryptedNow();
    notifyListeners();
  }

  Future<bool> checkPinOnly(String pin) async {
    if (!hasVaultPin) return false;
    if (isVaultLockedOut) return false;
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) return false;

    final salt = base64Decode(_pinSaltB64!);
    final expected = base64Decode(_pinHashB64!);
    final actual = await VaultCrypto.derivePinHash(
      pin,
      salt,
      useIsolate: _useCryptoIsolate,
    );
    final matches = VaultCrypto.constantTimeEquals(actual, expected);
    if (!matches) {
      _failedPinAttempts++;
      if (_failedPinAttempts >= 5) {
        final exponent = _failedPinAttempts - 5;
        final lockoutSecs = (30 * (1 << exponent)).clamp(30, 3600);
        _lockedUntilMs =
            DateTime.now().millisecondsSinceEpoch + lockoutSecs * 1000;
      }
      await _writePinMetaNow();
      notifyListeners();
      return false;
    }

    _failedPinAttempts = 0;
    _lockedUntilMs = 0;
    await _writePinMetaNow();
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
    final encrypted = _prefs!.getString(_vaultBlobKey);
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
    _vaultUnlocked = false;
    _vaultNotes = [];
    _vaultPasswords = [];
    _cachedVaultCount = 0;
    _pinHashB64 = null;
    _pinSaltB64 = null;
    _pinLength = 4;
    _failedPinAttempts = 0;
    _lockedUntilMs = 0;
    _inMemoryMasterKey = null;
    if (_prefs != null) {
      await _prefs!.remove(_vaultBlobKey);
      await _prefs!.remove(_pinMetaKey);
      await _prefs!.remove(_wrappedKeyKey);
      await _writeSettingsNow();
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
    } else {
      final existingColIds = _collections.map((c) => c.id).toSet();
      for (final c in cols) {
        if (!existingColIds.contains(c.id)) {
          _collections.add(c);
          existingColIds.add(c.id);
        }
      }
      final existingNoteIds = _publicNotes.map((n) => n.id).toSet();
      for (final n in notes) {
        if (!existingNoteIds.contains(n.id)) {
          _publicNotes.add(n);
          existingNoteIds.add(n.id);
        }
      }
    }

    var importedCount = notes.length;
    if (_vaultUnlocked && decoded['vaultIncluded'] == true) {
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
    return importedCount;
  }

  void resetToDemo() {
    _seedDefaults(includeSampleVault: false);
    _schedulePersistPublic();
    notifyListeners();
  }

  List<NoteCollection> _defaultCollections() {
    final now = DateTime.now();
    return [
      NoteCollection(
        id: 'weekly_ideas',
        name: 'Weekly Ideas',
        emoji: '💡',
        colorId: 'cloud',
        createdAt: now.subtract(const Duration(days: 5)),
      ),
      NoteCollection(
        id: 'creative_reels',
        name: 'Creative Reels',
        emoji: '🎬',
        colorId: 'pink',
        createdAt: now.subtract(const Duration(days: 4)),
      ),
      NoteCollection(
        id: 'work_sprint',
        name: 'Work & Sprint',
        emoji: '⚡',
        colorId: 'violet',
        createdAt: now.subtract(const Duration(days: 3)),
      ),
      NoteCollection(
        id: 'personal_life',
        name: 'Personal',
        emoji: '🌿',
        colorId: 'butter',
        createdAt: now.subtract(const Duration(days: 2)),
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
}
