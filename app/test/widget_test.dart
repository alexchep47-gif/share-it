import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_it/main.dart';
import 'package:share_it/screens/viewer_screen.dart';
import 'package:share_it/state/app_state.dart';
import 'package:share_it/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AppState> _state() async {
  SharedPreferences.setMockInitialValues({'deviceName': 'Lynx 123'});
  return AppState(await SharedPreferences.getInstance(), version: '1.0.0', build: 1);
}

Future<void> _viewer(WidgetTester tester, File f) async {
  final state = await _state();
  await tester.runAsync(() async {
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: ViewerScreen(file: f),
        ),
      ),
    );
  });
  // Le lecteur charge en plusieurs étapes (type du fichier, contenu, analyse en arrière-plan).
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump();
  }
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('viewer'));
  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('accueil : envoyer, recevoir, sans compte', (tester) async {
    await tester.pumpWidget(ShareItApp(state: await _state()));
    await tester.pump();
    expect(find.text('Envoyer'), findsOneWidget);
    expect(find.text('Recevoir'), findsOneWidget);
    expect(find.textContaining('Lynx 123'), findsOneWidget);
    expect(find.textContaining('sans internet'), findsOneWidget);
    expect(find.text('Ouvrir un fichier'), findsOneWidget);
    // Aucun mot technique sur l’accueil.
    for (final w in ['QR', 'point d’accès', 'PIN', 'APK', 'GHz']) {
      expect(find.textContaining(w), findsNothing, reason: w);
    }
  });

  testWidgets('écran d’envoi : bouton désactivé tant que rien n’est choisi', (tester) async {
    await tester.pumpWidget(ShareItApp(state: await _state()));
    await tester.pump();
    await tester.tap(find.byKey(const Key('send-card')));
    await tester.pumpAndSettle();
    expect(find.text('Choisis ce que tu veux envoyer'), findsOneWidget);
    expect(find.text('Tous fichiers'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.ancestor(of: find.text('Choisis ce que tu veux envoyer'), matching: find.byWidgetPredicate((w) => w is FilledButton)),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('JSON affiché indenté', (tester) async {
    final f = File('${tmp.path}/config.json')..writeAsStringSync('{"nom":"Share it","ok":true}');
    await _viewer(tester, f);
    expect(find.textContaining('"nom": "Share it"'), findsOneWidget);
  });

  testWidgets('CSV affiché en tableau', (tester) async {
    final f = File('${tmp.path}/compta.csv')..writeAsStringSync('Nom;Montant\n"Dupont; Jean";12,50\nMartin;3\n');
    await _viewer(tester, f);
    expect(find.text('3 lignes · 2 colonnes'), findsOneWidget);
    expect(find.text('Dupont; Jean'), findsOneWidget);
    expect(find.text('Montant'), findsOneWidget);
  });

  testWidgets('contact vCard lisible', (tester) async {
    final f = File('${tmp.path}/amis.vcf')
      ..writeAsStringSync('BEGIN:VCARD\nVERSION:3.0\nFN:Awa Ndiaye\nTEL;TYPE=CELL:+221 77 000 00 00\nEND:VCARD\n');
    await _viewer(tester, f);
    expect(find.text('Awa Ndiaye'), findsOneWidget);
    expect(find.textContaining('+221'), findsOneWidget);
  });

  testWidgets('archive ZIP : liste du contenu', (tester) async {
    final a = Archive()
      ..add(ArchiveFile.bytes('photos/plage.jpg', [1, 2, 3]))
      ..add(ArchiveFile.string('lisez-moi.txt', 'salut'));
    final f = File('${tmp.path}/pack.zip')..writeAsBytesSync(ZipEncoder().encode(a));
    await _viewer(tester, f);
    expect(find.text('plage.jpg'), findsOneWidget);
    expect(find.text('lisez-moi.txt'), findsOneWidget);
  });

  testWidgets('APK : propose l’installation', (tester) async {
    final f = File('${tmp.path}/Jeu.apk')..writeAsBytesSync([0x50, 0x4B, 3, 4]);
    await _viewer(tester, f);
    expect(find.text('Installer l’application'), findsOneWidget);
  });

  testWidgets('PDF hors Android : message clair et solutions de repli', (tester) async {
    final f = File('${tmp.path}/rapport.pdf')..writeAsBytesSync([0x25, 0x50, 0x44, 0x46]);
    await _viewer(tester, f);
    expect(find.textContaining('lecteur PDF'), findsOneWidget);
    expect(find.text('Voir le contenu tel quel'), findsOneWidget);
    expect(find.text('Ouvrir avec une autre application'), findsOneWidget);
  });

  testWidgets('texte brut', (tester) async {
    final f = File('${tmp.path}/notes.txt')..writeAsStringSync('Liste de courses : pain, lait');
    await _viewer(tester, f);
    expect(find.textContaining('pain, lait'), findsOneWidget);
  });
}
