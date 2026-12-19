import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_it/screens/viewer_screen.dart';
import 'package:share_it/state/app_state.dart';
import 'package:share_it/theme.dart';
import 'package:share_it/viewers/archive_view.dart';
import 'package:share_it/viewers/ebook.dart';
import 'package:share_it/viewers/formats.dart';
import 'package:share_it/viewers/html.dart';
import 'package:share_it/viewers/model.dart';
import 'package:share_it/viewers/office.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 1×1 pixel PNG.
final _png = base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

Uint8List _zip(Map<String, Object> files) {
  final a = Archive();
  files.forEach((name, content) {
    a.add(content is String ? ArchiveFile.string(name, content) : ArchiveFile.bytes(name, content as List<int>));
  });
  return Uint8List.fromList(ZipEncoder().encode(a));
}

const _w =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"';

Uint8List docx() => _zip({
  'word/document.xml':
      '<?xml version="1.0"?><w:document $_w><w:body>'
      '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Rapport annuel</w:t></w:r></w:p>'
      '<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Important :</w:t></w:r><w:r><w:t xml:space="preserve"> tout va bien.</w:t></w:r></w:p>'
      '<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/></w:numPr></w:pPr><w:r><w:t>Premier point</w:t></w:r></w:p>'
      '<w:p><w:r><w:t>Effacé</w:t></w:r><w:del><w:r><w:delText>supprimé</w:delText></w:r></w:del></w:p>'
      '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Ville</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Ventes</w:t></w:r></w:p></w:tc></w:tr>'
      '<w:tr><w:tc><w:p><w:r><w:t>Dakar</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>42</w:t></w:r></w:p></w:tc></w:tr></w:tbl>'
      '<w:p><w:r><w:drawing><a:blip r:embed="rId5"/></w:drawing></w:r></w:p>'
      '</w:body></w:document>',
  'word/_rels/document.xml.rels':
      '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId5" Type="image" Target="media/image1.png"/></Relationships>',
  'word/media/image1.png': _png,
});

Uint8List xlsx() => _zip({
  'xl/workbook.xml':
      '<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'
      '<sheet name="Budget" sheetId="1" r:id="rId1"/><sheet name="Notes" sheetId="2" r:id="rId2"/></sheets></workbook>',
  'xl/_rels/workbook.xml.rels':
      '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="/xl/worksheets/sheet2.xml"/></Relationships>',
  'xl/sharedStrings.xml':
      '<?xml version="1.0"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<si><t>Poste</t></si><si><r><t>Mon</t></r><r><t>tant</t></r></si><si><t>Loyer</t></si></sst>',
  'xl/worksheets/sheet1.xml':
      '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
      '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
      '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>450.5</v></c><c r="D2" t="b"><v>1</v></c></row>'
      '<row r="4"><c r="A4" t="inlineStr"><is><t>Total</t></is></c><c r="B4"><v>1200</v></c></row>'
      '</sheetData></worksheet>',
  'xl/worksheets/sheet2.xml':
      '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
      '<row r="1"><c r="AA1" t="inlineStr"><is><t>loin</t></is></c></row></sheetData></worksheet>',
});

Uint8List pptx() => _zip({
  'ppt/presentation.xml':
      '<?xml version="1.0"?><p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><p:sldIdLst>'
      '<p:sldId id="257" r:id="rId3"/><p:sldId id="256" r:id="rId2"/></p:sldIdLst></p:presentation>',
  'ppt/_rels/presentation.xml.rels':
      '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId2" Target="slides/slide2.xml"/><Relationship Id="rId3" Target="slides/slide1.xml"/></Relationships>',
  'ppt/slides/slide1.xml': _slide('Bienvenue', 'Ordre du jour'),
  'ppt/slides/slide2.xml': _slide('Résultats', 'En hausse'),
});

String _slide(String title, String body) =>
    '<?xml version="1.0"?><p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree>'
    '<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>$title</a:t></a:r></a:p></p:txBody></p:sp>'
    '<p:sp><p:nvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:rPr b="1"/><a:t>$body</a:t></a:r></a:p></p:txBody></p:sp>'
    '</p:spTree></p:cSld></p:sld>';

