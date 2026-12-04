import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models/note_models.dart';
import '../state/notes_store.dart';

class AuthUserProfile {
  final String uid;
  final String email;
  final String displayName;
  final String provider;

  const AuthUserProfile({
    required this.uid,
    required this.email,
    required this.displayName,
    this.provider = 'password',
  });

  String get initials {
    final source = displayName.trim().isNotEmpty ? displayName.trim() : email.trim();
    if (source.isEmpty) return 'U';
    final parts = source.split(RegExp(r'[\s@._-]+')).where((s) => s.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return source[0].toUpperCase();
  }
}

abstract class AuthSyncBackend {
  Future<bool> initialize();
  Stream<AuthUserProfile?> get authStateChanges;
  AuthUserProfile? get currentUser;
  Future<AuthUserProfile> signInWithEmail(String email, String password);
  Future<AuthUserProfile> registerWithEmail(
    String email,
    String password,
    String displayName,
  );
  Future<void> sendPasswordReset(String email);
  Future<AuthUserProfile> signInWithGoogle();
  Future<void> signOut();
  Future<int> syncNotesAndCollections({
    required AuthUserProfile user,
    required NotesStore store,
  });
  Future<void> uploadEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
  });
  Future<int> restoreEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
    required bool replaceExisting,
  });
}

class AuthFriendlyException implements Exception {
  final String message;
  const AuthFriendlyException(this.message);

  @override
  String toString() => message;
}

class FirebaseAuthSyncBackend implements AuthSyncBackend {
  bool _initialized = false;

