import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slide_notes/models/note_models.dart';
import 'package:slide_notes/screens/full_page_note_screen.dart';
import 'package:slide_notes/services/auth_sync_service.dart';
import 'package:slide_notes/services/clipboard_guard.dart';
import 'package:slide_notes/services/security_bridge.dart';
import 'package:slide_notes/state/notes_store.dart';
import 'package:slide_notes/widgets/checklist_items_editor.dart';
import 'package:slide_notes/widgets/draggable_notes_grid.dart';
import 'package:slide_notes/widgets/note_editor_sheet.dart';
import 'package:slide_notes/widgets/pro_invoice_sheet.dart';

class _TestInvoiceBackend implements AuthSyncBackend {
  @override
  Future<RefundRequestRecord?> fetchMyRefundRequest(String orderId) async =>
      null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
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
  });
}