const _odfNs =
    'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
    'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
    'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
    'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
    'xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" '
    'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0"';

Uint8List odt() => _zip({
  'mimetype': 'application/vnd.oasis.opendocument.text',
  'content.xml':
      '<?xml version="1.0"?><office:document-content $_odfNs>'
      '<office:automatic-styles><style:style style:name="T1"><style:text-properties fo:font-weight="bold"/></style:style></office:automatic-styles>'
      '<office:body><office:text>'
      '<text:h text:outline-level="2">Chapitre deux</text:h>'
      '<text:p>Un<text:s text:c="2"/>texte <text:span text:style-name="T1">gras</text:span>.</text:p>'
      '<text:list><text:list-item><text:p>Élément de liste</text:p></text:list-item></text:list>'
      '<table:table><table:table-row><table:table-cell><text:p>a</text:p></table:table-cell>'
      '<table:table-cell table:number-columns-repeated="2"><text:p>b</text:p></table:table-cell></table:table-row></table:table>'
      '</office:text></office:body></office:document-content>',
});

Uint8List ods() => _zip({
  'mimetype': 'application/vnd.oasis.opendocument.spreadsheet',
  'content.xml':
      '<?xml version="1.0"?><office:document-content $_odfNs><office:body><office:spreadsheet>'
      '<table:table table:name="Stock"><table:table-row><table:table-cell><text:p>Article</text:p></table:table-cell>'
      '<table:table-cell><text:p>Qté</text:p></table:table-cell><table:table-cell table:number-columns-repeated="16380"/></table:table-row>'
      '<table:table-row><table:table-cell><text:p>Riz</text:p></table:table-cell><table:table-cell><text:p>12</text:p></table:table-cell></table:table-row>'
      '<table:table-row table:number-rows-repeated="1048000"><table:table-cell table:number-columns-repeated="16384"/></table:table-row>'
      '</table:table></office:spreadsheet></office:body></office:document-content>',
});

Uint8List odp() => _zip({
  'mimetype': 'application/vnd.oasis.opendocument.presentation',
  'content.xml':
      '<?xml version="1.0"?><office:document-content $_odfNs><office:body><office:presentation>'
      '<draw:page draw:name="p1"><draw:frame><draw:text-box><text:p>Titre de diapo</text:p></draw:text-box></draw:frame></draw:page>'
      '</office:presentation></office:body></office:document-content>',
});

Uint8List epub() => _zip({
  'mimetype': 'application/epub+zip',
  'META-INF/container.xml':
      '<?xml version="1.0"?><container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>',
  'OEBPS/content.opf':
      '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<metadata><dc:title>Le Petit Livre</dc:title><dc:creator>A. Diop</dc:creator></metadata>'
      '<manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
      '<item id="c1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>'
      '<item id="c2" href="text/ch%202.xhtml" media-type="application/xhtml+xml"/>'
      '<item id="img" href="images/cover.png" media-type="image/png"/></manifest>'
      '<spine toc="ncx"><itemref idref="c1"/><itemref idref="c2"/></spine></package>',
  'OEBPS/toc.ncx':
      '<?xml version="1.0"?><ncx><navMap>'
      '<navPoint><navLabel><text>Le départ</text></navLabel><content src="text/ch1.xhtml#debut"/></navPoint>'
      '<navPoint><navLabel><text>L’arrivée</text></navLabel><content src="text/ch%202.xhtml"/></navPoint></navMap></ncx>',
  'OEBPS/text/ch1.xhtml':
      '<html><head><title>x</title><style>p{color:red}</style></head><body>'
      '<h1>Un</h1><p>Il était <em>une fois</em>&nbsp;&mdash; vraiment.</p><img src="../images/cover.png" alt="couverture"/></body></html>',
  'OEBPS/text/ch 2.xhtml': '<html><body><p>Fin de l&#39;histoire.</p></body></html>',
  'OEBPS/images/cover.png': _png,
});

