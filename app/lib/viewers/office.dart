import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'model.dart';

// ------------------------------------------------------------------ outils zip

Archive openZip(Uint8List bytes) {
  try {
    return ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const ViewerException('Fichier abîmé ou protégé par un mot de passe.');
  }
}

Uint8List? zipBytes(Archive a, String path) {
  final f = a.findFile(path) ?? a.findFile(path.replaceFirst(RegExp('^/'), ''));
  if (f == null || !f.isFile) return null;
  return f.content;
}

String? zipText(Archive a, String path) {
  final b = zipBytes(a, path);
  return b == null ? null : utf8.decode(b, allowMalformed: true);
}

XmlDocument? zipXml(Archive a, String path) {
  final t = zipText(a, path);
  if (t == null) return null;
  try {
    return XmlDocument.parse(t);
  } catch (_) {
    return null;
  }
}

/// Normalise « dossier/../x.png » en chemin d'archive.
String joinZipPath(String baseDir, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final parts = [...baseDir.split('/').where((p) => p.isNotEmpty)];
  for (final p in target.split('/')) {
    if (p == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (p != '.' && p.isNotEmpty) {
      parts.add(p);
    }
  }
  return parts.join('/');
}

String dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// Relations OOXML (Id → chemin absolu dans l'archive).
Map<String, String> _rels(Archive a, String partPath) {
  final dir = dirOf(partPath);
  final name = partPath.substring(partPath.lastIndexOf('/') + 1);
  final doc = zipXml(a, '${dir.isEmpty ? '' : '$dir/'}_rels/$name.rels');
  if (doc == null) return {};
  return {
    for (final r in doc.findAllElements('Relationship', namespaceUri: '*'))
      if (r.getAttribute('Id') != null && r.getAttribute('Target') != null && r.getAttribute('TargetMode') != 'External')
        r.getAttribute('Id')!: joinZipPath(dir, r.getAttribute('Target')!),
  };
}

String _local(XmlElement e) => e.name.local;

Iterable<XmlElement> _childrenNamed(XmlElement e, String local) => e.childElements.where((c) => _local(c) == local);

XmlElement? _child(XmlElement e, String local) {
  for (final c in e.childElements) {
    if (_local(c) == local) return c;
  }
  return null;
}

String? _attr(XmlElement e, String local) {
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

String? _attrOf(XmlElement? e, String local) => e == null ? null : _attr(e, local);

bool _onOff(XmlElement? e) {
  if (e == null) return false;
  final v = _attr(e, 'val');
  return v == null || !(v == '0' || v == 'false' || v == 'none' || v == 'off');
}

// ------------------------------------------------------------------ Word (.docx)

Doc parseDocx(Uint8List bytes) {
  final a = openZip(bytes);
  const main = 'word/document.xml';
  final doc = zipXml(a, main);
  if (doc == null) throw const ViewerException('Document Word illisible.');
  final rels = _rels(a, main);
  final blocks = <DocBlock>[];
  final body = doc.findAllElements('body', namespaceUri: '*').firstOrNull ?? doc.rootElement;

  void walk(XmlElement e) {
    for (final c in e.childElements) {
      switch (_local(c)) {
        case 'p':
          _docxParagraph(c, a, rels, blocks);
        case 'tbl':
          blocks.add(
            DocTable([
              for (final tr in c.descendantElements.where((x) => _local(x) == 'tr'))
                [
                  for (final tc in _childrenNamed(tr, 'tc'))
                    tc.descendantElements
                        .where((x) => _local(x) == 'p')
                        .map((p) => p.descendantElements.where((x) => _local(x) == 't').map((t) => t.innerText).join())
                        .join('\n'),
                ],
            ]),
          );
        case 'sdt' || 'sdtContent' || 'customXml':
          walk(c);
      }
    }
  }

  walk(body);
  return Doc(tidyBlocks(blocks));
}

void _docxParagraph(XmlElement p, Archive a, Map<String, String> rels, List<DocBlock> out) {
  final pPr = _child(p, 'pPr');
  final style = pPr == null ? null : _attrOf(_child(pPr, 'pStyle'), 'val');
  int? level;
  if (style != null) {
    final m = RegExp(r'^(heading|titre|berschrift|título|titolo|kop)\s*(\d)?', caseSensitive: false).firstMatch(style);
    if (m != null) level = int.tryParse(m[2] ?? '') ?? 1;
    if (RegExp(r'^(title|titre)$', caseSensitive: false).hasMatch(style)) level = 1;
    if (RegExp(r'^subtitle|sous-titre', caseSensitive: false).hasMatch(style)) level = 3;
  }
  final bullet = pPr != null && _child(pPr, 'numPr') != null;
  final spans = <DocSpan>[];
  final images = <DocImage>[];

  void runs(XmlElement e) {
    for (final c in e.childElements) {
      switch (_local(c)) {
        case 'r':
          final rPr = _child(c, 'rPr');
          final b = rPr != null && _onOff(_child(rPr, 'b'));
          final i = rPr != null && _onOff(_child(rPr, 'i'));
          final u = rPr != null && _onOff(_child(rPr, 'u'));
          final sb = StringBuffer();
          for (final x in c.childElements) {
            switch (_local(x)) {
              case 't':
                sb.write(x.innerText);
              case 'tab':
                sb.write('\t');
              case 'br' || 'cr':
                sb.write('\n');
              case 'drawing' || 'pict' || 'object':
                for (final blip in x.descendantElements.where((d) => _local(d) == 'blip' || _local(d) == 'imagedata')) {
                  final id = _attr(blip, 'embed') ?? _attr(blip, 'id');
                  final path = id == null ? null : rels[id];
                  final img = path == null ? null : zipBytes(a, path);
                  if (img != null) images.add(DocImage(img, svg: path!.endsWith('.svg')));
                }
            }
          }
          if (sb.isNotEmpty) spans.add(DocSpan(sb.toString(), bold: b, italic: i, underline: u));
        case 'pPr' || 'del' || 'moveFrom':
          break;
        default:
          runs(c); // liens, insertions, champs…
      }
    }
  }

  runs(p);
  final text = spans.map((s) => s.text).join();
  if (level != null && text.trim().isNotEmpty) {
    out.add(DocHeading(text.trim(), level: level.clamp(1, 6)));
  } else if (text.trim().isNotEmpty) {
    out.add(DocPara(spans, bullet: bullet));
  }
  out.addAll(images);
}

// ------------------------------------------------------------------ OpenDocument

class _OdfStyles {
  _OdfStyles(XmlDocument? content, XmlDocument? styles) {
    for (final d in [styles, content]) {
      if (d == null) continue;
      for (final s in d.descendantElements.where((e) => _local(e) == 'style')) {
        final name = _attr(s, 'name');
        final tp = _child(s, 'text-properties');
        if (name == null || tp == null) continue;
        if (_attr(tp, 'font-weight') == 'bold' || (int.tryParse(_attr(tp, 'font-weight') ?? '') ?? 0) >= 600) bold.add(name);
        if (_attr(tp, 'font-style') == 'italic') italic.add(name);
        final ul = _attr(tp, 'text-underline-style');
        if (ul != null && ul != 'none') under.add(name);
      }
    }
  }
  final bold = <String>{}, italic = <String>{}, under = <String>{};
}

List<DocSpan> _odfSpans(
  XmlElement e,
  _OdfStyles st,
  Archive a,
  List<DocImage> images, {
  bool b = false,
  bool i = false,
  bool u = false,
}) {
  final out = <DocSpan>[];
  for (final n in e.children) {
    if (n is XmlText) {
      final t = n.value.replaceAll(RegExp(r'[\r\n\t ]+'), ' ');
      if (t.isNotEmpty) out.add(DocSpan(t, bold: b, italic: i, underline: u));
    } else if (n is XmlElement) {
      switch (_local(n)) {
        case 's':
          out.add(DocSpan(' ' * (int.tryParse(_attr(n, 'c') ?? '1') ?? 1)));
        case 'tab':
          out.add(const DocSpan('\t'));
        case 'line-break':
          out.add(const DocSpan('\n'));
        case 'note' || 'annotation':
          break;
        case 'frame':
          for (final img in n.descendantElements.where((x) => _local(x) == 'image')) {
            final href = _attr(img, 'href');
            final bytes = href == null ? null : zipBytes(a, href);
            if (bytes != null) images.add(DocImage(bytes, svg: href!.endsWith('.svg')));
          }
          for (final tb in n.descendantElements.where((x) => _local(x) == 'p')) {
            out.addAll(_odfSpans(tb, st, a, images, b: b, i: i, u: u));
          }
        default:
          final s = _attr(n, 'style-name');
          out.addAll(
            _odfSpans(n, st, a, images, b: b || st.bold.contains(s), i: i || st.italic.contains(s), u: u || st.under.contains(s)),
          );
      }
    }
  }
  return out;
}

void _odfBlocks(XmlElement parent, _OdfStyles st, Archive a, List<DocBlock> out, {int list = 0}) {
  for (final c in parent.childElements) {
    switch (_local(c)) {
      case 'h':
        final images = <DocImage>[];
        final t = _odfSpans(c, st, a, images).map((s) => s.text).join().trim();
        if (t.isNotEmpty) out.add(DocHeading(t, level: (int.tryParse(_attr(c, 'outline-level') ?? '1') ?? 1).clamp(1, 6)));
        out.addAll(images);
      case 'p':
        final images = <DocImage>[];
        final s = _attr(c, 'style-name');
        final spans = _odfSpans(c, st, a, images, b: st.bold.contains(s), i: st.italic.contains(s), u: st.under.contains(s));
        if (spans.map((x) => x.text).join().trim().isNotEmpty) {
          out.add(DocPara(spans, bullet: list > 0, indent: list > 1 ? list - 1 : 0));
        }
        out.addAll(images);
      case 'list':
        for (final item in c.childElements) {
          _odfBlocks(item, st, a, out, list: list + 1);
        }
      case 'table':
        out.add(DocTable(_odfTableRows(c, maxRows: 2000, maxCols: 60)));
      case 'section' || 'list-item' || 'list-header' || 'index-body' || 'table-of-content' || 'text-box' || 'frame':
        _odfBlocks(c, st, a, out, list: list);
    }
  }
}

List<List<String>> _odfTableRows(XmlElement table, {required int maxRows, required int maxCols}) {
  final rows = <List<String>>[];
  for (final r in table.descendantElements.where((e) => _local(e) == 'table-row')) {
    if (rows.length >= maxRows) break;
    final row = <String>[];
    for (final cell in r.childElements.where((e) => _local(e) == 'table-cell' || _local(e) == 'covered-table-cell')) {
      final rep = (int.tryParse(_attr(cell, 'number-columns-repeated') ?? '1') ?? 1).clamp(1, maxCols);
      final text = cell.childElements.where((e) => _local(e) == 'p').map((p) => p.innerText).join('\n');
      for (var k = 0; k < rep && row.length < maxCols; k++) {
        row.add(text);
      }
    }
    final rep = (int.tryParse(_attr(r, 'number-rows-repeated') ?? '1') ?? 1).clamp(1, 50);
    for (var k = 0; k < rep && rows.length < maxRows; k++) {
      rows.add(row);
    }
  }
  return _trimGrid(rows);
}

/// Retire les colonnes et lignes vides en fin de grille.
List<List<String>> _trimGrid(List<List<String>> rows) {
  var lastRow = rows.length - 1;
  while (lastRow >= 0 && rows[lastRow].every((c) => c.trim().isEmpty)) {
    lastRow--;
  }
  final kept = rows.sublist(0, lastRow + 1);
  var width = 0;
  for (final r in kept) {
    for (var i = r.length - 1; i >= 0; i--) {
      if (r[i].trim().isNotEmpty) {
        if (i + 1 > width) width = i + 1;
        break;
      }
    }
  }
  return [
    for (final r in kept) [for (var i = 0; i < width; i++) i < r.length ? r[i] : ''],
  ];
}

Doc parseOdt(Uint8List bytes) {
  final a = openZip(bytes);
  final content = zipXml(a, 'content.xml');
  if (content == null) throw const ViewerException('Document OpenDocument illisible.');
  final st = _OdfStyles(content, zipXml(a, 'styles.xml'));
  final out = <DocBlock>[];
  final text = content.descendantElements.where(
    (e) => _local(e) == 'text' && e.parentElement != null && _local(e.parentElement!) == 'body',
  );
  for (final t in text) {
    _odfBlocks(t, st, a, out);
  }
  return Doc(tidyBlocks(out));
}

Doc parseOdp(Uint8List bytes) {
  final a = openZip(bytes);
  final content = zipXml(a, 'content.xml');
  if (content == null) throw const ViewerException('Présentation OpenDocument illisible.');
  final st = _OdfStyles(content, zipXml(a, 'styles.xml'));
  final out = <DocBlock>[];
  var n = 0;
  for (final page in content.descendantElements.where((e) => _local(e) == 'page')) {
    n++;
    out.add(DocRule('Diapositive $n'));
    for (final frame in page.childElements) {
      if (_local(frame) == 'frame' || _local(frame) == 'custom-shape' || _local(frame) == 'g') {
        final images = <DocImage>[];
        for (final img in frame.descendantElements.where((x) => _local(x) == 'image')) {
          final href = _attr(img, 'href');
          final b = href == null ? null : zipBytes(a, href);
          if (b != null) images.add(DocImage(b, svg: href!.endsWith('.svg')));
        }
        final tb = frame.descendantElements.where((x) => _local(x) == 'text-box').firstOrNull;
        if (tb != null) _odfBlocks(tb, st, a, out);
        if (_local(frame) == 'custom-shape') _odfBlocks(frame, st, a, out);
        for (final t in frame.descendantElements.where((x) => _local(x) == 'table')) {
          out.add(DocTable(_odfTableRows(t, maxRows: 200, maxCols: 30)));
        }
        out.addAll(images);
      }
    }
  }
  return Doc(tidyBlocks(out));
}

List<Sheet> parseOds(Uint8List bytes) {
  final a = openZip(bytes);
  final content = zipXml(a, 'content.xml');
  if (content == null) throw const ViewerException('Classeur OpenDocument illisible.');
  return [
    for (final t in content.descendantElements.where((e) => _local(e) == 'table' && _local(e.parentElement!) == 'spreadsheet'))
      Sheet(_attr(t, 'name') ?? 'Feuille', _odfTableRows(t, maxRows: 5000, maxCols: 100)),
  ];
}

// ------------------------------------------------------------------ PowerPoint (.pptx)

Doc parsePptx(Uint8List bytes) {
  final a = openZip(bytes);
  const pres = 'ppt/presentation.xml';
  final presDoc = zipXml(a, pres);
  final presRels = _rels(a, pres);
  var slides = <String>[];
  if (presDoc != null) {
    for (final s in presDoc.descendantElements.where((e) => _local(e) == 'sldId')) {
      final id = _attr(s, 'id') == null
          ? null
          : s.attributes.where((x) => x.name.local == 'id' && x.name.prefix == 'r').firstOrNull?.value;
      final path = id == null ? null : presRels[id];
      if (path != null) slides.add(path);
    }
  }
  if (slides.isEmpty) {
    slides = a.files.map((f) => f.name).where((n) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(n)).toList()
      ..sort((x, y) => _num(x).compareTo(_num(y)));
  }
  if (slides.isEmpty) throw const ViewerException('Présentation PowerPoint illisible.');
  final out = <DocBlock>[];
  for (var i = 0; i < slides.length; i++) {
    final doc = zipXml(a, slides[i]);
    if (doc == null) continue;
    final rels = _rels(a, slides[i]);
    out.add(DocRule('Diapositive ${i + 1}'));
    for (final el in doc.descendantElements) {
      switch (_local(el)) {
        case 'sp':
          final ph = el.descendantElements.where((x) => _local(x) == 'ph').firstOrNull;
          final type = ph == null ? null : _attr(ph, 'type');
          final isTitle = type == 'title' || type == 'ctrTitle';
          final body = _child(el, 'txBody');
          if (body == null) break;
          for (final p in _childrenNamed(body, 'p')) {
            final spans = <DocSpan>[];
            for (final r in p.childElements) {
              if (_local(r) == 'r' || _local(r) == 'fld') {
                final rPr = _child(r, 'rPr');
                final t = _child(r, 't')?.innerText ?? '';
                if (t.isNotEmpty) {
                  spans.add(
                    DocSpan(t, bold: rPr != null && _attr(rPr, 'b') == '1', italic: rPr != null && _attr(rPr, 'i') == '1'),
                  );
                }
              } else if (_local(r) == 'br') {
                spans.add(const DocSpan('\n'));
              }
            }
            final text = spans.map((s) => s.text).join().trim();
            if (text.isEmpty) continue;
            if (isTitle) {
              out.add(DocHeading(text, level: 2));
            } else {
              final lvl = int.tryParse(_attrOf(_child(p, 'pPr'), 'lvl') ?? '0') ?? 0;
              out.add(DocPara(spans, bullet: type == null || type == 'body', indent: lvl));
            }
          }
        case 'pic':
          final blip = el.descendantElements.where((x) => _local(x) == 'blip').firstOrNull;
          final id = blip == null ? null : _attr(blip, 'embed');
          final path = id == null ? null : rels[id];
          final b = path == null ? null : zipBytes(a, path);
          if (b != null) out.add(DocImage(b, svg: path!.endsWith('.svg')));
        case 'tbl':
          out.add(
            DocTable([
              for (final tr in _childrenNamed(el, 'tr'))
                [
                  for (final tc in _childrenNamed(tr, 'tc'))
                    tc.descendantElements.where((x) => _local(x) == 't').map((t) => t.innerText).join(' '),
                ],
            ]),
          );
      }
    }
  }
  return Doc(tidyBlocks(out));
}

int _num(String s) => int.tryParse(RegExp(r'(\d+)\D*$').firstMatch(s)?[1] ?? '') ?? 0;

// ------------------------------------------------------------------ Excel (.xlsx)

List<Sheet> parseXlsx(Uint8List bytes, {int maxRows = 5000, int maxCols = 100}) {
  final a = openZip(bytes);
  const wbPath = 'xl/workbook.xml';
  final wb = zipXml(a, wbPath);
  if (wb == null) throw const ViewerException('Classeur Excel illisible.');
  final rels = _rels(a, wbPath);
  final shared = <String>[];
  final ss = zipXml(a, 'xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in ss.rootElement.childElements.where((e) => _local(e) == 'si')) {
      shared.add(
        si.descendantElements.where((e) => _local(e) == 't' && _local(e.parentElement!) != 'rPh').map((t) => t.innerText).join(),
      );
    }
  }
  final sheets = <Sheet>[];
  for (final s in wb.descendantElements.where((e) => _local(e) == 'sheet')) {
    final rid = s.attributes.where((x) => x.name.local == 'id' && x.name.prefix == 'r').firstOrNull?.value;
    final path = rid == null ? null : rels[rid];
    final doc = path == null ? null : zipXml(a, path);
    if (doc == null) continue;
    final grid = <List<String>>[];
    for (final row in doc.descendantElements.where((e) => _local(e) == 'row')) {
      final r = (int.tryParse(_attr(row, 'r') ?? '') ?? grid.length + 1) - 1;
      if (r >= maxRows) break;
      while (grid.length <= r) {
        grid.add([]);
      }
      final line = grid[r];
      for (final c in _childrenNamed(row, 'c')) {
        final ref = _attr(c, 'r');
        final col = ref == null ? line.length : _colIndex(ref);
        if (col >= maxCols) continue;
        final t = _attr(c, 't');
        String v;
        if (t == 'inlineStr') {
          v = c.descendantElements.where((e) => _local(e) == 't').map((e) => e.innerText).join();
        } else {
          final raw = _child(c, 'v')?.innerText ?? '';
          v = switch (t) {
            's' => (int.tryParse(raw) ?? -1) >= 0 && int.parse(raw) < shared.length ? shared[int.parse(raw)] : '',
            'b' => raw == '1' ? 'VRAI' : 'FAUX',
            _ => _niceNumber(raw),
          };
        }
        while (line.length <= col) {
          line.add('');
        }
        line[col] = v;
      }
    }
    sheets.add(Sheet(_attr(s, 'name') ?? 'Feuille ${sheets.length + 1}', _trimGrid(grid)));
  }
  return sheets;
}

int _colIndex(String ref) {
  var n = 0;
  for (final c in ref.codeUnits) {
    if (c >= 65 && c <= 90) {
      n = n * 26 + (c - 64);
    } else if (c >= 97 && c <= 122) {
      n = n * 26 + (c - 96);
    } else {
      break;
    }
  }
  return n - 1;
}

String _niceNumber(String raw) {
  final d = double.tryParse(raw);
  if (d == null) return raw;
  if (d == d.roundToDouble() && d.abs() < 1e15) return d.toInt().toString();
  var s = d.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s.replaceAll('.', ',');
}

// ------------------------------------------------------------------ iWork (.pages, .numbers, .key)

Doc parseIWork(Uint8List bytes) {
  final a = openZip(bytes);
  for (final p in const ['QuickLook/Preview.jpg', 'preview.jpg', 'QuickLook/Thumbnail.jpg', 'preview-web.jpg', 'Preview.pdf']) {
    final b = zipBytes(a, p);
    if (b != null && !p.endsWith('.pdf')) {
      return Doc([DocImage(b)], note: 'Aperçu enregistré par l’application d’origine.');
    }
  }
  throw const ViewerException('Ce document Apple ne contient pas d’aperçu.');
}

// ------------------------------------------------------------------ RTF

Doc parseRtf(String rtf) {
  final blocks = <DocBlock>[];
  final spans = <DocSpan>[];
  final buf = StringBuffer();
  var bold = false, italic = false, under = false;
  final stack = <(bool, bool, bool, bool)>[];
  var skipGroup = false;
  var ucSkip = 1;
  var pendingSkip = 0;

  void pushText() {
    if (buf.isEmpty) return;
    spans.add(DocSpan(buf.toString(), bold: bold, italic: italic, underline: under));
    buf.clear();
  }

  void para() {
    pushText();
    if (spans.map((s) => s.text).join().trim().isNotEmpty) blocks.add(DocPara(List.of(spans)));
    spans.clear();
  }

  var i = 0;
  while (i < rtf.length) {
    final c = rtf[i];
    if (c == '{') {
      pushText();
      stack.add((bold, italic, under, skipGroup));
      i++;
      continue;
    }
    if (c == '}') {
      pushText();
      if (stack.isNotEmpty) (bold, italic, under, skipGroup) = stack.removeLast();
      i++;
      continue;
    }
    if (c == '\\') {
      i++;
      if (i >= rtf.length) break;
      final n = rtf[i];
      if (n == '\\' || n == '{' || n == '}') {
        if (!skipGroup) buf.write(n);
        i++;
        continue;
      }
      if (n == '*') {
        skipGroup = true;
        i++;
        continue;
      }
      if (n == "'") {
        final hex = i + 2 < rtf.length ? rtf.substring(i + 1, i + 3) : '';
        i += 3;
        if (pendingSkip > 0) {
          pendingSkip--;
          continue;
        }
        final code = int.tryParse(hex, radix: 16);
        if (code != null && !skipGroup) buf.write(_cp1252(code));
        continue;
      }
      if (n == '~') {
        if (!skipGroup) buf.write('\u00A0');
        i++;
        continue;
      }
      if (n == '\n' || n == '\r') {
        if (!skipGroup) para();
        i++;
        continue;
      }
      final m = RegExp(r'([a-zA-Z]+)(-?\d+)? ?').matchAsPrefix(rtf, i);
      if (m == null) {
        i++;
        continue;
      }
      i = m.end;
      final word = m[1]!;
      final arg = m[2] == null ? null : int.parse(m[2]!);
      switch (word) {
        case 'fonttbl' ||
            'colortbl' ||
            'stylesheet' ||
            'info' ||
            'pict' ||
            'header' ||
            'footer' ||
            'listtable' ||
            'listoverridetable' ||
            'rsidtbl' ||
            'xmlnstbl' ||
            'generator' ||
            'themedata' ||
            'datastore' ||
            'latentstyles' ||
            'colorschememapping' ||
            'object' ||
            'fldinst':
          skipGroup = true;
        case 'par' || 'line' || 'sect' || 'page':
          if (!skipGroup) para();
        case 'tab':
          if (!skipGroup) buf.write('\t');
        case 'cell':
          if (!skipGroup) buf.write('\t');
        case 'row':
          if (!skipGroup) para();
        case 'b':
          pushText();
          bold = arg != 0;
        case 'i':
          pushText();
          italic = arg != 0;
        case 'ul':
          pushText();
          under = arg != 0;
        case 'ulnone':
          pushText();
          under = false;
        case 'plain':
          pushText();
          bold = italic = under = false;
        case 'uc':
          ucSkip = arg ?? 1;
        case 'u':
          if (arg != null && !skipGroup) buf.writeCharCode(arg < 0 ? arg + 65536 : arg);
          pendingSkip = ucSkip;
        case 'emdash':
          if (!skipGroup) buf.write('—');
        case 'endash':
          if (!skipGroup) buf.write('–');
        case 'bullet':
          if (!skipGroup) buf.write('•');
        case 'lquote':
          if (!skipGroup) buf.write('‘');
        case 'rquote':
          if (!skipGroup) buf.write('’');
        case 'ldblquote':
          if (!skipGroup) buf.write('“');
        case 'rdblquote':
          if (!skipGroup) buf.write('”');
      }
      continue;
    }
    if (c == '\r' || c == '\n') {
      i++;
      continue;
    }
    if (pendingSkip > 0) {
      pendingSkip--;
      i++;
      continue;
    }
    if (!skipGroup) buf.write(c);
    i++;
  }
  para();
  return Doc(blocks);
}

const _cp1252High = [
  '€',
  '\u0081',
  '‚',
  'ƒ',
  '„',
  '…',
  '†',
  '‡',
  'ˆ',
  '‰',
  'Š',
  '‹',
  'Œ',
  '\u008D',
  'Ž',
  '\u008F',
  '\u0090',
  '‘',
  '’',
  '“',
  '”',
  '•',
  '–',
  '—',
  '˜',
  '™',
  'š',
  '›',
  'œ',
  '\u009D',
  'ž',
  'Ÿ',
];

String _cp1252(int code) => code >= 0x80 && code < 0xA0 ? _cp1252High[code - 0x80] : String.fromCharCode(code);

/// Décode du Windows-1252 (texte « ANSI » des anciens fichiers).
String decodeCp1252(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(_cp1252(b));
  }
  return sb.toString();
}

