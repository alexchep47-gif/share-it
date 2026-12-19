import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_it/core/history.dart';
import 'package:share_it/main.dart';
import 'package:share_it/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

HistoryEntry _entry(
  TransferDirection d,
  String peer, {
  TransferOutcome outcome = TransferOutcome.done,
  bool byOther = false,
  List<HistoryFile>? files,
}) => HistoryEntry(
  direction: d,
  peer: peer,
  at: DateTime(2026, 12, 19, 10, 30),
  files: files ?? const [HistoryFile(name: 'photo.jpg', size: 2048), HistoryFile(name: 'notes.txt', size: 10)],
  bytes: 2058,
  outcome: outcome,
  duration: const Duration(seconds: 3),
  cancelledByOther: byOther,
);

/// L'accueil a des animations sans fin : on avance de quelques images.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  test('historique : gardé sur le téléphone, du plus récent au plus ancien', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final h = TransferHistory(prefs);
    await h.add(_entry(TransferDirection.sent, 'Panda 456'));
    await h.add(
      _entry(
        TransferDirection.received,
        'Koala 789',
        outcome: TransferOutcome.cancelled,
        byOther: true,
        files: const [HistoryFile(name: 'film.mkv', size: 5000, complete: false)],
      ),
    );

    final again = TransferHistory(prefs);
    expect(again.entries, hasLength(2));
    final last = again.entries.first;
    expect(last.direction, TransferDirection.received);
    expect(last.peer, 'Koala 789');
    expect(last.statusLabel, 'Annulé par Koala 789');
    expect(last.files.single.complete, isFalse);
    expect(again.entries.last.statusLabel, 'Terminé');
    expect(again.entries.last.duration, const Duration(seconds: 3));

    await again.remove(last.id);
    expect(TransferHistory(prefs).entries, hasLength(1));
    await again.clear();
    expect(TransferHistory(prefs).entries, isEmpty);
  });

  test('historique limité en taille', () async {
    SharedPreferences.setMockInitialValues({});
    final h = TransferHistory(await SharedPreferences.getInstance());
    for (var i = 0; i < TransferHistory.maxEntries + 20; i++) {
      await h.add(_entry(TransferDirection.sent, 'P$i'));
    }
    expect(h.entries, hasLength(TransferHistory.maxEntries));
    expect(h.entries.first.peer, 'P${TransferHistory.maxEntries + 19}');
  });

  test('historique illisible : on repart de zéro', () async {
    SharedPreferences.setMockInitialValues({'history': '{pas du json'});
    expect(TransferHistory(await SharedPreferences.getInstance()).entries, isEmpty);
  });

  testWidgets('onglet Historique : envoyés, reçus, détail, effacer', (tester) async {
    SharedPreferences.setMockInitialValues({'deviceName': 'Lynx 123'});
    final state = AppState(await SharedPreferences.getInstance(), version: '1.0.0', build: 1);
    final tmp = Directory.systemTemp.createTempSync('hist');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final kept = File('${tmp.path}/photo.jpg')..writeAsBytesSync(List.filled(2048, 1));
    await tester.runAsync(() async {
      await state.history.add(_entry(TransferDirection.sent, 'Panda 456'));
      await state.history.add(
        _entry(
          TransferDirection.received,
          'Koala 789',
          files: [HistoryFile(name: 'photo.jpg', size: 2048, path: kept.path)],
        ),
      );
      await state.history.add(_entry(TransferDirection.received, 'Zèbre 1', outcome: TransferOutcome.cancelled));
    });

    await tester.pumpWidget(ShareItApp(state: state));
    await tester.pump();
    await tester.tap(find.text('Historique').last);
    await _settle(tester);

    expect(find.text('Envoyé à Panda 456'), findsOneWidget);
    expect(find.text('Reçu de Koala 789'), findsOneWidget);
    expect(find.text('Reçu de Zèbre 1'), findsOneWidget);
    expect(find.text('Annulé'), findsOneWidget);

    await tester.tap(find.text('Envoyés'));
    await _settle(tester);
    expect(find.text('Envoyé à Panda 456'), findsOneWidget);
    expect(find.textContaining('Reçu de'), findsNothing);

    await tester.tap(find.text('Reçus'));
    await _settle(tester);
    expect(find.text('Envoyé à Panda 456'), findsNothing);
    expect(find.text('Reçu de Koala 789'), findsOneWidget);

    // Détail : la liste des fichiers, et on peut retirer la ligne.
    await tester.tap(find.text('Reçu de Koala 789'));
    await _settle(tester);
    expect(find.textContaining('19/12/2026 à 10:30'), findsOneWidget);
    expect(find.textContaining('touche pour ouvrir'), findsOneWidget);
    await tester.tap(find.byKey(const Key('delete-entry')));
    await _settle(tester);
    expect(find.text('Reçu de Koala 789'), findsNothing);

    // Tout effacer, après confirmation.
    await tester.tap(find.text('Tout'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('clear-history')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('confirm-clear')));
    await _settle(tester);
    expect(find.text('Aucun transfert'), findsOneWidget);
    expect(kept.existsSync(), isTrue, reason: 'les fichiers restent sur le téléphone');
  });
}
