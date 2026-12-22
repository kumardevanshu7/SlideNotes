import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slide_notes/models/note_models.dart';
import 'package:slide_notes/screens/full_page_note_screen.dart';
import 'package:slide_notes/screens/home_screen.dart';
import 'package:slide_notes/screens/slide_notes_screen.dart';
import 'package:slide_notes/services/auth_sync_service.dart';
import 'package:slide_notes/services/cashfree_payment_service.dart';
import 'package:slide_notes/services/clipboard_guard.dart';
import 'package:slide_notes/services/ota_update_service.dart';
import 'package:slide_notes/services/pro_access.dart';
import 'package:slide_notes/services/pro_gift_service.dart';
import 'package:slide_notes/services/security_bridge.dart';
import 'package:slide_notes/state/notes_store.dart';
import 'package:slide_notes/widgets/checklist_items_editor.dart';
import 'package:slide_notes/widgets/delete_confirm_dialog.dart';
import 'package:slide_notes/widgets/draggable_notes_grid.dart';
import 'package:slide_notes/widgets/login_account_sheet.dart';
import 'package:slide_notes/widgets/note_editor_sheet.dart';
import 'package:slide_notes/widgets/pro_invoice_sheet.dart';
import 'package:slide_notes/widgets/pro_plan_sheet.dart';
import 'package:slide_notes/widgets/pro_unlock_overlay.dart';
import 'package:slide_notes/widgets/sticky_note_card.dart';

class _TestInvoiceBackend implements AuthSyncBackend {
  final RefundRequestRecord? recordToReturn;
  final StreamController<AuthUserProfile?> _authCtrl =
      StreamController<AuthUserProfile?>.broadcast();
  AuthUserProfile? _current;

  _TestInvoiceBackend({this.recordToReturn, AuthUserProfile? initialUser})
      : _current = initialUser;

  @override
  Stream<AuthUserProfile?> get authStateChanges => _authCtrl.stream;

  @override
  AuthUserProfile? get currentUser => _current;

  @override
  Future<bool> initialize() async => true;

  @override
  Future<AuthUserProfile?> fetchProfileDetails(AuthUserProfile baseUser) async =>
      baseUser;

  @override
  Future<ProEntitlement?> fetchProEntitlement(AuthUserProfile user) async => null;

  @override
  Future<ProEntitlement?> fetchLatestEntitlement(AuthUserProfile user) async =>
      null;

  @override
  Future<List<ProEntitlement>> fetchInvoiceHistory(AuthUserProfile user) async =>
      const [];

  @override
  Future<int> syncNotesAndCollections({
    required AuthUserProfile user,
    required NotesStore store,
  }) async =>
      0;

  @override
  Future<void> clearCachedPro(AuthUserProfile user) async {}

  @override
  Future<CachedAuthSession?> loadCachedSession() async => null;

  @override
  Future<void> signOut() async {
    _current = null;
    _authCtrl.add(null);
  }