Uint8List fb2() {
  const xml =
      '<?xml version="1.0" encoding="windows-1251"?><FictionBook xmlns:l="http://www.w3.org/1999/xlink"><description><title-info>'
      '<author><first-name>Лев</first-name><last-name>Толстой</last-name></author><book-title>Война и мир</book-title></title-info></description>'
      '<body><section><title><p>Глава первая</p></title><p>Привет, <strong>мир</strong>!</p><image l:href="#pic"/></section>'
      '<section><title><p>Глава вторая</p></title><p>Конец.</p></section></body>'
      '<binary id="pic" content-type="image/png">PIC</binary></FictionBook>';
  final withPic = xml.replaceFirst('PIC', base64.encode(_png));
  // Encodage Windows-1251.
  const table = 'АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюя';
  return Uint8List.fromList([
    for (final r in withPic.runes)
      if (r < 128) r else if (table.contains(String.fromCharCode(r))) 0xC0 + table.indexOf(String.fromCharCode(r)) else 0x3F,
  ]);
}

Uint8List mobi(String html, {String title = 'Mon livre'}) {
  final text = utf8.encode(html);
  final name = utf8.encode(title);
  const mobiHeaderLen = 0xE8;
  final r0 = Uint8List(16 + mobiHeaderLen + name.length);
  final d0 = ByteData.sublistView(r0);
  d0.setUint16(0, 1); // pas de compression
  d0.setUint32(4, text.length);
  d0.setUint16(8, 1); // 1 enregistrement de texte
  d0.setUint16(10, 4096);
  r0.setRange(16, 20, ascii.encode('MOBI'));
  d0.setUint32(20, mobiHeaderLen);
  d0.setUint32(28, 65001);
  d0.setUint32(84, 16 + mobiHeaderLen);
  d0.setUint32(88, name.length);
  d0.setUint32(16 + 0x5C, 0xFFFFFFFF);
  r0.setRange(16 + mobiHeaderLen, r0.length, name);
  const headerLen = 78 + 2 * 8 + 2;
  final out = BytesBuilder();
  final h = Uint8List(headerLen);
  final hd = ByteData.sublistView(h);
  h.setRange(0, 7, ascii.encode('MonLivr'));
  h.setRange(60, 68, ascii.encode('BOOKMOBI'));
  hd.setUint16(76, 2);
  hd.setUint32(78, headerLen);
  hd.setUint32(86, headerLen + r0.length);
  out
    ..add(h)
    ..add(r0)
    ..add(text);
  return out.takeBytes();
}

Uint8List ttfWithName(String name) {
  final str = <int>[
    for (final c in name.codeUnits) ...[c >> 8, c & 0xFF],
  ];
  final b = BytesBuilder();
  final head = ByteData(12 + 16);
  head.setUint32(0, 0x00010000);
  head.setUint16(4, 1);
  final tag = ascii.encode('name');
  for (var i = 0; i < 4; i++) {
    head.setUint8(12 + i, tag[i]);
  }
  head.setUint32(12 + 8, 28);
  head.setUint32(12 + 12, 18 + str.length);
  final nameTable = ByteData(6 + 12);
  nameTable.setUint16(2, 1);
  nameTable.setUint16(4, 18);
  nameTable.setUint16(6, 3);
  nameTable.setUint16(8, 1);
  nameTable.setUint16(10, 0x409);
  nameTable.setUint16(12, 4);
  nameTable.setUint16(14, str.length);
  nameTable.setUint16(16, 0);
  b
    ..add(head.buffer.asUint8List())
    ..add(nameTable.buffer.asUint8List())
    ..add(str);
  return b.takeBytes();
}

String _text(List<DocBlock> blocks) => blocks
    .map(
      (b) => switch (b) {
        DocHeading(:final text) => '# $text',
        DocPara() => b.plain,
        DocTable(:final rows) => rows.map((r) => r.join('|')).join('/'),
        DocImage() => '[image]',
        DocRule(:final label) => '--${label ?? ''}--',
      },
    )
    .join('\n');

