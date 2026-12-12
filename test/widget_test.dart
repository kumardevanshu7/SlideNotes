import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slide_notes/main.dart';
import 'package:slide_notes/models/collection_icons.dart';
import 'package:slide_notes/models/note_models.dart';
import 'package:slide_notes/screens/home_screen.dart';
import 'package:slide_notes/screens/slide_notes_screen.dart';
import 'package:slide_notes/services/auth_sync_service.dart';
import 'package:slide_notes/services/cashfree_payment_service.dart';
import 'package:slide_notes/services/ota_update_service.dart';
import 'package:slide_notes/services/pro_access.dart';
import 'package:slide_notes/state/notes_store.dart';
import 'package:slide_notes/theme/app_theme.dart';
import 'package:slide_notes/widgets/skeleton_loaders.dart';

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

      expect(find.byKey(const Key('theme_toggle_btn')), findsNothing);
      expect(find.byKey(const Key('ota_header_btn')), findsNothing);

      await tester.tap(find.byKey(const Key('nav_stats_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('theme_toggle_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(store.isDarkMode, isFalse);

      // System back from Insights returns to Notes Home instead of exiting app
      await Navigator.of(tester.element(find.byType(HomeScreen))).maybePop();
      await tester.pumpAndSettle();
      expect(find.text('Collections'), findsOneWidget);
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
      expect(find.byKey(const Key('confirm_delete_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_delete_btn')));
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
      expect(find.text('Vault Unlocked • Your Eyes Only'), findsOneWidget);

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

    testWidgets('Reorder Mode dragging a sticky note reorders notes in the grid',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      // Enable Reorder Mode from the View dropdown before dragging
      await tester.tap(find.byKey(const Key('view_mode_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('view_mode_opt_reorder')));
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

      // Header stays clean; OTA check tile & green dot live inside Insights
      expect(find.byKey(const Key('ota_header_btn')), findsNothing);
      await tester.tap(find.byKey(const Key('nav_stats_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('ota_header_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ota_header_btn')), findsOneWidget);
      expect(find.byKey(const Key('ota_update_dot')), findsOneWidget);
      expect(find.text('Update Available · v1.2.0'), findsNothing);

      // Tap Insights OTA tile -> shows UpdateAvailable with LATEST & missed updates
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
        'Dropdown filters separate Points vs Checkbox and View dropdown enforces Pro on Horizontal/3-Col',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final backend = _FakeAuthSyncBackend(
        initialUser: const AuthUserProfile(
          uid: 'admin_1',
          email: ProAccess.adminEmail,
          displayName: 'Kumar Devanshu',
          username: 'devanshu',
          gender: 'Male',
          profession: 'Developer',
        ),
      );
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

      // Admin unlocks Listing, Horizontal, 3 Col, 1 Col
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
        'Google-only login launches Profile Onboarding, syncs cloud notes without Vault leaks, and unlocks Admin Pro',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final backend = _FakeAuthSyncBackend(
        googleEmail: ProAccess.adminEmail,
        googleDisplayName: 'Kumar Devanshu',
      );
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

      // Local Email/Password fields are removed — only Google Sign-In
      expect(find.byKey(const Key('login_email_field')), findsNothing);
      await tester.tap(find.byKey(const Key('login_google_btn')));
      await tester.pumpAndSettle();

      // Onboarding modal appears for incomplete profile
      expect(find.byKey(const Key('onboard_name_field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('onboard_username_field')),
        'devanshu3001',
      );
      await tester.tap(find.byKey(const Key('onboard_gender_Male')));
      await tester.tap(find.byKey(const Key('onboard_prof_Developer')));
      await tester.ensureVisible(find.byKey(const Key('onboard_save_btn')));
      await tester.tap(find.byKey(const Key('onboard_save_btn')));
      await tester.pumpAndSettle();

      expect(authSync.isSignedIn, isTrue);
      expect(authSync.user?.isProfileComplete, isTrue);
      expect(ProAccess.hasPro(authSync.user), isTrue);
      expect(
        store.publicNotes.any((n) => n.id == 'cloud_1'),
        isTrue,
      );
      expect(
        store.publicNotes.any((n) => n.id == 'cloud_vault_leak'),
        isFalse,
      );

      // Open account sheet & sign out cleanly
      await tester.tap(find.byKey(const Key('account_header_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account_signout_btn')));
      await tester.pumpAndSettle();
      expect(authSync.isSignedIn, isFalse);
      expect(find.byKey(const Key('login_google_btn')), findsOneWidget);
    });

    testWidgets(
        'Outer checkbox toggles directly, Vault PIN prompt works inside Note Editor, and IMP shade levels up on re-swipe',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();

      // 1. Toggle checkbox directly on Home card without opening sheet
      expect(find.byKey(const Key('card_check_seed_3_0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('card_check_seed_3_0')));
      await tester.pumpAndSettle();
      final todo = store.publicNotes.firstWhere((n) => n.id == 'seed_3');
      expect(todo.content, contains('[x] book stylist'));

      // 2. Open plain note -> tap Vault chip when Vault has no PIN -> setup PIN dialog pops cleanly
      await tester.tap(find.text('Thrift Store Fashion'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor_vault_chip')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_setup_dialog')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('vault_setup_pin_field')),
        '1234',
      );
      await tester.enterText(
        find.byKey(const Key('vault_setup_confirm_field')),
        '1234',
      );
      await tester.tap(find.byKey(const Key('vault_setup_submit_btn')));
      await tester.pumpAndSettle();
      expect(store.isVaultUnlocked, isTrue);
      await tester.tap(find.byKey(const Key('editor_save_btn')));
      await tester.pumpAndSettle();
      expect(store.vaultNotes.any((n) => n.title == 'Thrift Store Fashion'), isTrue);

      // 3. Re-swiping an already-IMP note levels up impLevel -> progressive green badge
      final impTarget = store.importantNotes.first;
      expect(find.byKey(Key('imp_level_badge_${impTarget.id}')), findsOneWidget);
      store.classifyNote(impTarget.id, NoteImportance.important);
      await tester.pumpAndSettle();
      final leveled = store.publicNotes.firstWhere((n) => n.id == impTarget.id);
      expect(leveled.impLevel, greaterThanOrEqualTo(2));
      expect(find.text('${leveled.effectiveImpLevel}×'), findsWidgets);
    });

    testWidgets(
        'Collections 1-tap delete works, 20 vector icons & 10 colors render, and Bunch Select + Analytics lock for non-admin vs unlock for Admin',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      expect(CollectionIcons.all.length, 20);
      expect(AppColors.lightPalettes.length, 10);
      expect(AppColors.darkPalettes.length, 10);

      // Smart resurface intervals check (1d / 3d / 7d)
      final lvl1 = store.importantNotes.first.copyWith(impLevel: 1);
      final lvl2 = lvl1.copyWith(impLevel: 2);
      final lvl3 = lvl1.copyWith(impLevel: 3);
      expect(NotesStore.resurfaceIntervalFor(lvl1), const Duration(days: 1));
      expect(NotesStore.resurfaceIntervalFor(lvl2), const Duration(days: 3));
      expect(NotesStore.resurfaceIntervalFor(lvl3), const Duration(days: 7));

      // Non-admin user sees Pro modal for Bunch Select & Analytics Heatmap
      final nonAdminBackend = _FakeAuthSyncBackend(
        initialUser: const AuthUserProfile(
          uid: 'user_2',
          email: 'regular@example.com',
          displayName: 'Regular User',
          username: 'reg',
          gender: 'Female',
          profession: 'Student',
        ),
      );
      final nonAdminAuth =
          AuthSyncService(store: store, backend: nonAdminBackend);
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
        nonAdminAuth.dispose();
        await nonAdminBackend.dispose();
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
            authSync: nonAdminAuth,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(Key('note_card_${store.publicNotes[0].id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_feature_dialog')), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      // Insights Analytics Heatmap is Pro-locked for non-admin
      await tester.tap(find.byKey(const Key('nav_stats_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analytics_streak_card')), findsOneWidget);
      expect(find.byKey(const Key('analytics_time_card')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('heatmap_pro_lock')));
      await tester.tap(find.byKey(const Key('heatmap_pro_lock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_feature_dialog')), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      // Switch signed-in user to Admin (kumardevanshu3001@gmail.com) -> unlocks Pro
      nonAdminBackend.emitUser(
        const AuthUserProfile(
          uid: 'admin_1',
          email: ProAccess.adminEmail,
          displayName: 'Kumar Devanshu',
          username: 'devanshu',
          gender: 'Male',
          profession: 'Developer',
        ),
      );
      await tester.pumpAndSettle();

      // Return to Notes Home -> Admin has an isolated workspace (no user_2 notes leaked) and can Bunch Select, Edit, & Delete
      expect(store.publicNotes, isEmpty);
      store.addNote(
        title: 'Admin Note 1',
        content: 'First admin note',
        collectionId: 'weekly_ideas',
        colorId: 'cloud',
      );
      store.addNote(
        title: 'Admin Note 2',
        content: 'Second admin note',
        collectionId: 'weekly_ideas',
        colorId: 'pink',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('nav_notes_btn')));
      await tester.pumpAndSettle();
      final n0 = store.publicNotes[0];
      final n1 = store.publicNotes[1];
      await tester.longPress(find.byKey(Key('note_card_${n0.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bunch_action_bar')), findsOneWidget);
      await tester.tap(find.byKey(Key('note_card_${n1.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bunch_edit_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bunch_status_important')));
      await tester.tap(find.byKey(const Key('bunch_apply_btn')));
      await tester.pumpAndSettle();
      expect(
        store.publicNotes.firstWhere((n) => n.id == n0.id).importance,
        NoteImportance.important,
      );

      // Admin opens Collections -> deletes Creative Reels via visible menu -> opens New Collection dialog with 20 icons & 10 colors
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('col_menu_creative_reels')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('col_delete_creative_reels')));
      await tester.pumpAndSettle();
      expect(
        store.collections.any((c) => c.id == 'creative_reels'),
        isFalse,
      );

      await tester.ensureVisible(find.byKey(const Key('new_collection_tile')));
      await tester.tap(find.byKey(const Key('new_collection_tile')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('col_icon_ic_bookmark')), findsOneWidget);
      expect(find.byKey(const Key('col_color_coral')), findsOneWidget);

      // Drain 2s debounced cloud sync timer from deleteCollection before teardown
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'SlideNotesScreen smart resurface queue levels up IMP shade from 1x to 2x on swipe right',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final col = store.addCollection(
        name: 'Smart Test',
        emoji: 'ic_bulb',
        colorId: 'mint',
      );
      final created = store.addNote(
        title: 'Due IMP Note',
        content: 'Re-review for level up',
        collectionId: col.id,
        colorId: 'butter',
        importance: NoteImportance.important,
      );
      store.updateNote(
        created.copyWith(
          impLevel: 1,
          swipedAt: DateTime.now().subtract(const Duration(days: 2)),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: SlideNotesScreen(
            store: store,
            initialCollectionId: col.id,
            initialScope: DeckScope.smartDueOnly,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(Key('imp_level_badge_${created.id}')), findsOneWidget);
      await tester.tap(find.byKey(const Key('slide_right_btn')));
      await tester.pumpAndSettle();

      final leveled = store.publicNotes.firstWhere((n) => n.id == created.id);
      expect(leveled.impLevel, 2);
    });

    testWidgets(
        'Logo branding renders in Home header and shimmer skeleton loaders render cleanly across view modes',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();

      await tester.pumpWidget(SlideNotesApp(store: store));
      await tester.pumpAndSettle();
      expect(find.byType(SlideNotesLogoMark), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: const AppStartupSkeletonScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('startup_skeleton_screen')), findsOneWidget);
      expect(find.byType(SlideNotesLogoMark), findsOneWidget);
      expect(find.byKey(const Key('notes_grid_skeleton')), findsOneWidget);

      for (final mode in NotesViewMode.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.light,
            home: Scaffold(
              body: NotesGridSkeleton(viewMode: mode),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const Key('notes_grid_skeleton')), findsOneWidget);
      }
    });

    testWidgets(
        'Pro Admin gets rainbow crown ring, Collection tombstone blocks cloud resurrection, Insights health renders, and Lock Screen checklist pins cleanly',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final backend = _FakeAuthSyncBackend(
        initialUser: const AuthUserProfile(
          uid: 'admin_1',
          email: ProAccess.adminEmail,
          displayName: 'Kumar Devanshu',
          username: 'devan',
          gender: 'Male',
          profession: 'Developer',
        ),
      );
      // Seed cloud copy of 'personal_life' so without tombstone sync would resurrect it!
      backend.remoteCollections = [
        NoteCollection(
          id: 'personal_life',
          name: 'Personal',
          emoji: 'ic_leaf',
          colorId: 'butter',
          createdAt: DateTime.now().subtract(const Duration(days: 2)),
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

      // 1. Admin Pro rainbow ring + King Crown badge visible in header
      expect(find.byKey(const Key('pro_rainbow_ring')), findsOneWidget);
      expect(find.byKey(const Key('pro_king_crown')), findsOneWidget);

      // 2. Delete 'personal_life' collection and run cloud sync -> must stay deleted!
      expect(store.collections.any((c) => c.id == 'personal_life'), isTrue);
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('col_menu_personal_life')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('col_delete_personal_life')));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(store.collections.any((c) => c.id == 'personal_life'), isFalse);
      expect(
        backend.remoteCollections.any((c) => c.id == 'personal_life'),
        isFalse,
      );

      // 3. Insights rich Note Habits & Completion card renders without overflow
      await tester.tap(find.byKey(const Key('nav_stats_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analytics_health_card')), findsOneWidget);
      expect(find.text('Inbox Triaged'), findsOneWidget);
      expect(find.text('Checklist Tasks Done'), findsOneWidget);

      // 4. Pro checklist lock-screen pin toggle inside NoteEditorSheet
      await tester.tap(find.byKey(const Key('nav_notes_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All Notes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('to do:'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const Key('editor_lockscreen_pin_tile')));
      await tester.tap(find.byKey(const Key('editor_lockscreen_pin_tile')));
      await tester.pumpAndSettle();
      final sw = tester.widget<Switch>(
        find.descendant(
          of: find.byKey(const Key('editor_lockscreen_pin_tile')),
          matching: find.byType(Switch),
        ),
      );
      expect(sw.value, isTrue);
      await tester.ensureVisible(find.byKey(const Key('editor_save_btn')));
      await tester.tap(find.byKey(const Key('editor_save_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor_save_btn')), findsNothing);
      expect(store.pinnedLockScreenNote?.title, 'to do:');

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Header logo morphs unpro->pro cleanly, Pro Plan screen & Admin subscribed card render for Free and Admin users',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final backend = _FakeAuthSyncBackend(
        googleEmail: ProAccess.adminEmail,
        googleDisplayName: 'Kumar Devanshu',
      );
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
          themeAnimationDuration: const Duration(milliseconds: 420),
          home: HomeScreen(
            store: store,
            otaController: otaController,
            authSync: authSync,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Starter state shows Free logo (isPro: false)
      final initialLogo = tester.widget<SlideNotesLogoMark>(
        find.byKey(const Key('header_logo_mark')),
      );
      expect(initialLogo.isPro, isFalse);

      // 2. Free user opens Go Unlimited screen & pricing modal
      await tester.tap(find.byKey(const Key('header_pro_plan_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_plan_sheet')), findsOneWidget);
      expect(find.text('Go Unlimited'), findsOneWidget);
      expect(find.byKey(const Key('pro_plan_upgrade_card')), findsOneWidget);

      await tester.ensureVisible(
          find.byKey(const Key('pro_plan_upgrade_card')));
      await tester.tap(find.byKey(const Key('pro_plan_upgrade_card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_pricing_modal')), findsOneWidget);
      expect(find.text('₹269'), findsOneWidget);
      expect(find.text('₹199'), findsOneWidget);
      expect(find.text('₹9'), findsOneWidget);

      await tester.tap(find.byKey(const Key('pricing_quarterly_card')));
      await tester.pumpAndSettle();
      expect(find.text('Continue (₹199 / quarter)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('pricing_monthly_card')));
      await tester.pumpAndSettle();
      expect(find.text('Continue (₹9 / 30 days)'), findsOneWidget);

      // Dismiss modal and Pro Plan sheet
      await tester.tapAt(const Offset(20, 40));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pro_plan_close_btn')));
      await tester.pumpAndSettle();

      // 3. Sign in as Admin -> header logo morphs from unpro to Pro!
      backend.emitUser(
        const AuthUserProfile(
          uid: 'admin_morph_1',
          email: ProAccess.adminEmail,
          displayName: 'Kumar Devanshu',
          username: 'kumardevanshu3001',
          gender: 'Male',
          profession: 'Developer',
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      // During first ~520ms it briefly starts unpro before converting smoothly
      expect(
        tester
            .widget<SlideNotesLogoMark>(find.byKey(const Key('header_logo_mark')))
            .isPro,
        isFalse,
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SlideNotesLogoMark>(find.byKey(const Key('header_logo_mark')))
            .isPro,
        isTrue,
      );

      // Pin checklist 'seed_3' to lock screen -> card shows icon-only lock badge (no text inside badge!)
      store.setPinnedToLockScreen('seed_3', true);
      await tester.pumpAndSettle();
      final lockBadge = find.byKey(const Key('lockscreen_pin_icon_seed_3'));
      expect(lockBadge, findsOneWidget);
      expect(
        find.descendant(of: lockBadge, matching: find.byType(Icon)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: lockBadge, matching: find.byType(Text)),
        findsNothing,
      );

      // 4. Admin opens Pro Plan screen -> sees Already Subscribed + Pro logo + Admin Pro/Unpro switch!
      await tester.tap(find.byKey(const Key('header_pro_plan_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('pro_plan_admin_subscribed_card')),
        findsOneWidget,
      );
      expect(find.text('ALREADY SUBSCRIBED'), findsOneWidget);
      expect(find.text('You are Developer Admin'), findsOneWidget);
      expect(
        tester
            .widget<SlideNotesLogoMark>(
              find.byKey(const Key('pro_plan_hero_logo')),
            )
            .isPro,
        isTrue,
      );

      // Admin toggles from Pro -> Unpro preview mode!
      await tester.ensureVisible(
          find.byKey(const Key('admin_pro_mode_switch')));
      await tester.tap(find.byKey(const Key('admin_pro_mode_switch')));
      await tester.pumpAndSettle();
      expect(store.adminForceFree, isTrue);
      expect(find.text('UNPRO PREVIEW MODE'), findsOneWidget);
      expect(find.byKey(const Key('pro_plan_upgrade_card')), findsOneWidget);

      await tester.tap(find.byKey(const Key('pro_plan_close_btn')));
      await tester.pumpAndSettle();
      // Header logo & lock-screen badge reflect Unpro mode immediately!
      expect(
        tester
            .widget<SlideNotesLogoMark>(find.byKey(const Key('header_logo_mark')))
            .isPro,
        isFalse,
      );
      expect(find.byKey(const Key('lockscreen_pin_icon_seed_3')), findsNothing);

      // Admin toggles back from Unpro -> Pro!
      await tester.tap(find.byKey(const Key('header_pro_plan_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const Key('admin_pro_mode_switch')));
      await tester.tap(find.byKey(const Key('admin_pro_mode_switch')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(store.adminForceFree, isFalse);
      expect(find.text('ALREADY SUBSCRIBED'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pro_plan_close_btn')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SlideNotesLogoMark>(find.byKey(const Key('header_logo_mark')))
            .isPro,
        isTrue,
      );
      expect(
        find.byKey(const Key('lockscreen_pin_icon_seed_3')),
        findsOneWidget,
      );

      // Admin opens Account -> sees Admin Console (Users & Payments)
      await tester.tap(find.byKey(const Key('account_header_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const Key('admin_console_entry_card')));
      await tester.tap(find.byKey(const Key('admin_console_entry_card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin_console_sheet')), findsOneWidget);
      expect(find.text('Payments (1)'), findsOneWidget);
      expect(find.text('Users (1)'), findsOneWidget);
      expect(find.text('buyer@gmail.com'), findsOneWidget);
      await tester.tap(find.byKey(const Key('admin_tab_users')));
      await tester.pumpAndSettle();
      expect(find.text('Paid Buyer (@paidbuyer)'), findsOneWidget);
    });

    testWidgets(
        'Non-admin Google buyer pays ₹9 via Cashfree in-app UPI checkout and unlocks Pro via entitlement verification',
        (WidgetTester tester) async {
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final backend = _FakeAuthSyncBackend(
        initialUser: const AuthUserProfile(
          uid: 'buyer_uid_1',
          email: 'buyer@gmail.com',
          displayName: 'Paid Buyer',
          username: 'paidbuyer',
          gender: 'Male',
          profession: 'Student',
        ),
      );
      final cfBackend = _FakeCashfreeBackend();
      CashfreePaymentService.backend = cfBackend;
      CashfreePaymentService.setPendingOrder(null);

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
        CashfreePaymentService.backend = const VercelCashfreeBackend();
        CashfreePaymentService.setPendingOrder(null);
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

      // Initially regular user has no Pro
      expect(
        tester
            .widget<SlideNotesLogoMark>(find.byKey(const Key('header_logo_mark')))
            .isPro,
        isFalse,
      );

      // Open Go Unlimited -> Pricing Modal -> ₹9 Cashfree in-app UPI checkout
      await tester.tap(find.byKey(const Key('header_pro_plan_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const Key('pro_plan_upgrade_card')));
      await tester.tap(find.byKey(const Key('pro_plan_upgrade_card')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('pricing_monthly_card')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pro_checkout_continue_btn')));
      await tester.pumpAndSettle();

      // In-app Cashfree UPI options render without opening any browser website
      expect(find.byKey(const Key('pro_awaiting_payment_card')), findsOneWidget);
      expect(find.byKey(const Key('cf_upi_gpay_btn')), findsOneWidget);
      expect(find.byKey(const Key('cf_upi_phonepe_btn')), findsOneWidget);
      expect(find.byKey(const Key('cf_upi_paytm_btn')), findsOneWidget);
      expect(find.byKey(const Key('cf_upi_any_btn')), findsOneWidget);

      // Simulate Cashfree payment success crediting Firestore pro_entitlements
      cfBackend.paid = true;
      backend.remoteEntitlement = ProEntitlement(
        email: 'buyer@gmail.com',
        plan: 'monthly_30d',
        status: 'active',
        amountInr: 9,
        lastOrderId: 'sn_test_buyer_9',
        grantedAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      await tester.tap(find.byKey(const Key('pro_refresh_status_btn')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('pro_plan_paid_subscribed_card')),
        findsOneWidget,
      );
      expect(find.text('30-Day Pro Pass'), findsOneWidget);

      // Verify View Invoice button, official receipt & 7-day Refund Request flow
      await tester.tap(find.byKey(const Key('pro_view_invoice_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_invoice_sheet')), findsOneWidget);
      expect(find.text('₹9'), findsOneWidget);
      expect(find.text('PAID • ACTIVE'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('request_refund_btn')));
      await tester.tap(find.byKey(const Key('request_refund_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_refund_request_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('invoice_refund_log_card')), findsOneWidget);
      expect(find.text('REFUND REQUESTED'), findsOneWidget);
      await tester.ensureVisible(find.text('Close'));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('pro_plan_close_btn')));
      await tester.pumpAndSettle();

      // Home header now shows Pro Crowned logo & Rainbow Crown badge!
      expect(
        tester
            .widget<SlideNotesLogoMark>(find.byKey(const Key('header_logo_mark')))
            .isPro,
        isTrue,
      );
      expect(find.byKey(const Key('pro_rainbow_ring')), findsOneWidget);
    });

    testWidgets(
        'Pinning limits (Free 2 Home / Pro 5 Home + 5/Col), All Invoice Logs, Icon Sign Out, Direct Drag Reorder, Delete Confirm & Vault Sync Fix',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final col1 = store.collections.first.id;
      final col2 = store.addCollection(name: 'Study', emoji: '📚', colorId: 'mint').id;
      for (var i = 0; i < 6; i++) {
        store.addNote(
          title: 'Extra Note $i',
          content: 'Body $i',
          collectionId: i < 4 ? col1 : col2,
          colorId: 'butter',
        );
      }

      // 1. Free user: up to 2 Home pins; 3rd requires Pro; Collection pin requires Pro
      final pub = store.publicNotes;
      expect(store.toggleHomePin(pub[0].id, hasPro: false), PinToggleStatus.pinned);
      expect(store.toggleHomePin(pub[1].id, hasPro: false), PinToggleStatus.pinned);
      expect(store.toggleHomePin(pub[2].id, hasPro: false), PinToggleStatus.proRequired);
      expect(
        store.toggleCollectionPin(pub[3].id, hasPro: false),
        PinToggleStatus.proRequired,
      );

      // 2. Pro user: up to 5 Home pins & independent 5 Collection pins per folder
      expect(store.toggleHomePin(pub[2].id, hasPro: true), PinToggleStatus.pinned);
      expect(store.toggleHomePin(pub[3].id, hasPro: true), PinToggleStatus.pinned);
      expect(store.toggleHomePin(pub[4].id, hasPro: true), PinToggleStatus.pinned);
      expect(store.toggleHomePin(pub[5].id, hasPro: true), PinToggleStatus.limitReached);
      expect(
        store.toggleCollectionPin(pub[2].id, hasPro: true),
        PinToggleStatus.pinned,
      );
      expect(store.notesForCollection(col1).first.pinnedInCollection, isTrue);
      final col2Notes = store.notesForCollection(col2);
      expect(
        store.toggleCollectionPin(col2Notes.first.id, hasPro: true),
        PinToggleStatus.pinned,
      );
      expect(store.notesForCollection(col2).first.pinnedInCollection, isTrue);

      // 3. Moving note to Vault adds ID to deletedNoteIds so cloud sync prunes stale public doc
      await tester.runAsync(() async {
        await store.setVaultPin('1234');
        await store.toggleVault(pub[6].id, true);
      });
      expect(store.deletedNoteIds.contains(pub[6].id), isTrue);
      expect(store.publicNotes.any((n) => n.id == pub[6].id), isFalse);

      // 4. All Invoice Logs + Icon-only Sign Out + Direct Drag Reorder + Delete Confirm Dialog
      final backend = _FakeAuthSyncBackend(
        initialUser: const AuthUserProfile(
          uid: 'u_multi_inv',
          email: 'buyer@example.com',
          displayName: 'Multi Buyer',
          username: 'multibuyer',
          gender: 'Male',
          profession: 'Student',
        ),
      );
      backend.remoteEntitlement = ProEntitlement(
        email: 'buyer@example.com',
        plan: 'annual',
        status: 'active',
        amountInr: 269,
        lastOrderId: 'sn_ord_new',
        grantedAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 365)),
      );
      backend.remoteInvoices = [
        backend.remoteEntitlement!,
        ProEntitlement(
          email: 'buyer@example.com',
          plan: 'monthly_30d',
          status: 'refunded',
          amountInr: 9,
          lastOrderId: 'sn_ord_old_ref',
          grantedAt: DateTime.now().subtract(const Duration(days: 10)),
          expiresAt: DateTime.now().subtract(const Duration(days: 9)),
        ),
      ];
      final authSync = AuthSyncService(store: store, backend: backend);
      await tester.runAsync(() => authSync.initializeInBackground());
      final otaBridge = _FakeOtaPlatformBridge()
        ..nextCheckResult = OtaVersionInfo.fromManifestJson(
          '{"versionCode":1,"versionName":"1.0.0","apkUrl":"https://example.com/a.apk","releases":[]}',
          currentVersionCode: 1,
          currentVersionName: '1.0.0',
        );
      final otaController = OtaUpdateController(bridge: otaBridge);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: HomeScreen(
            store: store,
            authSync: authSync,
            otaController: otaController,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Direct Hold-to-Drag reorders without opening View -> Reorder!
      final firstId = store.publicNotes[0].id;
      final secondId = store.publicNotes[1].id;
      final start = tester.getCenter(find.byKey(Key('draggable_$firstId')));
      final end = tester.getCenter(find.byKey(Key('drag_target_$secondId')));
      final g = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 260));
      await g.moveTo(Offset.lerp(start, end, 0.5)!);
      await tester.pump();
      await g.moveTo(end);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(store.publicNotes[0].id, secondId);

      // Account sheet: Sign Out is icon-only, All Logs shows 2 invoices (Active + Refunded)
      await tester.tap(find.byKey(const Key('account_header_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account_signout_btn')), findsOneWidget);
      expect(find.text('Sign Out'), findsNothing);
      await tester.tap(find.byKey(const Key('account_view_invoice_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('all_invoice_logs_card')), findsOneWidget);
      expect(find.text('All Invoice Logs (2)'), findsOneWidget);
      expect(find.text('REFUNDED'), findsOneWidget);
      expect(find.text('ACTIVE'), findsOneWidget);
      await tester.ensureVisible(find.text('Close'));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Dismiss Account sheet -> open Bunch Select -> Delete shows confirm popup!
      Navigator.of(tester.element(find.byKey(const Key('account_signout_btn'))))
          .pop();
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(Key('note_card_$firstId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bunch_delete_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirm_delete_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cancel_delete_btn')));
      await tester.pumpAndSettle();
      expect(store.publicNotes.any((n) => n.id == firstId), isTrue);

      otaController.dispose();
      await otaBridge.dispose();
      await backend.dispose();
    });

    testWidgets(
        'Switching Google accounts strictly isolates notes, collections, Vault PIN, and cloud sync per UID',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();

      // Simulate real Firestore per-UID subcollections: users/{uid}/notes & /collections
      final remoteNotesByUid = <String, List<StickyNote>>{
        'uid_a': [],
        'uid_b': [
          StickyNote(
            id: 'b_cloud_1',
            title: 'User B Cloud Note',
            content: 'Only belongs to User B',
            collectionId: 'weekly_ideas',
            colorId: 'mint',
            importance: NoteImportance.important,
            createdAt: DateTime(2026, 12, 1),
            updatedAt: DateTime(2026, 12, 1),
          ),
        ],
      };
      final remoteColsByUid = <String, List<NoteCollection>>{
        'uid_a': [],
        'uid_b': [],
      };

      final backend = _PerUidSyncBackend(
        remoteNotesByUid: remoteNotesByUid,
        remoteCollectionsByUid: remoteColsByUid,
      );
      final authSync = AuthSyncService(store: store, backend: backend);
      await tester.runAsync(() => authSync.initializeInBackground());
      addTearDown(() async {
        authSync.dispose();
        await backend.dispose();
      });

      const userA = AuthUserProfile(
        uid: 'uid_a',
        email: 'usera@example.com',
        displayName: 'User A',
        username: 'usera',
        gender: 'Male',
        profession: 'Creator',
      );
      const userB = AuthUserProfile(
        uid: 'uid_b',
        email: 'userb@example.com',
        displayName: 'User B',
        username: 'userb',
        gender: 'Female',
        profession: 'Designer',
      );

      // 1. User A signs in, adds a private note, custom collection, and Vault PIN
      await tester.runAsync(() async {
        backend.emitUser(userA);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await authSync.syncNow(silent: true);
      });
      final colA = store.addCollection(
        name: 'User A Folder',
        emoji: 'ic_star',
        colorId: 'pink',
      );
      final noteA = store.addNote(
        title: 'Secret Note from A',
        content: 'Do not leak to User B',
        collectionId: colA.id,
        colorId: 'butter',
      );
      await tester.runAsync(() async {
        await store.setVaultPin('2468');
        await store.flushPersist();
        await authSync.syncNow(silent: true);
      });
      expect(
        remoteNotesByUid['uid_a']!.any((n) => n.id == noteA.id),
        isTrue,
      );

      // 2. User A signs out -> signed-out store hides User A's notes & Vault PIN
      await tester.runAsync(() => authSync.signOut());
      expect(store.publicNotes, isEmpty);
      expect(store.hasVaultPin, isFalse);
      expect(store.collections.any((c) => c.id == colA.id), isFalse);

      // 3. User B signs in -> sees ONLY User B's cloud note, NEVER User A's notes/collections/PIN
      await tester.runAsync(() async {
        backend.emitUser(userB);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await authSync.syncNow(silent: true);
      });
      expect(store.publicNotes.map((n) => n.id), ['b_cloud_1']);
      expect(store.publicNotes.any((n) => n.id == noteA.id), isFalse);
      expect(store.collections.any((c) => c.id == colA.id), isFalse);
      expect(store.hasVaultPin, isFalse);
      expect(
        remoteNotesByUid['uid_b']!.any((n) => n.id == noteA.id),
        isFalse,
      );
      expect(
        remoteColsByUid['uid_b']!.any((c) => c.id == colA.id),
        isFalse,
      );

      // 4. User A signs back in -> User A's notes, collection, & Vault PIN are restored intact
      await tester.runAsync(() async {
        await authSync.signOut();
        backend.emitUser(userA);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      expect(store.publicNotes.any((n) => n.id == noteA.id), isTrue);
      expect(store.publicNotes.any((n) => n.id == 'b_cloud_1'), isFalse);
      expect(store.collections.any((c) => c.id == colA.id), isTrue);
      expect(store.hasVaultPin, isTrue);
    });

    testWidgets(
        'Cold launch hydrates cached Pro status on Frame 1 before Firebase initialization finishes',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      _usePhoneViewport(tester);
      final store = await _createInMemoryStore();
      final initGate = Completer<bool>();
      const proUser = AuthUserProfile(
        uid: 'uid_cached_pro',
        email: 'pro@example.com',
        displayName: 'Pro Member',
        username: 'promember',
        gender: 'Male',
        profession: 'Creator',
      );
      final proEnt = ProEntitlement(
        email: 'pro@example.com',
        plan: 'monthly_30d',
        status: 'active',
        amountInr: 9,
        lastOrderId: 'sn_cached_1',
        grantedAt: DateTime.now().subtract(const Duration(days: 1)),
        expiresAt: DateTime.now().add(const Duration(days: 29)),
      );

      final backend = _FakeAuthSyncBackend(initialUser: proUser)
        ..initGate = initGate
        ..remoteEntitlement = proEnt
        ..cachedSessionOverride = CachedAuthSession(
          user: proUser,
          proEntitlement: proEnt,
          latestEntitlement: proEnt,
          invoiceHistory: [proEnt],
        );

      final authSync = AuthSyncService(store: store, backend: backend);
      await tester.runAsync(() => authSync.hydrateCachedSession());

      final otaBridge = _FakeOtaPlatformBridge()
        ..nextCheckResult = OtaVersionInfo.fromManifestJson(
          '{"versionCode":1,"versionName":"1.0.0","apkUrl":"https://example.com/a.apk","releases":[]}',
          currentVersionCode: 1,
          currentVersionName: '1.0.0',
        );
      final otaController = OtaUpdateController(bridge: otaBridge);
      addTearDown(() async {
        if (!initGate.isCompleted) initGate.complete(true);
        authSync.dispose();
        otaController.dispose();
        await otaBridge.dispose();
        await backend.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: HomeScreen(
            store: store,
            authSync: authSync,
            otaController: otaController,
          ),
        ),
      );
      // Very first frame — Firebase initGate has NOT completed yet!
      await tester.pump();
      expect(authSync.hasPaidPlan, isTrue);
      expect(
        tester
            .widget<SlideNotesLogoMark>(
              find.byKey(const Key('header_logo_mark')),
            )
            .isPro,
        isTrue,
      );
      expect(find.byKey(const Key('pro_rainbow_ring')), findsOneWidget);

      initGate.complete(true);
      await tester.pumpAndSettle();
      expect(authSync.hasPaidPlan, isTrue);
    });
  });
}

class _PerUidSyncBackend extends _FakeAuthSyncBackend {
  final Map<String, List<StickyNote>> remoteNotesByUid;
  final Map<String, List<NoteCollection>> remoteCollectionsByUid;

  _PerUidSyncBackend({
    required this.remoteNotesByUid,
    required this.remoteCollectionsByUid,
  });

  @override
  Future<int> syncNotesAndCollections({
    required AuthUserProfile user,
    required NotesStore store,
  }) async {
    final notesBucket = remoteNotesByUid.putIfAbsent(user.uid, () => []);
    final colsBucket = remoteCollectionsByUid.putIfAbsent(user.uid, () => []);
    final delCols = store.deletedCollectionIds.toList();
    final delNotes = store.deletedNoteIds.toList();
    colsBucket.removeWhere((c) => delCols.contains(c.id));
    notesBucket.removeWhere((n) => delNotes.contains(n.id));
    await store.mergeFromCloud(
      remoteCollections: List<NoteCollection>.from(colsBucket),
      remoteNotes: List<StickyNote>.from(notesBucket),
      expectedAccountUid: user.uid,
    );
    for (final c in store.collections) {
      final idx = colsBucket.indexWhere((x) => x.id == c.id);
      if (idx == -1) {
        colsBucket.add(c);
      } else {
        colsBucket[idx] = c;
      }
    }
    for (final n in store.allPublicNotesIncludingDeleted) {
      if (n.inVault || delNotes.contains(n.id)) continue;
      final idx = notesBucket.indexWhere((x) => x.id == n.id);
      if (idx == -1) {
        notesBucket.add(n);
      } else if (!notesBucket[idx].updatedAt.isAfter(n.updatedAt)) {
        notesBucket[idx] = n;
      }
    }
    store.clearSyncedDeletionTombstones(collections: delCols, notes: delNotes);
    return store.publicNotes.length;
  }
}

class _FakeCashfreeBackend implements CashfreePaymentBackend {
  bool paid = false;

  @override
  Future<CashfreeOrderSession> createOrder({
    required String email,
    required String name,
    required String uid,
    required String tierId,
  }) async {
    return CashfreeOrderSession(
      orderId: 'sn_test_order_1',
      amountInr: tierId == 'annual'
          ? 269
          : tierId == 'quarterly'
              ? 199
              : 9,
      plan: tierId,
      gpayUrl: 'tez://upi/pay?pa=merchant@cashfree&am=9',
      phonepeUrl: 'phonepe://pay?pa=merchant@cashfree&am=9',
      paytmUrl: 'paytmmp://pay?pa=merchant@cashfree&am=9',
      bhimUrl: 'upi://pay?pa=merchant@cashfree&am=9',
      defaultUpiUrl: 'upi://pay?pa=merchant@cashfree&am=9',
      webUrl: 'https://payments.cashfree.com/order/test',
    );
  }

  @override
  Future<CashfreeVerifyResult> verifyOrder({required String orderId}) async {
    return CashfreeVerifyResult(
      paid: paid,
      status: paid ? 'PAID' : 'ACTIVE',
    );
  }
}

class _FakeAuthSyncBackend implements AuthSyncBackend {
  final StreamController<AuthUserProfile?> _authCtrl =
      StreamController<AuthUserProfile?>.broadcast();
  AuthUserProfile? _current;
  final String googleEmail;
  final String googleDisplayName;
  final Map<String, AuthUserProfile> _savedProfiles = {};
  List<StickyNote> remoteNotes = [];
  List<NoteCollection> remoteCollections = [];
  ProEntitlement? remoteEntitlement;
  List<ProEntitlement> remoteInvoices = [];
  CachedAuthSession? cachedSessionOverride;
  Completer<bool>? initGate;

  _FakeAuthSyncBackend({
    AuthUserProfile? initialUser,
    this.googleEmail = 'google@example.com',
    this.googleDisplayName = 'Google User',
  }) : _current = initialUser;

  void emitUser(AuthUserProfile? user) {
    _current = user;
    _authCtrl.add(user);
  }

  Future<void> dispose() => _authCtrl.close();

  @override
  Future<bool> initialize() =>
      initGate != null ? initGate!.future : Future<bool>.value(true);

  @override
  Future<CachedAuthSession?> loadCachedSession() async => cachedSessionOverride;

  @override
  Stream<AuthUserProfile?> get authStateChanges => _authCtrl.stream;

  @override
  AuthUserProfile? get currentUser => _current;

  @override
  Future<AuthUserProfile> signInWithGoogle() async {
    final existing = _savedProfiles['uid_google_1'];
    _current = existing ??
        AuthUserProfile(
          uid: 'uid_google_1',
          email: googleEmail,
          displayName: googleDisplayName,
          provider: 'google',
        );
    _authCtrl.add(_current);
    return _current!;
  }

  @override
  Future<AuthUserProfile> saveProfileDetails(AuthUserProfile profile) async {
    _savedProfiles[profile.uid] = profile;
    _current = profile;
    _authCtrl.add(_current);
    return profile;
  }

  @override
  Future<AuthUserProfile?> fetchProfileDetails(AuthUserProfile baseUser) async {
    return _savedProfiles[baseUser.uid] ?? baseUser;
  }

  @override
  Future<ProEntitlement?> fetchProEntitlement(AuthUserProfile user) async {
    return remoteEntitlement;
  }

  @override
  Future<void> clearCachedPro(AuthUserProfile user) async {
    remoteEntitlement = null;
  }

  @override
  Future<List<ProEntitlement>> fetchInvoiceHistory(AuthUserProfile user) async {
    if (remoteInvoices.isNotEmpty) return remoteInvoices;
    return remoteEntitlement != null ? [remoteEntitlement!] : const [];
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
    final delCols = store.deletedCollectionIds.toList();
    final delNotes = store.deletedNoteIds.toList();
    remoteCollections.removeWhere((c) => delCols.contains(c.id));
    remoteNotes.removeWhere((n) => delNotes.contains(n.id));
    await store.mergeFromCloud(
      remoteCollections: remoteCollections,
      remoteNotes: remoteNotes,
    );
    store.clearSyncedDeletionTombstones(
      collections: delCols,
      notes: delNotes,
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

  final Map<String, RefundRequestRecord> _refundRequests = {};

  @override
  Future<ProEntitlement?> fetchLatestEntitlement(AuthUserProfile user) async {
    return remoteEntitlement;
  }

  @override
  Future<RefundRequestRecord?> fetchMyRefundRequest(String orderId) async {
    return _refundRequests[orderId];
  }

  @override
  Future<RefundRequestRecord> submitRefundRequest({
    required AuthUserProfile user,
    required ProEntitlement entitlement,
    required String reason,
  }) async {
    final oid = (entitlement.lastOrderId?.isNotEmpty ?? false)
        ? entitlement.lastOrderId!
        : 'SN-PRO-${entitlement.email.hashCode.abs()}';
    final rec = RefundRequestRecord(
      orderId: oid,
      email: user.email.toLowerCase(),
      plan: entitlement.plan,
      productTitle: entitlement.planTitle,
      amountInr: entitlement.resolvedAmountInr,
      reason: reason,
      status: 'requested',
      requestedAt: DateTime.now(),
    );
    _refundRequests[oid] = rec;
    return rec;
  }

  @override
  Future<void> adminAcceptRefundRequest({
    required String orderId,
    required String adminMessage,
  }) async {
    final old = _refundRequests[orderId];
    if (old != null) {
      _refundRequests[orderId] = RefundRequestRecord(
        orderId: old.orderId,
        email: old.email,
        plan: old.plan,
        productTitle: old.productTitle,
        amountInr: old.amountInr,
        reason: old.reason,
        status: 'accepted',
        adminMessage: adminMessage,
        requestedAt: old.requestedAt,
        acceptedAt: DateTime.now(),
      );
    }
  }

  @override
  Future<void> adminCompleteRefundRequest({
    required RefundRequestRecord req,
    required String adminMessage,
  }) async {
    _refundRequests[req.orderId] = RefundRequestRecord(
      orderId: req.orderId,
      email: req.email,
      plan: req.plan,
      productTitle: req.productTitle,
      amountInr: req.amountInr,
      reason: req.reason,
      status: 'refunded',
      adminMessage: adminMessage,
      requestedAt: req.requestedAt,
      acceptedAt: req.acceptedAt,
      refundedAt: DateTime.now(),
    );
  }

  @override
  Future<AdminDashboardSnapshot> fetchAdminDashboard() async {
    return AdminDashboardSnapshot(
      users: [
        AdminUserRecord(
          uid: 'u1',
          email: 'buyer@gmail.com',
          displayName: 'Paid Buyer',
          username: 'paidbuyer',
          profession: 'Student',
          updatedAt: DateTime.now(),
        ),
      ],
      payments: [
        AdminPaymentRecord(
          orderId: 'sn_test_order_1',
          email: 'buyer@gmail.com',
          plan: 'monthly_30d',
          productTitle: '30-Day Pro Pass',
          amountInr: 9,
          source: 'cashfree',
          status: 'PAID',
          paidAt: DateTime.now(),
          expiresAt: DateTime.now().add(const Duration(days: 30)),
        ),
      ],
    );
  }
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