  @override
  Future<bool> initialize() async {
    if (_initialized) return true;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _initialized = true;
      return true;
    } catch (_) {
      _initialized = false;
      return false;
    }
  }

  AuthUserProfile? _fromFirebaseUser(User? user) {
    if (user == null || user.isAnonymous) return null;
    final provider = user.providerData.any((p) => p.providerId == 'google.com')
        ? 'google'
        : 'password';
    final email = (user.email ?? '').trim();
    final name = (user.displayName ?? '').trim();
    return AuthUserProfile(
      uid: user.uid,
      email: email,
      displayName: name.isNotEmpty
          ? name
          : (email.contains('@') ? email.split('@').first : 'Slide Notes User'),
      provider: provider,
    );
  }

  @override
  Stream<AuthUserProfile?> get authStateChanges {
    if (!_initialized) return const Stream<AuthUserProfile?>.empty();
    return FirebaseAuth.instance.authStateChanges().map(_fromFirebaseUser);
  }

  @override
  AuthUserProfile? get currentUser {
    if (!_initialized) return null;
    return _fromFirebaseUser(FirebaseAuth.instance.currentUser);
  }

  Future<void> _ensureInitialized() async {
    final ok = await initialize();
    if (!ok) {
      throw const AuthFriendlyException(
        'Cloud login is unavailable on this build (missing Firebase config). Local notes and encrypted backup remain active.',
      );
    }
  }

  String _mapAuthError(FirebaseAuthException e) {
    switch (e.code) {
      case 'user-not-found':
        return 'No account found for this email. Tap Create Account first.';
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect email or password.';
      case 'email-already-in-use':
        return 'An account already exists for this email. Try Signing In.';
      case 'weak-password':
        return 'Choose a stronger password (at least 6 characters).';
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'too-many-requests':
        return 'Too many login attempts. Wait a moment before trying again.';
      case 'network-request-failed':
        return 'No internet connection. Check your network and try again.';
      case 'operation-not-allowed':
        return 'This sign-in method is not enabled in Firebase Authentication.';
      default:
        return e.message ?? 'Authentication failed (${e.code}).';
    }
  }

  @override
  Future<AuthUserProfile> signInWithEmail(String email, String password) async {
    await _ensureInitialized();
    try {
      final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final profile = _fromFirebaseUser(cred.user);
      if (profile == null) {
        throw const AuthFriendlyException('Could not load user session.');
      }
      return profile;
    } on FirebaseAuthException catch (e) {
      throw AuthFriendlyException(_mapAuthError(e));
    }
  }

  @override
  Future<AuthUserProfile> registerWithEmail(
    String email,
    String password,
    String displayName,
  ) async {
    await _ensureInitialized();
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final cleanName = displayName.trim();
      if (cleanName.isNotEmpty && cred.user != null) {
        await cred.user!.updateDisplayName(cleanName);
        await cred.user!.reload();
      }
      final current = FirebaseAuth.instance.currentUser ?? cred.user;
      final profile = _fromFirebaseUser(current);
      if (profile == null) {
        throw const AuthFriendlyException('Account created, but session failed to start.');
      }
      return profile;
    } on FirebaseAuthException catch (e) {
      throw AuthFriendlyException(_mapAuthError(e));
    }
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    await _ensureInitialized();
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      throw AuthFriendlyException(_mapAuthError(e));
    }
  }

  @override
  Future<AuthUserProfile> signInWithGoogle() async {
    await _ensureInitialized();
    try {
      final googleUser = await GoogleSignIn().signIn();
      if (googleUser == null) {
        throw const AuthFriendlyException('Google Sign-In was cancelled.');
      }
      final googleAuth = await googleUser.authentication;
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      final userCred =
          await FirebaseAuth.instance.signInWithCredential(credential);
      final profile = _fromFirebaseUser(userCred.user);
      if (profile == null) {
        throw const AuthFriendlyException('Google Sign-In returned an empty user.');
      }
      return profile;
    } on PlatformException catch (e) {
      final details = '${e.code} ${e.message ?? ''}'.toLowerCase();
      if (details.contains('10') ||
          details.contains('developer') ||
          details.contains('sign_in_failed')) {
        throw const AuthFriendlyException(
          'Google Sign-In needs your SHA-1 fingerprint + freshly downloaded google-services.json in Firebase Console. You can sign in right away using Email & Password!',
        );
      }
      throw AuthFriendlyException(
        e.message ?? 'Google Sign-In failed on this device.',
      );
    } on FirebaseAuthException catch (e) {
      throw AuthFriendlyException(_mapAuthError(e));
    }
  }

  @override
  Future<void> signOut() async {
    if (!_initialized) return;
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await FirebaseAuth.instance.signOut();
  }

  static String _cap(String value, int maxLen) {
    final trimmed = value;
    if (trimmed.length <= maxLen) return trimmed;
    return trimmed.substring(0, maxLen);
  }

  @override
  Future<int> syncNotesAndCollections({
    required AuthUserProfile user,
    required NotesStore store,
  }) async {
    await _ensureInitialized();
    final db = FirebaseFirestore.instance;
    final userDoc = db.collection('users').doc(user.uid);
    final nowIso = DateTime.now().toIso8601String();

    // 1. Update user profile doc strictly matching firestore.rules
    await userDoc.set({
      'email': _cap(user.email, 254),
      'displayName': _cap(user.displayName, 120),
      'updatedAt': nowIso,
      'lastSyncAt': nowIso,
    }, SetOptions(merge: true));

    // 2. Pull remote collections & public notes
    final remoteColsSnap = await userDoc.collection('collections').get();
    final remoteCols = <NoteCollection>[];
    for (final doc in remoteColsSnap.docs) {
      try {
        remoteCols.add(NoteCollection.fromJson(doc.data()));
      } catch (_) {}
    }

    final remoteNotesSnap = await userDoc.collection('notes').get();
    final remoteNotes = <StickyNote>[];
    for (final doc in remoteNotesSnap.docs) {
      try {
        final parsed = StickyNote.fromJson(doc.data());
        if (!parsed.inVault) {
          remoteNotes.add(parsed);
        }
      } catch (_) {}
    }

    await store.mergeFromCloud(
      remoteCollections: remoteCols,
      remoteNotes: remoteNotes,
    );

    // 3. Push all local collections & public (non-Vault) notes strictly within rule limits
    final batch = db.batch();
    for (final c in store.collections) {
      final safeName = c.name.trim().isEmpty ? 'Notes' : c.name.trim();
      batch.set(userDoc.collection('collections').doc(c.id), {
        'id': _cap(c.id, 128),
        'name': _cap(safeName, 80),
        'emoji': _cap(c.emoji, 16),
        'colorId': _cap(c.colorId, 32),
        'createdAt': _cap(c.createdAt.toIso8601String(), 64),
      });
    }

    var pushedNotes = 0;
    for (final n in store.allPublicNotesIncludingDeleted) {
      if (n.inVault) continue; // Vault items never sent to /notes/ in plaintext
      batch.set(userDoc.collection('notes').doc(n.id), {
        'id': _cap(n.id, 128),
        'title': _cap(n.title, 300),
        'content': _cap(n.content, 50000),
        'collectionId': _cap(n.collectionId, 128),
        'colorId': _cap(n.colorId, 32),
        'importance': n.importance.name,
        'inVault': false,
        'sortOrder': n.sortOrder,
        'createdAt': _cap(n.createdAt.toIso8601String(), 64),
        'updatedAt': _cap(n.updatedAt.toIso8601String(), 64),
        'swipedAt': n.swipedAt != null ? _cap(n.swipedAt!.toIso8601String(), 64) : null,
        'deletedAt': n.deletedAt != null ? _cap(n.deletedAt!.toIso8601String(), 64) : null,
      });
      pushedNotes++;
    }

    await batch.commit();
    return math.max(pushedNotes, remoteNotes.length);
  }

  @override
  Future<void> uploadEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
  }) async {
    await _ensureInitialized();
    final ciphertext = await store.exportEncryptedBackup(passphrase);
    if (ciphertext.length > 500000) {
      throw const AuthFriendlyException(
        'Backup exceeds cloud single-document limit. Export locally instead.',
      );
    }
    final nowIso = DateTime.now().toIso8601String();
    final userDoc = FirebaseFirestore.instance.collection('users').doc(user.uid);
    await userDoc.collection('backups').doc('latest').set({
      'v': 1,
      'ciphertext': ciphertext,
      'updatedAt': nowIso,
      'salt': 'aes256gcm',
    });
  }

  @override
  Future<int> restoreEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
    required bool replaceExisting,
  }) async {
    await _ensureInitialized();
    final snap = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('backups')
        .doc('latest')
        .get();
    final data = snap.data();
    final cipher = data?['ciphertext']?.toString();
    if (!snap.exists || cipher == null || cipher.isEmpty) {
      throw const AuthFriendlyException(
        'No encrypted cloud backup found on this account yet.',
      );
    }
    return store.importEncryptedBackup(
      cipher,
      passphrase,
      replaceExisting: replaceExisting,
    );
  }
}