void main() {
  group('bureautique', () {
    test('Word : titres, gras, listes, tableaux, images, texte supprimé ignoré', () {
      final d = parseDocx(docx());
      final t = _text(d.blocks);
      expect(t, contains('# Rapport annuel'));
      expect(t, contains('Important : tout va bien.'));
      expect(t, contains('Ville|Ventes/Dakar|42'));
      expect(t, contains('[image]'));
      expect(t, isNot(contains('supprimé')));
      final bold = d.blocks.whereType<DocPara>().first.spans.first;
      expect(bold.bold, isTrue);
      expect(d.blocks.whereType<DocPara>().any((p) => p.bullet && p.plain == 'Premier point'), isTrue);
    });

    test('Excel : feuilles, textes partagés, nombres, booléens, colonnes lointaines', () {
      final s = parseXlsx(xlsx());
      expect(s.map((x) => x.name), ['Budget', 'Notes']);
      expect(s[0].rows[0], ['Poste', 'Montant', '', '']);
      expect(s[0].rows[1], ['Loyer', '450,5', '', 'VRAI']);
      expect(s[0].rows[3].take(2), ['Total', '1200']);
      expect(s[1].rows[0].length, 27);
      expect(s[1].rows[0].last, 'loin');
    });

    test('PowerPoint : ordre des diapositives de la présentation', () {
      final t = _text(parsePptx(pptx()).blocks);
      expect(t.indexOf('Bienvenue'), lessThan(t.indexOf('Résultats')));
      expect(t, contains('--Diapositive 1--'));
      expect(t, contains('# Bienvenue'));
      expect(t, contains('Ordre du jour'));
    });

    test('OpenDocument texte, classeur et présentation', () {
      final t = _text(parseOdt(odt()).blocks);
      expect(t, contains('# Chapitre deux'));
      expect(t, contains('Un  texte gras.'));
      expect(t, contains('Élément de liste'));
      expect(t, contains('a|b|b'));
      final p = parseOdt(odt()).blocks.whereType<DocPara>().first;
      expect(p.spans.firstWhere((s) => s.text == 'gras').bold, isTrue);

      final sheets = parseOds(ods());
      expect(sheets.single.name, 'Stock');
      expect(sheets.single.rows, [
        ['Article', 'Qté'],
        ['Riz', '12'],
      ]);
      expect(_text(parseOdp(odp()).blocks), contains('Titre de diapo'));
    });

    test('RTF : gras, accents ANSI et Unicode, tables ignorées', () {
      final d = parseRtf(r"{\rtf1\ansi{\fonttbl{\f0 Arial;}}{\colortbl;\red0;}\b Gras\b0  normal\par Caf\'e9 \u233?t\'e9\par}");
      expect(_text(d.blocks), 'Gras normal\nCafé été');
      expect(d.blocks.whereType<DocPara>().first.spans.first.bold, isTrue);
    });

    test('ancien format Office : extraction du texte', () {
      final garbage = List<int>.generate(300, (i) => (i * 37) % 7);
      final words = <int>[
        for (final c in 'Compte rendu de réunion'.codeUnits) ...[c & 0xFF, c >> 8],
      ];
      final d = parseLegacyOffice(Uint8List.fromList([...garbage, ...words, 0, 0, ...garbage]));
      expect(_text(d.blocks), contains('Compte rendu de réunion'));
      expect(d.note, isNotNull);
    });

    test('fichier abîmé : message clair', () {
      expect(() => parseDocx(Uint8List.fromList([1, 2, 3])), throwsA(isA<ViewerException>()));
    });
  });

  group('livres', () {
    test('EPUB : titre, auteur, chapitres dans l’ordre, table des matières, images', () {
      final b = parseEpub(epub());
      expect(b.title, 'Le Petit Livre');
      expect(b.author, 'A. Diop');
      expect(b.chapters.map((c) => c.title), ['Le départ', 'L’arrivée']);
      final t = _text(b.chapters[0].blocks);
      expect(t, contains('Il était une fois\u00A0— vraiment.'));
      expect(t, contains('[image]'));
      expect(t, isNot(contains('color')));
      expect(_text(b.chapters[1].blocks), "Fin de l'histoire.");
    });

    test('FB2 en Windows-1251 : cyrillique, chapitres, image intégrée', () {
      final b = parseFb2(fb2());
      expect(b.title, 'Война и мир');
      expect(b.author, 'Лев Толстой');
      expect(b.chapters.map((c) => c.title), ['Глава первая', 'Глава вторая']);
      expect(_text(b.chapters[0].blocks), contains('Привет, мир!'));
      expect(_text(b.chapters[0].blocks), contains('[image]'));
    });

    test('MOBI : titre, découpage aux sauts de page', () {
      final b = parseMobi(mobi('<h1>Début</h1><p>Bonjour</p><mbp:pagebreak/><p>Suite du livre</p>'));
      expect(b.title, 'Mon livre');
      expect(b.chapters.length, 2);
      expect(b.chapters[0].title, 'Début');
      expect(_text(b.chapters[1].blocks), 'Suite du livre');
    });

    test('décompression PalmDOC', () {
      final out = palmDocDecompress(Uint8List.fromList([0x61, 0x62, 0x63, 0x80, 0x18, 0xC1, 0x02, 0x21, 0x21]));
      expect(utf8.decode(out), 'abcabc A!!');
    });

    test('table Windows-1251 complète', () {
      expect(decodeCp1251(List<int>.generate(128, (i) => i + 128)).length, 128);
      expect(decodeCp1251([0xC0, 0xFF]), 'Ая');
    });
  });

  group('texte et formats divers', () {
    test('HTML : entités, listes, tableaux, scripts ignorés', () {
      final t = _text(
        htmlToBlocks(
          '<html><head><script>alert(1)</script></head><body><h2>Menu &amp; prix</h2>'
          '<ul><li>Thé</li><li>Café &#x2615;</li></ul><table><tr><th>Plat</th><th>Prix</th></tr><tr><td>Yassa</td><td>5&euro;</td></tr></table>'
          '<p>Fin<br>ligne</p></body></html>',
        ),
      );
      expect(t, contains('# Menu & prix'));
      expect(t, contains('Café ☕'));
      expect(t, contains('Plat|Prix/Yassa|5€'));
      expect(t, contains('Fin\nligne'));
      expect(t, isNot(contains('alert')));
    });

    test('Markdown : titres, listes, code, tableaux, emphase', () {
      final d = parseMarkdown(
        '# Titre\n\nTexte **gras** et `code`.\n\n- un\n- deux\n\n```\nx = 1\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n',
      );
      final t = _text(d.blocks);
      expect(t, contains('# Titre'));
      expect(t, contains('Texte gras et code.'));
      expect(t, contains('x = 1'));
      expect(t, contains('a|b/1|2'));
      expect(d.blocks.whereType<DocPara>().where((p) => p.bullet).length, 2);
    });

    test('agenda ICS : lignes repliées, heure UTC, journée entière', () {
      final ev = parseIcs(
        'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nSUMMARY:Réunion d\\, équipe\r\nDTSTART:20261220T090000Z\r\n'
        'LOCATION:Salle\r\n  B\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nSUMMARY:Férié\r\nDTSTART;VALUE=DATE:20261225\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n',
      );
      expect(ev.length, 2);
      expect(ev[0].summary, 'Réunion d, équipe');
      expect(ev[0].location, 'Salle B');
      expect(ev[0].start!.toUtc(), DateTime.utc(2026, 12, 20, 9));
      expect(ev[1].allDay, isTrue);
    });

    test('e-mail EML : objet encodé, corps quoted-printable, pièce jointe base64', () {
      final m = parseEml(
        'From: Awa <awa@example.com>\r\nSubject: =?utf-8?B?${base64.encode(utf8.encode('Résumé du mois'))}?=\r\n'
        'Content-Type: multipart/mixed; boundary="XX"\r\n\r\n--XX\r\nContent-Type: text/plain; charset=utf-8\r\n'
        'Content-Transfer-Encoding: quoted-printable\r\n\r\nBonjour =C3=A0 tous=\r\n !\r\n--XX\r\n'
        'Content-Type: image/png; name="logo.png"\r\nContent-Disposition: attachment; filename="logo.png"\r\n'
        'Content-Transfer-Encoding: base64\r\n\r\n${base64.encode(_png)}\r\n--XX--\r\n',
      );
      expect(m.subject, 'Résumé du mois');
      expect(m.headers['from'], contains('Awa'));
      expect(m.body, 'Bonjour à tous !');
      expect(m.attachments.single.name, 'logo.png');
      expect(m.attachments.single.bytes, _png);
    });

    test('sous-titres SRT et VTT', () {
      final c = parseSubtitles(
        '1\n00:00:01,500 --> 00:00:03,000\n<i>Bonjour</i>\n\n2\n00:01:02,000 --> 00:01:04,000\nAu revoir\n',
      );
      expect(c.length, 2);
      expect(c[0].text, 'Bonjour');
      expect(c[0].start, const Duration(seconds: 1, milliseconds: 500));
      expect(c[1].start, const Duration(minutes: 1, seconds: 2));
      expect(parseSubtitles('WEBVTT\n\n00:05.000 --> 00:06.000\nSalut').single.start, const Duration(seconds: 5));
    });

    test('encodage : UTF-8, Windows-1252, BOM UTF-16', () {
      expect(decodeText(Uint8List.fromList(utf8.encode('été'))), 'été');
      expect(decodeText(Uint8List.fromList([0x63, 0x61, 0x66, 0xE9, 0x20, 0x80])), 'café €');
      expect(decodeText(Uint8List.fromList([0xFF, 0xFE, 0x41, 0x00, 0xE9, 0x00])), 'Aé');
      final cut = utf8.encode('Noël à Dakar');
      // « à » coupé en fin d'aperçu : on reste en UTF-8.
      expect(decodeText(Uint8List.fromList(cut.sublist(0, 7))), 'Noël ');
    });

    test('reconnaissance par le contenu', () {
      expect(sniffExtension(Uint8List.fromList(ascii.encode('%PDF-1.7'))), 'pdf');
      expect(sniffExtension(Uint8List.fromList(_png)), 'png');
      expect(sniffExtension(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), 'jpg');
      final d = docx();
      expect(sniffExtension(d.sublist(0, 64), zipNames: d), 'docx');
      final e = epub();
      expect(sniffExtension(e.sublist(0, 200), zipNames: e), 'epub');
      expect(sniffExtension(Uint8List.fromList(utf8.encode('BEGIN:VCARD\nFN:x'))), 'vcf');
      expect(sniffExtension(Uint8List.fromList(utf8.encode('{"a":1}'))), 'json');
      expect(sniffExtension(Uint8List.fromList(utf8.encode('Juste du texte.'))), 'txt');
      expect(sniffExtension(Uint8List.fromList([0, 1, 2, 3, 200, 0])), isNull);
    });

    test('nom d’une police TrueType', () {
      expect(fontFullName(ttfWithName('Ubuntu Bold')), 'Ubuntu Bold');
    });

    test('extraction sûre : aucun chemin ne sort du dossier', () {
      final sep = Platform.pathSeparator;
      expect(safeRelativePath('../../etc/passwd'), 'etc${sep}passwd');
      expect(safeRelativePath('/abs/x.txt'), 'abs${sep}x.txt');
      expect(safeRelativePath(r'a\..\..\b.txt'), 'a${sep}b.txt');
      expect(safeRelativePath('..'), 'fichier');
    });
  });

  group('lecteurs à l’écran', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('lecteurs'));
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<void> open(WidgetTester tester, File f) async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState(await SharedPreferences.getInstance(), version: '1.0.0', build: 1);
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
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pump();
      }
    }

    testWidgets('Word', (tester) async {
      await open(tester, File('${tmp.path}/rapport.docx')..writeAsBytesSync(docx()));
      expect(find.text('Rapport annuel'), findsOneWidget);
      expect(find.text('Dakar'), findsOneWidget);
    });

    testWidgets('Excel : onglets des feuilles', (tester) async {
      await open(tester, File('${tmp.path}/budget.xlsx')..writeAsBytesSync(xlsx()));
      expect(find.text('Budget'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      expect(find.text('Loyer'), findsOneWidget);
      await tester.tap(find.text('Notes'));
      await tester.pump();
      expect(find.text('1 ligne · 27 colonnes'), findsOneWidget);
    });

    testWidgets('PowerPoint', (tester) async {
      await open(tester, File('${tmp.path}/cours.pptx')..writeAsBytesSync(pptx()));
      expect(find.text('Bienvenue'), findsOneWidget);
      expect(find.text('Diapositive 1'), findsOneWidget);
    });

    testWidgets('EPUB : liseuse et chapitre suivant', (tester) async {
      await open(tester, File('${tmp.path}/livre.epub')..writeAsBytesSync(epub()));
      expect(find.text('Le Petit Livre'), findsOneWidget);
      expect(find.textContaining('Chapitre 1 / 2'), findsOneWidget);
      await tester.tap(find.text('Suivant'));
      await tester.pump();
      expect(find.textContaining('Chapitre 2 / 2'), findsOneWidget);
      expect(find.text("Fin de l'histoire."), findsOneWidget);
    });

    testWidgets('Markdown : lecture et source', (tester) async {
      await open(tester, File('${tmp.path}/LISEZMOI.md')..writeAsStringSync('# Bonjour\n\nSalut **toi**.'));
      expect(find.text('Bonjour'), findsOneWidget);
      await tester.tap(find.text('Texte d’origine'));
      await tester.pump();
      expect(find.text('# Bonjour'), findsOneWidget);
    });

    testWidgets('agenda', (tester) async {
      await open(
        tester,
        File('${tmp.path}/rdv.ics')..writeAsStringSync(
          'BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:Dentiste\nDTSTART:20270105T143000\nEND:VEVENT\nEND:VCALENDAR\n',
        ),
      );
      expect(find.text('Dentiste'), findsOneWidget);
      expect(find.textContaining('5 janv. 2027'), findsOneWidget);
    });

    testWidgets('e-mail et pièce jointe ouverte dans l’app', (tester) async {
      await open(
        tester,
        File('${tmp.path}/message.eml')..writeAsStringSync(
          'Subject: Photos\nContent-Type: multipart/mixed; boundary=B\n\n--B\nContent-Type: text/plain\n\nVoici.\n'
          '--B\nContent-Type: text/plain; name="liste.txt"\nContent-Disposition: attachment; filename=liste.txt\n\nPain et lait\n--B--\n',
        ),
      );
      expect(find.text('Photos'), findsOneWidget);
      expect(find.text('liste.txt'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('liste.txt'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pump();
      }
      expect(find.textContaining('Pain et lait'), findsOneWidget);
    });

    testWidgets('archive : ouvrir un élément sans l’extraire', (tester) async {
      final z = _zip({'docs/note.txt': 'Message caché'});
      await open(tester, File('${tmp.path}/pack.zip')..writeAsBytesSync(z));
      expect(find.text('Tout extraire dans « Fichiers »'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('note.txt'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pump();
      }
      expect(find.textContaining('Message caché'), findsOneWidget);
    });

    testWidgets('fichier sans extension reconnu d’après son contenu', (tester) async {
      await open(tester, File('${tmp.path}/contact')..writeAsStringSync('BEGIN:VCARD\nFN:Moussa Diallo\nEND:VCARD\n'));
      expect(find.text('Moussa Diallo'), findsOneWidget);
    });

    testWidgets('binaire inconnu : lecteur hexadécimal', (tester) async {
      await open(tester, File('${tmp.path}/donnees.bin')..writeAsBytesSync(List<int>.generate(100, (i) => i)));
      expect(find.textContaining('Contenu tel quel'), findsOneWidget);
      expect(find.textContaining('00000000', findRichText: true), findsOneWidget);
    });
  });
}