// ------------------------------------------------------------------ anciens formats binaires (.doc, .xls, .ppt…)

/// Extrait les passages de texte lisibles d'un fichier binaire Office 97-2003.
Doc parseLegacyOffice(Uint8List bytes) {
  final runs = <String>[];
  final seen = <String>{};

  void add(String s) {
    final t = s.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '').replaceAll('\r', '\n').trim();
    if (t.length < 4 || !RegExp(r'[A-Za-zÀ-ÿ]{3}').hasMatch(t)) return;
    if (seen.add(t)) runs.add(t);
  }

  bool printable(int c) => c == 9 || c == 10 || c == 13 || (c >= 32 && c != 127);

  // UTF-16LE.
  final sb = StringBuffer();
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    final c = bytes[i] | (bytes[i + 1] << 8);
    if (printable(c) && c < 0xFFF0 && !(c >= 0xD800 && c < 0xE000)) {
      sb.writeCharCode(c);
    } else {
      if (sb.length >= 8) add(sb.toString());
      sb.clear();
    }
  }
  if (sb.length >= 8) add(sb.toString());
  // Texte 8 bits (Word enregistre souvent ainsi).
  final b8 = <int>[];
  for (final c in bytes) {
    if (printable(c) && c < 0x80 || c >= 0xC0) {
      b8.add(c);
    } else {
      if (b8.length >= 12) add(decodeCp1252(b8));
      b8.clear();
    }
  }
  if (b8.length >= 12) add(decodeCp1252(b8));

  if (runs.isEmpty) throw const ViewerException('Aucun texte lisible dans ce fichier.');
  final blocks = <DocBlock>[
    for (final r in runs.take(4000))
      for (final line in r.split(RegExp(r'\n+')))
        if (line.trim().isNotEmpty) DocPara.text(line.trim()),
  ];
  return Doc(blocks, note: 'Format Office ancien : seul le texte est affiché, sans la mise en page.');
}