class AuthSyncService extends ChangeNotifier {
  final AuthSyncBackend _backend;
  final NotesStore _store;

  StreamSubscription<AuthUserProfile?>? _authSub;
  Timer? _syncDebounce;
  bool _initialized = false;
  bool _firebaseReady = false;
  bool _isBusy = false;
  bool _isSyncing = false;
  AuthUserProfile? _user;
  DateTime? _lastSyncAt;
  String? _lastError;

  AuthSyncService({
    required NotesStore store,
    AuthSyncBackend? backend,
  })  : _store = store,
        _backend = backend ?? FirebaseAuthSyncBackend() {
    _store.onPublicDataChanged = _handleLocalPublicChange;
  }

  bool get isInitialized => _initialized;
  bool get isFirebaseReady => _firebaseReady;
  bool get isBusy => _isBusy;
  bool get isSyncing => _isSyncing;
  bool get isSignedIn => _user != null;
  AuthUserProfile? get user => _user;
  DateTime? get lastSyncAt => _lastSyncAt;
  String? get lastError => _lastError;

  Future<void> initializeInBackground() async {
    if (_initialized) return;
    _initialized = true;
    _firebaseReady = await _backend.initialize();
    if (_firebaseReady) {
      _user = _backend.currentUser;
      _authSub = _backend.authStateChanges.listen((u) {
        final becameSignedIn = u != null && _user?.uid != u.uid;
        _user = u;
        notifyListeners();
        if (becameSignedIn) {
          unawaited(syncNow(silent: true));
        }
      });
      if (_user != null) {
        unawaited(syncNow(silent: true));
      }
    }
    notifyListeners();
  }

