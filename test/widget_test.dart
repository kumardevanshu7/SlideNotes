import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slide_notes/main.dart';
import 'package:slide_notes/models/note_models.dart';
import 'package:slide_notes/screens/home_screen.dart';
import 'package:slide_notes/services/auth_sync_service.dart';
import 'package:slide_notes/services/ota_update_service.dart';
import 'package:slide_notes/state/notes_store.dart';
import 'package:slide_notes/theme/app_theme.dart';

Future<NotesStore> _createInMemoryStore() async {
  final store = NotesStore(useCryptoIsolate: false);
  await store.load();
  return store;
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  group('Security, persistence & corruption safety tests', () {
    test('Vault data and PIN are encrypted at rest and scrubbed on lock', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();

      await store.setVaultPin('2580');
      store.addNote(
        title: 'Secret Nuclear Launch Codes',
        content: 'Alpha-99-Bravo',
        collectionId: store.defaultCollectionId,
        colorId: 'violet',
        inVault: true,
      );
      store.addVaultPassword(
        title: 'Samsung Fold Lock',
        type: VaultSecretType.pattern,
        patternPoints: const [0, 3, 6, 7],
      );
      await store.flushPersist();
      // Give unawaited vault write a tick to finish
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Verify raw SharedPreferences does not store PIN or secrets in plaintext
      for (final key in prefs.getKeys()) {
        final raw = prefs.get(key)?.toString() ?? '';
        expect(raw.contains('2580'), isFalse);
        expect(raw.contains('Secret Nuclear Launch Codes'), isFalse);
        expect(raw.contains('Alpha-99-Bravo'), isFalse);
        expect(raw.contains('Samsung Fold Lock'), isFalse);
      }

      // Lock scrubs decrypted items from RAM
      store.lockVault();
      expect(store.isVaultUnlocked, isFalse);
      expect(store.vaultNotes, isEmpty);
      expect(store.vaultPasswords, isEmpty);

      // Fresh instance starts locked and decrypts only with right PIN
      final reloaded = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await reloaded.load();
      expect(reloaded.isVaultUnlocked, isFalse);
      expect(reloaded.hasVaultPin, isTrue);

      expect(await reloaded.verifyVaultPin('0000'), isFalse);
      expect(await reloaded.verifyVaultPin('2580'), isTrue);
      expect(reloaded.isVaultUnlocked, isTrue);
      expect(reloaded.vaultNotes.first.title, 'Secret Nuclear Launch Codes');
      expect(reloaded.vaultPasswords.first.title, 'Samsung Fold Lock');
      expect(reloaded.vaultPasswords.first.patternPoints, equals([0, 3, 6, 7]));
    });

    test('Legacy v1 plaintext storage migrates cleanly to encrypted v2', () async {
      final now = DateTime.now().toIso8601String();
      SharedPreferences.setMockInitialValues({
        'slide_notes_seeded_v1': true,
        'slide_notes_vault_pin_v1': '4321',
        'slide_notes_collections_v1': jsonEncode([
          {
            'id': 'col_1',
            'name': 'Work',
            'emoji': '⚡',
            'colorId': 'violet',
            'createdAt': now,
          },
        ]),
        'slide_notes_items_v1': jsonEncode([
          {
            'id': 'n_pub',
            'title': 'Public Note',
            'content': 'Hello world',
            'collectionId': 'col_1',
            'colorId': 'cloud',
            'importance': 'unreviewed',
            'inVault': false,
            'createdAt': now,
            'updatedAt': now,
          },
          {
            'id': 'n_priv',
            'title': 'Migrated Vault Note',
            'content': 'Hidden secret',
            'collectionId': 'col_1',
            'colorId': 'butter',
            'importance': 'important',
            'inVault': true,
            'createdAt': now,
            'updatedAt': now,
          },
        ]),
        'slide_notes_vault_passwords_v1': jsonEncode([
          {
            'id': 'vp_1',
            'title': 'Old Phone',
            'type': 'number',
            'secretValue': '9988',
            'colorId': 'pink',
            'createdAt': now,
            'updatedAt': now,
          }
        ]),
      });

      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();

      // Old plaintext v1 keys removed
      expect(prefs.containsKey('slide_notes_items_v1'), isFalse);
      expect(prefs.containsKey('slide_notes_vault_pin_v1'), isFalse);
      expect(prefs.containsKey('slide_notes_vault_passwords_v1'), isFalse);

      expect(store.publicNotes.length, 1);
      expect(store.publicNotes.first.title, 'Public Note');

      expect(await store.verifyVaultPin('4321'), isTrue);
      expect(store.vaultNotes.single.title, 'Migrated Vault Note');
      expect(store.vaultPasswords.single.secretValue, '9988');
    });

    test('Corrupt JSON preserves raw snapshot and does not overwrite with demo data',
        () async {
      SharedPreferences.setMockInitialValues({
        'slide_notes_public_v2': '{broken-json-corrupt',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();

      expect(store.loadRecoveryWarning, isNotNull);
      expect(
        prefs.getKeys().any((k) => k.startsWith('slide_notes_corrupt_')),
        isTrue,
      );
      expect(prefs.getString('slide_notes_public_v2'), '{broken-json-corrupt');
    });

    test('PIN brute-force triggers lockout and invalid non-digit PIN is rejected',
        () async {
      final store = await _createInMemoryStore();
      await expectLater(store.setVaultPin('-123'), throwsArgumentError);
      await store.setVaultPin('1357');
      store.lockVault();

      for (var i = 0; i < 5; i++) {
        expect(await store.verifyVaultPin('0000'), isFalse);
      }
      expect(store.isVaultLockedOut, isTrue);
      expect(store.vaultLockoutRemainingSeconds, greaterThan(0));
      // Even correct PIN is blocked during lockout
      expect(await store.verifyVaultPin('1357'), isFalse);
    });

    test('Encrypted backup export and import round-trips safely', () async {
      final store = await _createInMemoryStore();
      store.addNote(
        title: 'Backup Proof Note',
        content: 'Must survive restore',
        collectionId: store.defaultCollectionId,
        colorId: 'sky',
      );

      final encrypted = await store.exportEncryptedBackup('my-pass-2026');
      expect(encrypted.startsWith('SLIDENOTES_ENC_V1:'), isTrue);
      expect(encrypted.contains('Backup Proof Note'), isFalse);

      final freshStore = await _createInMemoryStore();
      await expectLater(
        freshStore.importEncryptedBackup(
          encrypted,
          'wrong-pass',
          replaceExisting: true,
        ),
        throwsException,
      );

      final count = await freshStore.importEncryptedBackup(
        encrypted,
        'my-pass-2026',
        replaceExisting: true,
      );
      expect(count, greaterThan(0));
      expect(
        freshStore.publicNotes.any((n) => n.title == 'Backup Proof Note'),
        isTrue,
      );
    });

    test('Soft delete, Trash restore, filtered reorder, and checklist toggle work',
        () async {
      final store = await _createInMemoryStore();
      final note = store.publicNotes.first;
      final initialCount = store.totalPublicCount;

      expect(store.deleteNote(note.id), isTrue);
      expect(store.totalPublicCount, initialCount - 1);
      expect(store.trashCount, 1);

      store.restoreFromTrash(note.id);
      expect(store.totalPublicCount, initialCount);
      expect(store.trashCount, 0);

      // Reorder inside filtered importantNotes
      final impBefore = store.importantNotes;
      expect(impBefore.length, greaterThanOrEqualTo(2));
      store.reorderNotesInView(impBefore, impBefore[0].id, impBefore[1].id);
      expect(store.importantNotes[0].id, impBefore[1].id);
      expect(store.importantNotes[1].id, impBefore[0].id);

      // Checklist toggling
      const rawChecklist = '[ ] first\n[x] second';
      final toggled = NotePointParser.toggleChecklistLine(rawChecklist, 0);
      expect(toggled, '[x] first\n[x] second');
    });

    test('OTA manifest parser filters missed releases, sorts descending, and falls back to notes',
        () {
      final parsed = OtaVersionInfo.fromManifestJson(
        jsonEncode({
          'versionCode': 4,
          'versionName': '1.3.0',
          'apkUrl': 'https://example.com/apk/SlideNotes.apk',
          'notes': 'Cumulative release',
          'updatedAt': '2026-12-05T00:00:00Z',
          'releases': [
            {
              'versionCode': 1,
              'versionName': '1.0.0',
              'updatedAt': '2026-12-01T00:00:00Z',
              'points': ['Initial release'],
            },
            {
              'versionCode': 2,
              'versionName': '1.1.0',
              'updatedAt': '2026-12-02T00:00:00Z',
              'points': ['Bug fixes'],
            },
            {
              'versionCode': 4,
              'versionName': '1.3.0',
              'updatedAt': '2026-12-05T00:00:00Z',
              'points': ['Fast OTA'],
            },
            {
              'versionCode': 3,
              'versionName': '1.2.0',
              'updatedAt': '2026-12-04T00:00:00Z',
              'points': ['Dark polish'],
            },
          ],
        }),
        currentVersionCode: 1,
        currentVersionName: '1.0.0',
        mirrorSource: 'GitHub API',
      );

      expect(parsed.hasUpdate, isTrue);
      expect(parsed.versionCode, 4);
      expect(parsed.releases.map((r) => r.versionCode).toList(), [4, 3, 2]);

      final fallback = OtaVersionInfo.fromManifestJson(
        jsonEncode({
          'versionCode': 2,
          'versionName': '1.1.0',
          'apkUrl': 'https://example.com/apk/SlideNotes.apk',
          'notes': 'Faster sync; Cleaner toolbar',
          'updatedAt': '2026-12-05T00:00:00Z',
        }),
        currentVersionCode: 1,
        currentVersionName: '1.0.0',
      );
      expect(fallback.hasUpdate, isTrue);
      expect(fallback.releases.length, 1);
      expect(fallback.releases.first.points, ['Faster sync', 'Cleaner toolbar']);

      final upToDate = OtaVersionInfo.fromManifestJson(
        jsonEncode({'versionCode': 1, 'versionName': '1.0.0'}),
        currentVersionCode: 1,
        currentVersionName: '1.0.0',
      );
      expect(upToDate.hasUpdate, isFalse);
      expect(upToDate.releases, isEmpty);
    });
  });

  group('Widget & UI flow tests', () {
    testWidgets('Home renders Dark Mode, 4 top tabs, LIST style, and toggles theme',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      expect(store.isDarkMode, isTrue);

      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      expect(find.text('Slide Notes'), findsOneWidget);
      expect(find.text('All Notes'), findsOneWidget);
      expect(find.text('IMP Notes'), findsOneWidget);
      expect(find.text('Collections'), findsOneWidget);
      expect(find.text('Vault'), findsOneWidget);
      expect(find.text('Thrift Store Fashion'), findsOneWidget);
      expect(find.text('LIST'), findsWidgets);

      await tester.tap(find.byKey(const Key('theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(store.isDarkMode, isFalse);
    });

    testWidgets('36h backup reminder renders in proper English and opens backup sheet',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      store.setFirstLaunchForTest(
        DateTime.now().subtract(const Duration(hours: 40)),
      );

      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      expect(find.text('Back Up Your Slide Notes'), findsOneWidget);
      await tester.tap(find.byKey(const Key('backup_now_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Encrypted Backup & Restore'), findsOneWidget);
    });

    testWidgets(
        'Slide Notes deck: right swipe -> IMP Notes, left swipe -> Unimportant, undo restores',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final initialImp = store.impCount;
      final initialUnimp = store.unimportantCount;

      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('nav_slide_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Thrift Store Fashion'), findsOneWidget);
      await tester.tap(find.byKey(const Key('slide_right_btn')));
      await tester.pumpAndSettle();
      expect(store.impCount, initialImp + 1);

      expect(find.text('Mirror effect'), findsOneWidget);
      await tester.tap(find.byKey(const Key('slide_left_btn')));
      await tester.pumpAndSettle();
      expect(store.unimportantCount, initialUnimp + 1);

      await tester.tap(find.byKey(const Key('slide_undo_btn')));
      await tester.pumpAndSettle();
      expect(store.unimportantCount, initialUnimp);
      expect(find.text('Mirror effect'), findsOneWidget);
    });

    testWidgets(
        'Full-page editor creates Points note and deleting from full-page closes sheet',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      // Create via full page
      await tester.tap(find.byKey(const Key('home_fab_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('editor_title_field')),
        'Packing Checklist',
      );
      await tester.tap(find.byKey(const Key('editor_fullpage_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('fullpage_content_field')),
        '• Charger\n• Power bank',
      );
      await tester.tap(find.byKey(const Key('fullpage_save_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Packing Checklist'), findsOneWidget);

      // Re-open Packing Checklist, expand to full page, delete -> sheet closes too (P1-5)
      await tester.tap(find.text('Packing Checklist'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor_fullpage_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fullpage_delete_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('editor_save_btn')), findsNothing);
      expect(find.text('Note moved to Trash'), findsOneWidget);
    });

    testWidgets(
        'Vault PIN setup, 4-dot pattern entry, and auto-lock on app pause',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Vault'));
      await tester.pumpAndSettle();

      for (final d in ['1', '2', '3', '4']) {
        await tester.tap(find.byKey(Key('pin_key_$d')));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      for (final d in ['1', '2', '3', '4']) {
        await tester.tap(find.byKey(Key('pin_key_$d')));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Vault Unlocked · AES-256'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vault_add_password_btn')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('vpwd_title_field')),
        'My Pixel Phone',
      );
      await tester.pump();

      final padFinder = find.byKey(const Key('vpwd_pattern_pad'));
      await tester.ensureVisible(padFinder);
      await tester.pumpAndSettle();

      final topLeft = tester.getTopLeft(padFinder);
      final padSize = tester.getSize(padFinder);
      final p0 = topLeft + Offset(padSize.width * 0.16, padSize.height * 0.16);
      final p3 = topLeft + Offset(padSize.width * 0.16, padSize.height * 0.50);
      final p6 = topLeft + Offset(padSize.width * 0.16, padSize.height * 0.84);
      final p7 = topLeft + Offset(padSize.width * 0.50, padSize.height * 0.84);

      final gesture = await tester.startGesture(p0);
      await tester.pump();
      await gesture.moveTo(p3);
      await tester.pump();
      await gesture.moveTo(p6);
      await tester.pump();
      await gesture.moveTo(p7);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Path: 1 → 4 → 7 → 8'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vpwd_save_btn')));
      await tester.pumpAndSettle();

      expect(find.text('My Pixel Phone'), findsOneWidget);

      // App goes to background -> Vault auto-locks!
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(store.isVaultUnlocked, isFalse);

      // App returns to foreground -> frame renders Vault Locked
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.text('Vault Locked'), findsOneWidget);
    });

    testWidgets('Long-press dragging a sticky note reorders notes in the grid',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      final firstBefore = store.publicNotes[0].id;
      final secondBefore = store.publicNotes[1].id;

      final dragStart =
          tester.getCenter(find.byKey(Key('draggable_$firstBefore')));
      final dragEnd =
          tester.getCenter(find.byKey(Key('drag_target_$secondBefore')));

      final gesture = await tester.startGesture(dragStart);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(Offset.lerp(dragStart, dragEnd, 0.5)!);
      await tester.pump();
      await gesture.moveTo(dragEnd);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(store.publicNotes[0].id, secondBefore);
      expect(store.publicNotes[1].id, firstBefore);
    });

    testWidgets('OTA silent check, badge dot, missed changelog, download & permission states work',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final bridge = _FakeOtaPlatformBridge();
      bridge.nextCheckResult = OtaVersionInfo.fromManifestJson(
        jsonEncode({
          'versionCode': 3,
          'versionName': '1.2.0',
          'apkUrl': 'https://example.com/apk/SlideNotes.apk',
          'updatedAt': '2026-12-05T01:00:00Z',
          'releases': [
            {
              'versionCode': 3,
              'versionName': '1.2.0',
              'updatedAt': '2026-12-05T01:00:00Z',
              'points': ['Direct OTA APK installer'],
            },
            {
              'versionCode': 2,
              'versionName': '1.1.0',
              'updatedAt': '2026-12-03T10:00:00Z',
              'points': ['Faster encrypted search'],
            },
          ],
        }),
        currentVersionCode: 1,
        currentVersionName: '1.0.0',
        mirrorSource: 'GitHub API',
      );

      final otaController = OtaUpdateController(bridge: bridge);
      addTearDown(() async {
        otaController.dispose();
        await bridge.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: HomeScreen(store: store, otaController: otaController),
        ),
      );
      await tester.pumpAndSettle();

      // Top-bar update dot is visible without auto-popping modal on silent check
      expect(find.byKey(const Key('ota_header_btn')), findsOneWidget);
      expect(find.byKey(const Key('ota_update_dot')), findsOneWidget);
      expect(find.text('Update Available · v1.2.0'), findsNothing);

      // Tap toolbar OTA icon -> shows UpdateAvailable with LATEST & missed updates
      await tester.tap(find.byKey(const Key('ota_header_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Update Available · v1.2.0'), findsOneWidget);
      expect(find.text('LATEST'), findsOneWidget);
      expect(find.text('Direct OTA APK installer'), findsOneWidget);
      expect(find.text('PREVIOUS MISSED UPDATES'), findsOneWidget);
      expect(find.text('Faster encrypted search'), findsOneWidget);

      // Download & Install -> progress state -> permission prompt -> ready state
      await tester.tap(find.byKey(const Key('ota_download_install_btn')));
      await tester.pump();

      bridge.emit({
        'type': 'progress',
        'progress': 0.64,
        'percent': 64,
        'downloadedMb': 12.8,
        'totalMb': 20.0,
        'mirror': 'GitHub Raw',
      });
      await tester.pump();
      expect(find.text('Downloading v1.2.0...'), findsOneWidget);
      expect(find.text('64%'), findsOneWidget);
      expect(find.text('12.8 MB / 20.0 MB'), findsOneWidget);

      bridge.emit({'type': 'needs_permission'});
      await tester.pumpAndSettle();
      expect(find.text('Allow App Installs'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ota_open_settings_btn')));
      await tester.pump();
      expect(bridge.openedPermissionSettings, isTrue);

      bridge.emit({'type': 'ready_to_install'});
      await tester.pumpAndSettle();
      expect(find.text('Ready to Install v1.2.0'), findsOneWidget);

      // Test UpToDate + Error transitions cleanly
      bridge.nextCheckResult = const OtaVersionInfo(
        currentVersionCode: 3,
        currentVersionName: '1.2.0',
        versionCode: 3,
        versionName: '1.2.0',
        apkUrl: '',
        notes: 'Up to date',
        updatedAt: '2026-12-05T01:00:00Z',
        mirrorSource: 'GitHub API',
        hasUpdate: false,
        releases: [],
      );
      await otaController.checkForUpdate(silent: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ota_fetch_live_btn')), findsOneWidget);

      bridge.emit({'type': 'error', 'message': 'CDN stale build detected'});
      await tester.pumpAndSettle();
      expect(find.text('Update Check Failed'), findsOneWidget);
      expect(find.text('CDN stale build detected'), findsOneWidget);

      otaController.dismiss();
      await tester.pumpAndSettle();
      expect(find.text('Update Check Failed'), findsNothing);
    });

    testWidgets('OTA shows JustUpdated celebration dialog once when upgraded',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final bridge = _FakeOtaPlatformBridge()
        ..justUpdatedPayload = {'versionCode': 2, 'versionName': '1.1.0'};
      final otaController = OtaUpdateController(bridge: bridge);
      addTearDown(() async {
        otaController.dispose();
        await bridge.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: HomeScreen(store: store, otaController: otaController),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Updated to v1.1.0!'), findsOneWidget);
      await tester.tap(find.text('Awesome!'));
      await tester.pumpAndSettle();
      expect(find.text('Updated to v1.1.0!'), findsNothing);
    });

    testWidgets(
        'Editor shows interactive visual checkboxes instead of raw brackets and saves toggles',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      // Open existing checklist note ("to do:")
      await tester.tap(find.text('to do:'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('editor_checklist_widget')), findsOneWidget);
      expect(find.byKey(const Key('check_toggle_0')), findsOneWidget);
      expect(find.byKey(const Key('check_item_field_0')), findsOneWidget);
      expect(find.text('[ ] book stylist'), findsNothing);

      // Toggle first checkbox and add a new item cleanly
      await tester.tap(find.byKey(const Key('check_toggle_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add_check_item_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('check_item_field_4')),
        'publish reel',
      );
      await tester.tap(find.byKey(const Key('editor_save_btn')));
      await tester.pumpAndSettle();

      final savedTodo = store.publicNotes.firstWhere((n) => n.title == 'to do:');
      expect(savedTodo.content, contains('[x] book stylist'));
      expect(savedTodo.content, contains('[ ] publish reel'));
    });

    testWidgets(
        'Dropdown filters separate Points vs Checkbox and View dropdown switches Listing/Horizontal/1-2-3 Col',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      // Switch View Mode via dropdown -> Listing, Horizontal, 1 Col, 3 Col
      await tester.tap(find.byKey(const Key('view_mode_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('view_mode_opt_list')));
      await tester.pumpAndSettle();
      expect(store.viewMode, NotesViewMode.list);
      expect(find.byKey(const Key('notes_list_view')), findsOneWidget);

      await tester.tap(find.byKey(const Key('view_mode_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('view_mode_opt_horizontal')));
      await tester.pumpAndSettle();
      expect(store.viewMode, NotesViewMode.horizontal);
      expect(find.byKey(const Key('notes_horizontal_view')), findsOneWidget);

      await tester.tap(find.byKey(const Key('view_mode_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('view_mode_opt_grid3')));
      await tester.pumpAndSettle();
      expect(store.viewMode, NotesViewMode.grid3);
      expect(find.byKey(const Key('notes_grid_grid3')), findsOneWidget);

      await tester.tap(find.byKey(const Key('view_mode_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('view_mode_opt_grid1')));
      await tester.pumpAndSettle();
      expect(store.viewMode, NotesViewMode.grid1);

      // Filter by Checkbox -> shows 'to do:', hides bullet/plain notes
      await tester.tap(find.byKey(const Key('content_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('content_filter_opt_checklist')));
      await tester.pumpAndSettle();
      expect(find.text('to do:'), findsOneWidget);
      expect(find.text('App Launch Points'), findsNothing);
      expect(find.text('Thrift Store Fashion'), findsNothing);

      // Filter by Points -> shows bullet/numbered points, hides pure checklist
      await tester.tap(find.byKey(const Key('content_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('content_filter_opt_points')));
      await tester.pumpAndSettle();
      expect(find.text('App Launch Points'), findsOneWidget);
      expect(find.text('to do:'), findsNothing);
    });

    testWidgets(
        'Login header button signs in user, syncs public cloud notes without Vault leaks, and signs out',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final backend = _FakeAuthSyncBackend();
      backend.remoteNotes = [
        StickyNote(
          id: 'cloud_1',
          title: 'Cloud Synced Idea',
          content: '[ ] Review cloud sync',
          collectionId: 'weekly_ideas',
          colorId: 'mint',
          inVault: false,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
        StickyNote(
          id: 'cloud_vault_leak',
          title: 'Should Be Ignored',
          content: 'Secret',
          collectionId: 'weekly_ideas',
          colorId: 'violet',
          inVault: true,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      ];
      final authSync = AuthSyncService(store: store, backend: backend);
      final otaBridge = _FakeOtaPlatformBridge()
        ..nextCheckResult = const OtaVersionInfo(
          currentVersionCode: 1,
          currentVersionName: '1.0.0',
          versionCode: 1,
          versionName: '1.0.0',
          apkUrl: '',
          notes: '',
          updatedAt: '',
          mirrorSource: 'GitHub',
          hasUpdate: false,
          releases: [],
        );
      final otaController = OtaUpdateController(bridge: otaBridge);
      addTearDown(() async {
        authSync.dispose();
        await backend.dispose();
        otaController.dispose();
        await otaBridge.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: HomeScreen(
            store: store,
            otaController: otaController,
            authSync: authSync,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('account_header_btn')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('login_email_field')),
        'devanshu@example.com',
      );
      await tester.enterText(
        find.byKey(const Key('login_password_field')),
        'secret123',
      );
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();

      expect(authSync.isSignedIn, isTrue);
      expect(find.text('devanshu@example.com'), findsOneWidget);
      expect(
        store.publicNotes.any((n) => n.id == 'cloud_1'),
        isTrue,
      );
      expect(
        store.publicNotes.any((n) => n.id == 'cloud_vault_leak'),
        isFalse,
      );

      await tester.tap(find.byKey(const Key('account_signout_btn')));
      await tester.pumpAndSettle();
      expect(authSync.isSignedIn, isFalse);
      expect(find.text('Sign In'), findsWidgets);
    });
  });
}

class _FakeAuthSyncBackend implements AuthSyncBackend {
  final StreamController<AuthUserProfile?> _authCtrl =
      StreamController<AuthUserProfile?>.broadcast();
  AuthUserProfile? _current;
  List<StickyNote> remoteNotes = [];
  List<NoteCollection> remoteCollections = [];

  Future<void> dispose() => _authCtrl.close();

  @override
  Future<bool> initialize() async => true;

  @override
  Stream<AuthUserProfile?> get authStateChanges => _authCtrl.stream;

  @override
  AuthUserProfile? get currentUser => _current;

  @override
  Future<AuthUserProfile> signInWithEmail(String email, String password) async {
    _current = AuthUserProfile(
      uid: 'uid_test_1',
      email: email,
      displayName: email.split('@').first,
      provider: 'password',
    );
    _authCtrl.add(_current);
    return _current!;
  }

  @override
  Future<AuthUserProfile> registerWithEmail(
    String email,
    String password,
    String displayName,
  ) async {
    _current = AuthUserProfile(
      uid: 'uid_test_1',
      email: email,
      displayName: displayName.isEmpty ? email.split('@').first : displayName,
      provider: 'password',
    );
    _authCtrl.add(_current);
    return _current!;
  }

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<AuthUserProfile> signInWithGoogle() async {
    _current = const AuthUserProfile(
      uid: 'uid_google_1',
      email: 'google@example.com',
      displayName: 'Google User',
      provider: 'google',
    );
    _authCtrl.add(_current);
    return _current!;
  }

  @override
  Future<void> signOut() async {
    _current = null;
    _authCtrl.add(null);
  }

  @override
  Future<int> syncNotesAndCollections({
    required AuthUserProfile user,
    required NotesStore store,
  }) async {
    await store.mergeFromCloud(
      remoteCollections: remoteCollections,
      remoteNotes: remoteNotes,
    );
    return store.publicNotes.length;
  }

  @override
  Future<void> uploadEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
  }) async {}

  @override
  Future<int> restoreEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
    required bool replaceExisting,
  }) async =>
      0;
}

class _FakeOtaPlatformBridge implements OtaPlatformBridge {
  final StreamController<Map<dynamic, dynamic>> _controller =
      StreamController<Map<dynamic, dynamic>>.broadcast();

  Map<String, dynamic>? justUpdatedPayload;
  OtaVersionInfo? nextCheckResult;
  bool openedPermissionSettings = false;

  void emit(Map<String, dynamic> event) {
    _controller.add(event);
  }

  Future<void> dispose() => _controller.close();

  @override
  Stream<Map<dynamic, dynamic>> get events => _controller.stream;

  @override
  Future<Map<String, dynamic>?> consumeJustUpdated() async =>
      justUpdatedPayload;

  @override
  Future<OtaVersionInfo> checkForUpdate({
    String? githubRepo,
    String? liveSiteBaseUrl,
  }) async {
    return nextCheckResult!;
  }

  @override
  Future<void> downloadAndInstall(
    OtaVersionInfo info, {
    String? githubRepo,
    String? liveSiteBaseUrl,
  }) async {}

  @override
  Future<void> openInstallPermissionSettings() async {
    openedPermissionSettings = true;
  }

  @override
  Future<bool> retryInstallPending() async => true;
}