  @override
  Future<RefundRequestRecord?> fetchMyRefundRequest(String orderId) async =>
      recordToReturn;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TestOtaBridge implements OtaPlatformBridge {
  final StreamController<Map<dynamic, dynamic>> _controller =
      StreamController<Map<dynamic, dynamic>>.broadcast();
  OtaVersionInfo? nextCheckResult;

  Future<void> dispose() => _controller.close();

  @override
  Stream<Map<dynamic, dynamic>> get events => _controller.stream;

  @override
  Future<Map<String, dynamic>?> consumeJustUpdated() async => null;

  @override
  Future<OtaVersionInfo> checkForUpdate({
    String? githubRepo,
    String? liveSiteBaseUrl,
  }) async =>
      nextCheckResult!;

  @override
  Future<void> downloadAndInstall(
    OtaVersionInfo info, {
    String? githubRepo,
    String? liveSiteBaseUrl,
  }) async {}

  @override
  Future<void> openInstallPermissionSettings() async {}

  @override
  Future<bool> retryInstallPending() async => true;
}

void main() {
  group('Audit regression tests', () {
    test('C-05: NoteCollection tracks updatedAt and merges newer remote edits only', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();

      final col = store.addCollection(
        name: 'Local Name',
        emoji: 'ic_star',
        colorId: 'mint',
      );
      final staleRemote = col.copyWith(
        name: 'Stale Remote',
        updatedAt: col.updatedAt.subtract(const Duration(minutes: 5)),
      );
      await store.mergeFromCloud(
        remoteCollections: [staleRemote],
        remoteNotes: const [],
      );
      expect(store.collectionById(col.id)?.name, 'Local Name');

      final newerRemote = col.copyWith(
        name: 'Updated From Cloud',
        updatedAt: col.updatedAt.add(const Duration(minutes: 5)),
      );
      await store.mergeFromCloud(
        remoteCollections: [newerRemote],
        remoteNotes: const [],
      );
      expect(store.collectionById(col.id)?.name, 'Updated From Cloud');
      store.dispose();
    });

    test('C-06 & C-07: Backup import clears tombstones and reports locked Vault skip', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final src = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await src.load();
      await src.setVaultPin('1234');
      src.addNote(
        title: 'Secret Vault Note',
        content: 'Top secret',
        collectionId: src.defaultCollectionId,
        colorId: 'violet',
        inVault: true,
      );
      final pubNote = src.addNote(
        title: 'Public Idea',
        content: 'Keep this',
        collectionId: src.defaultCollectionId,
        colorId: 'butter',
      );
      final backupJson = await src.exportEncryptedBackup('StrongPass123!');
      src.dispose();

      // Target has PIN set & locked + deleted tombstone for pubNote.id
      SharedPreferences.setMockInitialValues({});
      final prefs2 = await SharedPreferences.getInstance();
      final dst = NotesStore(prefs: prefs2, useCryptoIsolate: false);
      await dst.load();
      await dst.setVaultPin('9999');
      dst.lockVault();
      dst.deleteNote(pubNote.id);
      final detail = await dst.importEncryptedBackupDetailed(
        backupJson,
        'StrongPass123!',
        replaceExisting: true,
      );
      expect(detail.importedCount, greaterThanOrEqualTo(1));
      expect(detail.vaultIncludedInBackup, isTrue);
      expect(detail.vaultSkippedLocked, isTrue);
      expect(dst.deletedNoteIds.contains(pubNote.id), isFalse);
      expect(dst.publicNotes.any((n) => n.title == 'Public Idea'), isTrue);
      dst.dispose();
    });

    test('M-02: Deleting clears pin flags and Trash restore respects pin caps', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();

      final pub = store.publicNotes;
      expect(store.toggleHomePin(pub[0].id, hasPro: false), PinToggleStatus.pinned);
      expect(store.toggleHomePin(pub[1].id, hasPro: false), PinToggleStatus.pinned);
      store.deleteNote(pub[0].id);
      expect(
        store.trashedNotes.firstWhere((n) => n.id == pub[0].id).pinnedHome,
        isFalse,
      );
      expect(store.toggleHomePin(pub[2].id, hasPro: false), PinToggleStatus.pinned);
      // Now 2 slots full (`pub[1]`, `pub[2]`). Restore pub[0]: stays unpinned, <= 2 pins.
      store.restoreFromTrash(pub[0].id);
      expect(store.pinnedHomeCount(), 2);
      store.dispose();
    });

    test('H-09: Bullet regex preserves leading minus numbers and distinguishes bullets', () {
      expect(NotePointParser.hasBulletOrNumberContent('-5 C temperature'), isFalse);
      expect(NotePointParser.hasBulletOrNumberContent('- Buy coffee'), isTrue);
      expect(
        ChecklistItemsEditor.normalizeAsChecklist('-5 C outside\n• milk\n* bread'),
        '[ ] -5 C outside\n[ ] milk\n[ ] bread',
      );
    });