  void _handleLocalPublicChange() {
    if (!isSignedIn || !_firebaseReady) return;
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(seconds: 2), () {
      unawaited(syncNow(silent: true));
    });
  }

  Future<bool> signInWithEmail(String email, String password) async {
    return _runAuthAction(() async {
      _user = await _backend.signInWithEmail(email, password);
      await syncNow(silent: true);
    });
  }

  Future<bool> registerWithEmail(
    String email,
    String password,
    String displayName,
  ) async {
    return _runAuthAction(() async {
      _user = await _backend.registerWithEmail(email, password, displayName);
      await syncNow(silent: true);
    });
  }

  Future<bool> sendPasswordReset(String email) async {
    return _runAuthAction(() => _backend.sendPasswordReset(email));
  }

  Future<bool> signInWithGoogle() async {
    return _runAuthAction(() async {
      _user = await _backend.signInWithGoogle();
      await syncNow(silent: true);
    });
  }

  Future<void> signOut() async {
    _syncDebounce?.cancel();
    await _backend.signOut();
    _user = null;
    _lastError = null;
    notifyListeners();
  }

  Future<bool> syncNow({bool silent = false}) async {
    final current = _user;
    if (current == null || _isSyncing) return false;
    _isSyncing = true;
    if (!silent) _lastError = null;
    notifyListeners();
    try {
      await _backend.syncNotesAndCollections(user: current, store: _store);
      _lastSyncAt = DateTime.now();
      return true;
    } catch (e) {
      if (!silent) {
        _lastError = _readableError(e);
      }
      return false;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<bool> uploadEncryptedBackup(String passphrase) async {
    final current = _user;
    if (current == null) return false;
    return _runAuthAction(
      () => _backend.uploadEncryptedCloudBackup(
        user: current,
        store: _store,
        passphrase: passphrase,
      ),
    );
  }

  Future<int?> restoreEncryptedBackup(
    String passphrase, {
    bool replaceExisting = false,
  }) async {
    final current = _user;
    if (current == null) return null;
    _isBusy = true;
    _lastError = null;
    notifyListeners();
    try {
      return await _backend.restoreEncryptedCloudBackup(
        user: current,
        store: _store,
        passphrase: passphrase,
        replaceExisting: replaceExisting,
      );
    } catch (e) {
      _lastError = _readableError(e);
      return null;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void clearError({bool notify = true}) {
    _lastError = null;
    if (notify) {
      notifyListeners();
    }
  }

  Future<bool> _runAuthAction(Future<void> Function() action) async {
    _isBusy = true;
    _lastError = null;
    notifyListeners();
    try {
      await action();
      return true;
    } catch (e) {
      _lastError = _readableError(e);
      return false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  String _readableError(Object e) {
    if (e is AuthFriendlyException) return e.message;
    return e.toString().replaceFirst('Exception: ', '');
  }

  @override
  void dispose() {
    _syncDebounce?.cancel();
    _authSub?.cancel();
    if (_store.onPublicDataChanged == _handleLocalPublicChange) {
      _store.onPublicDataChanged = null;
    }
    super.dispose();
  }
}