    test('H-03: Fallback orderId normalization is deterministic and case-insensitive', () {
      final a = FirebaseAuthSyncBackend.deterministicFallbackOrderId(' Buyer@Gmail.COM ');
      final b = FirebaseAuthSyncBackend.deterministicFallbackOrderId('buyer@gmail.com');
      expect(a, equals(b));
      expect(a, startsWith('SN-PRO-'));
    });

    testWidgets('C-03 & SecurityBridge: ClipboardGuard and ref-counted secure screen clean up',
        (tester) async {
      await tester.runAsync(() async {
        await ClipboardGuard.copySensitive(
          'super-secret',
          ttl: const Duration(milliseconds: 20),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));

        final bridge = SecurityBridge();
        await bridge.pushSecureScreen();
        await bridge.popSecureScreen();
        await bridge.popSecureScreen();
      });
    });

    testWidgets('H-08: DraggableNotesGrid rejects cross-pin-boundary drops', (tester) async {
      final store = NotesStore(useCryptoIsolate: false);
      await store.load();
      final n1 = store.publicNotes[0];
      final n2 = store.publicNotes[1];
      store.toggleHomePin(n1.id, hasPro: false);
      final ordered = store.publicNotes;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DraggableNotesGrid(
              store: store,
              notes: ordered,
              onTapNote: (_) {},
              onMenuNote: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final targetUnpinned = tester.widget<DragTarget<String>>(
        find.byKey(Key('drag_target_${n2.id}')),
      );
      expect(targetUnpinned.onWillAccept?.call(n1.id), isFalse);
      store.dispose();
    });

    testWidgets('M-04: showProInvoiceSheet hides 7-day refund button without orderId/grantedAt',
        (tester) async {
      final store = NotesStore(useCryptoIsolate: false);
      await store.load();
      final authSync = AuthSyncService(
        store: store,
        backend: _TestInvoiceBackend(),
      );

      final incomplete = ProEntitlement(
        email: 'buyer@example.com',
        plan: 'monthly_30d',
        status: 'active',
        amountInr: 9,
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showProInvoiceSheet(
                  context: ctx,
                  entitlement: incomplete,
                  authSync: authSync,
                ),
                child: const Text('Open1'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open1'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_invoice_sheet')), findsOneWidget);
      expect(find.byKey(const Key('request_refund_btn')), findsNothing);
      await tester.ensureVisible(find.text('Close'));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      final complete = ProEntitlement(
        email: 'buyer@example.com',
        plan: 'monthly_30d',
        status: 'active',
        amountInr: 9,
        lastOrderId: 'sn_valid_order_1',
        grantedAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showProInvoiceSheet(
                  context: ctx,
                  entitlement: complete,
                  authSync: authSync,
                ),
                child: const Text('Open2'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open2'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_invoice_sheet')), findsOneWidget);
      expect(find.byKey(const Key('request_refund_btn')), findsOneWidget);
      authSync.dispose();
      store.dispose();
    });

    testWidgets('FullPageNoteScreen changes category and shows Last Edited timestamp',
        (tester) async {
      final store = NotesStore(useCryptoIsolate: false);
      await store.load();
      final note = store.publicNotes.first;
      final targetCol = store.collections.last;

      await tester.pumpWidget(
        MaterialApp(
          home: FullPageNoteScreen(
            store: store,
            existingNote: note,
            initialTitle: note.title,
            initialContent: note.content,
            initialColorId: note.colorId,
            initialCollectionId: note.collectionId,
            initialImportance: note.importance,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fullpage_last_edited_label')), findsOneWidget);

      await tester.tap(find.byKey(const Key('fullpage_collection_picker_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('fullpage_col_opt_${targetCol.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fullpage_save_btn')));
      await tester.pumpAndSettle();

      expect(
        store.publicNotes.firstWhere((n) => n.id == note.id).collectionId,
        targetCol.id,
      );
      store.dispose();
    });

    testWidgets('NoteEditorSheet shows edited timestamp and StarterTemplates load Anime/Routine/Loan',
        (tester) async {
      final store = NotesStore(useCryptoIsolate: false);
      await store.load();
      final note = store.publicNotes.first;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showNoteEditorSheet(
                  context: ctx,
                  store: store,
                  existingNote: note,
                ),
                child: const Text('OpenEditor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenEditor'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor_last_edited_label')), findsOneWidget);

      final added = store.addAllStarterTemplates();
      expect(added.length, 4);
      final anime = store.publicNotes.firstWhere((n) => n.title == 'Anime Watchlist');
      expect(anime.hasBullets, isTrue);
      expect(anime.content, contains('Attack on Titan (AoT)'));
      final routine =
          store.publicNotes.firstWhere((n) => n.title == 'Daily Routine Checklist');
      expect(routine.hasChecklist, isTrue);
      expect(routine.parsedPoints.length, 5);
      final loan = store.publicNotes.firstWhere((n) => n.title == 'Loan bhar doo');
      expect(loan.importance, NoteImportance.important);
      expect(loan.pinnedHome, isTrue);
      store.dispose();
    });

    testWidgets('ProInvoiceSheet shows Refund Successful confirmation card when refunded',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();
      final authSync = AuthSyncService(
        backend: _TestInvoiceBackend(
          recordToReturn: const RefundRequestRecord(
            orderId: 'sn_ref_done_1',
            email: 'buyer@example.com',
            plan: 'quarterly',
            productTitle: 'Quarterly Pro (3 Months)',
            amountInr: 199,
            reason: 'Wrong plan selected',
            status: 'refunded',
            adminMessage:
                'Hi Devanshu, your refund of ₹199 has been sent! Check your bank account and UPI app.',
          ),
        ),
        store: store,
      );
      final refunded = ProEntitlement(
        email: 'buyer@example.com',
        plan: 'quarterly',
        status: 'refunded',
        amountInr: 199,
        lastOrderId: 'sn_ref_done_1',
        grantedAt: DateTime.now().subtract(const Duration(days: 2)),
        expiresAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showProInvoiceSheet(
                  context: ctx,
                  entitlement: refunded,
                  authSync: authSync,
                ),
                child: const Text('OpenRefundInvoice'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenRefundInvoice'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('invoice_refund_success_card')), findsOneWidget);
      expect(find.text('Refund Successful! · ₹199'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('invoice_refund_success_card')),
          matching: find.text(
            'Hi Devanshu, your refund of ₹199 has been sent! Check your bank account and UPI app.',
          ),
        ),
        findsOneWidget,
      );
      authSync.dispose();
      store.dispose();
    });

    testWidgets('ProPlanSheet displays dynamic pricing, strikethrough MRP, and offer banner',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2280);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);

      CashfreePaymentService.pricingFetcherOverride = () async =>
          AppPricingConfig.fromMap({
            'offerBannerEnabled': true,
            'offerBannerText': 'Festive Flash Sale - 50% OFF',
            'highlightPlanId': 'quarterly',
            'plans': {
              'monthly_30d': {
                'amountInr': 19,
                'originalAmountInr': 39,
                'badgeText': '',
              },
              'quarterly': {
                'amountInr': 149,
                'originalAmountInr': 299,
                'badgeText': '',
              },
              'annual': {
                'amountInr': 249,
                'originalAmountInr': 499,
                'badgeText': 'Best Value',
              },
            },
          });
      addTearDown(() => CashfreePaymentService.pricingFetcherOverride = null);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showProPlanSheet(context: ctx),
                child: const Text('OpenPlans'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenPlans'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pro_plan_upgrade_card')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pro_offer_banner')), findsOneWidget);
      expect(find.text('Festive Flash Sale - 50% OFF'), findsOneWidget);
      expect(find.text('₹149'), findsOneWidget);
      expect(find.text('₹299'), findsOneWidget);
      expect(find.text('50% OFF'), findsOneWidget);
      expect(find.text('Continue (₹19 / 30 days)'), findsOneWidget);
    });

    testWidgets('HomeScreen OTA launch popup switches to Insights and highlights update tile',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2280);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();
      final bridge = _TestOtaBridge();
      bridge.nextCheckResult = OtaVersionInfo.fromManifestJson(
        jsonEncode({
          'versionCode': 19,
          'versionName': '1.3.6',
          'apkUrl': 'https://example.com/apk/SlideNotes.apk',
          'updatedAt': '2026-12-13T10:00:00Z',
          'releases': [
            {
              'versionCode': 19,
              'versionName': '1.3.6',
              'updatedAt': '2026-12-13T10:00:00Z',
              'points': ['Smooth auto update highlight'],
            },
          ],
        }),
        currentVersionCode: 18,
        currentVersionName: '1.3.5',
        mirrorSource: 'GitHub API',
      );
      final otaController = OtaUpdateController(bridge: bridge);
      addTearDown(() async {
        otaController.dispose();
        await bridge.dispose();
        store.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store, otaController: otaController),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ota_launch_popup_card')), findsOneWidget);
      expect(find.byKey(const Key('ota_go_to_update_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('ota_go_to_update_btn')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ota_launch_popup_card')), findsNothing);
      expect(find.byKey(const Key('ota_header_btn')), findsOneWidget);
    });

    testWidgets('Ball action illustrations render for delete, not-found search, slide done, and logout',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2280);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();
      addTearDown(store.dispose);

      // 1) Delete ball artwork inside confirm delete dialog
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDeleteNoteConfirmDialog(
                  context: ctx,
                  noteTitle: 'Temp Note',
                ),
                child: const Text('TriggerDelete'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('TriggerDelete'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('delete_ball_img')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cancel_delete_btn')));
      await tester.pumpAndSettle();

      // 2) Not-found ball artwork when searching yields 0 results
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'zzz_nonexistent_query_999',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('not_found_notes_ball_img')), findsOneWidget);
      expect(find.text('No matching notes'), findsOneWidget);

      // 3) Checklist done ball artwork after finishing slide triage deck
      final singleDeckStore = NotesStore(useCryptoIsolate: false);
      addTearDown(singleDeckStore.dispose);
      singleDeckStore.addNote(
        title: 'Finish Task',
        content: '[ ] Check item',
        collectionId: singleDeckStore.defaultCollectionId,
        colorId: 'mint',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SlideNotesScreen(store: singleDeckStore),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.check_rounded).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('checklist_done_ball_img')), findsOneWidget);
      expect(find.text('All caught up!'), findsOneWidget);

      // 4) Logout ball artwork inside LoginAccountSheet after tapping sign out
      final backend = _TestInvoiceBackend(
        initialUser: const AuthUserProfile(
          uid: 'u_test',
          email: 'dev@example.com',
          displayName: 'Devanshu',
          provider: 'google',
        ),
      );
      final authSync = AuthSyncService(backend: backend, store: store);
      addTearDown(authSync.dispose);
      await authSync.initializeInBackground();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showLoginAccountSheet(
                  context: ctx,
                  authSync: authSync,
                  store: store,
                ),
                child: const Text('OpenAccount'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenAccount'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account_signout_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('logout_ball_card')), findsOneWidget);
      expect(find.byKey(const Key('logout_ball_img')), findsOneWidget);
      expect(find.text('Signed Out Safely'), findsOneWidget);
      expect(find.byKey(const Key('login_google_btn')), findsOneWidget);
    });

    testWidgets('ProInvoiceSheet drag handle swipes down to dismiss and overrides stale accept message',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2280);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();
      addTearDown(store.dispose);

      final authSync = AuthSyncService(
        backend: _TestInvoiceBackend(
          recordToReturn: const RefundRequestRecord(
            orderId: 'sn_drag_ref_1',
            email: 'buyer@example.com',
            plan: 'monthly_30d',
            productTitle: '30-Day Pro Pass',
            amountInr: 9,
            reason: 'Not using Pro features',
            status: 'refunded',
            adminMessage:
                'Request accepted. Please wait 24 hours while we process your refund.',
          ),
        ),
        store: store,
      );
      addTearDown(authSync.dispose);

      final refunded = ProEntitlement(
        email: 'buyer@example.com',
        plan: 'monthly_30d',
        status: 'refunded',
        amountInr: 9,
        lastOrderId: 'sn_drag_ref_1',
        grantedAt: DateTime.now().subtract(const Duration(days: 1)),
        expiresAt: DateTime.now(),
      );
      final manyLogs = List.generate(
        6,
        (i) => ProEntitlement(
          email: 'buyer@example.com',
          plan: 'monthly_30d',
          status: i == 0 ? 'refunded' : 'expired',
          amountInr: 9,
          lastOrderId: i == 0 ? 'sn_drag_ref_1' : 'sn_old_$i',
          grantedAt: DateTime.now().subtract(Duration(days: (i + 1) * 30)),
          expiresAt: DateTime.now().subtract(Duration(days: i * 30)),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showProInvoiceSheet(
                  context: ctx,
                  entitlement: refunded,
                  allInvoices: manyLogs,
                  authSync: authSync,
                ),
                child: const Text('OpenLongInvoice'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenLongInvoice'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pro_invoice_sheet')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('invoice_refund_success_card')),
          matching: find.textContaining('Please check your bank account and UPI app'),
        ),
        findsOneWidget,
      );

      await tester.fling(
        find.byKey(const Key('pro_invoice_drag_handle')),
        const Offset(0, 420),
        1200,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_invoice_sheet')), findsNothing);
    });

    testWidgets('Checklist-to-Points strips brackets, IMP preserves user color, and new ball artworks render',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2280);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);

      // 1) Checklist conversion helpers strip all [ ] / [x] brackets
      expect(
        ChecklistItemsEditor.convertChecklistToBullets('[ ] Milk\n[x] Eggs\n[ ] '),
        '• Milk\n• Eggs',
      );
      expect(
        ChecklistItemsEditor.convertChecklistToBullets('[ ] \n[ ] '),
        '• ',
      );
      expect(
        ChecklistItemsEditor.convertChecklistToNumbered('[ ] First\n[x] Second'),
        '1. First\n2. Second',
      );

      // 2) NoteEditorSheet: switch checklist -> + Point leaves zero raw brackets; IMP preserves chosen color & hides unprofessional text
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();
      addTearDown(store.dispose);

      final impYellow = StickyNote(
        id: 'imp_yellow_1',
        title: 'IMP Yellow',
        content: '[ ] Buy bread\n[ ] ',
        collectionId: store.defaultCollectionId,
        colorId: 'butter',
        importance: NoteImportance.important,
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                final resolved = resolveNoteCardPalette(ctx, impYellow);
                expect(resolved.id, 'butter');
                return ElevatedButton(
                  onPressed: () => showNoteEditorSheet(
                    context: ctx,
                    store: store,
                    existingNote: impYellow,
                  ),
                  child: const Text('OpenImpNote'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenImpNote'));
      await tester.pumpAndSettle();

      expect(
        find.text('IMP ★ notes display in green on home (selected base color is saved)'),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('editor_point_pill')));
      await tester.pumpAndSettle();
      final contentField =
          tester.widget<TextField>(find.byKey(const Key('editor_content_field')));
      expect(contentField.controller!.text, '• Buy bread');
      expect(contentField.controller!.text.contains('['), isFalse);
      Navigator.of(tester.element(find.byKey(const Key('editor_point_pill')))).pop();
      await tester.pumpAndSettle();

      // 3) HomeScreen: nav_slide_ball_img in bottom bar & triage_board_empty_img on empty Triage Board
      final emptyStore = NotesStore(useCryptoIsolate: false);
      addTearDown(emptyStore.dispose);
      await tester.pumpWidget(MaterialApp(home: HomeScreen(store: emptyStore)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav_slide_ball_img')), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav_triage_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('triage_board_empty_img')), findsOneWidget);

      // 4) Pro feature dialog shows before-purchase-pro-hint & buildProPurchasedSnackBar shows purchased-successfully-popup-icon
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showProFeatureDialog(
                      context: ctx,
                      feature: ProFeature.collectionAddNote,
                    ),
                    child: const Text('ShowProHint'),
                  ),
                  ElevatedButton(
                    onPressed: () => ScaffoldMessenger.of(ctx)
                        .showSnackBar(buildProPurchasedSnackBar(ctx)),
                    child: const Text('ShowPurchased'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ShowProHint'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('before_purchase_pro_hint_img')), findsOneWidget);
      await tester.tap(find.byKey(const Key('pro_dialog_ok_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('ShowPurchased'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('purchased_successfully_popup_img')), findsOneWidget);
    });

    testWidgets('HomeScreen Pro Gift ticket pops up, stays in Preferences & Actions, and claims cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2280);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = NotesStore(prefs: prefs, useCryptoIsolate: false);
      await store.load();
      addTearDown(store.dispose);

      var claimed = false;
      ProGiftService.fetcherOverride = () async => claimed
          ? null
          : const ProGiftTicket(
              email: 'friend@example.com',
              status: 'pending',
              plan: 'monthly_30d',
              planTitle: '30-Day Pro Gift',
              durationDays: 30,
              note: 'Enjoy Slide Notes Pro!',
              orderId: 'gift_test_1',
            );
      ProGiftService.claimerOverride = () async {
        claimed = true;
        return const ProGiftClaimResult(claimed: true);
      };
      addTearDown(() {
        ProGiftService.fetcherOverride = null;
        ProGiftService.claimerOverride = null;
      });

      final backend = _TestInvoiceBackend(
        initialUser: const AuthUserProfile(
          uid: 'gift_u1',
          email: 'friend@example.com',
          displayName: 'Friend',
          username: 'friend',
          gender: 'Male',
          profession: 'Creator',
          provider: 'google',
        ),
      );
      final authSync = AuthSyncService(backend: backend, store: store);
      addTearDown(authSync.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store, authSync: authSync),
        ),
      );
      await tester.pumpAndSettle();

      // Popup automatically opens on launch with pending ticket
      expect(find.byKey(const Key('pro_gift_claim_dialog')), findsOneWidget);
      expect(find.text('Claim Your Pro Access!'), findsOneWidget);
      expect(find.text('Enjoy Slide Notes Pro!'), findsOneWidget);

      // Dismiss with Later -> Claim Ticket stays visible in Insights -> Preferences & Actions
      await tester.tap(find.byKey(const Key('pro_gift_later_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_gift_claim_dialog')), findsNothing);

      await tester.tap(find.byKey(const Key('nav_stats_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('claim_pro_ticket_tile')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('claim_pro_ticket_tile')), findsOneWidget);

      // Tap Claim Ticket -> Claim Pro Access -> hides tile & shows purchased popup icon
      await tester.tap(find.byKey(const Key('claim_pro_ticket_tile')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pro_gift_claim_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('pro_gift_claim_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('claim_pro_ticket_tile')), findsNothing);
      expect(find.byKey(const Key('purchased_successfully_popup_img')), findsOneWidget);
    });

    testWidgets('VaultPasswordCard renders cleanly with reveal and copy actions in 2-col grid',
        (tester) async {
      final entry = VaultPasswordEntry(
        id: 'vp_ui_1',
        title: 'Gmail Account',
        subtitle: 'dev@gmail.com',
        type: VaultSecretType.text,
        secretValue: 'UltraSecret!99',
        colorId: 'violet',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 170,
                height: 180,
                child: VaultPasswordCard(
                  entry: entry,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('PASSWORD'), findsOneWidget);
      expect(find.text('Gmail Account'), findsOneWidget);
      expect(find.text('••••••••'), findsOneWidget);
      expect(find.byKey(const Key('vault_pwd_copy_vp_ui_1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('vault_pwd_reveal_vp_ui_1')));
      await tester.pumpAndSettle();
      expect(find.text('UltraSecret!99'), findsOneWidget);
    });
  });
}
