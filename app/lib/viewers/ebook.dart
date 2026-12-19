import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'html.dart';
import 'model.dart';
import 'office.dart';

// ------------------------------------------------------------------ EPUB

Book parseEpub(Uint8List bytes) {
  final a = openZip(bytes);
  final container = zipXml(a, 'META-INF/container.xml');
  var opfPath = container?.descendantElements.where((e) => e.name.local == 'rootfile').firstOrNull?.getAttribute('full-path');
  opfPath ??= a.files.map((f) => f.name).where((n) => n.toLowerCase().endsWith('.opf')).firstOrNull;
  final opf = opfPath == null ? null : zipXml(a, opfPath);
  if (opf == null || opfPath == null) throw const ViewerException('Ce livre est illisible.');
  final base = dirOf(opfPath);

  String? meta(String local) {
    final e = opf.descendantElements.where((x) => x.name.local == local).firstOrNull;
    final t = e?.innerText.trim();
    return t == null || t.isEmpty ? null : t;
  }

  final manifest = <String, ({String href, String type, String props})>{};
  for (final item in opf.descendantElements.where((e) => e.name.local == 'item')) {
    final id = item.getAttribute('id');
    final href = item.getAttribute('href');
    if (id == null || href == null) continue;
    manifest[id] = (
      href: joinZipPath(base, Uri.decodeFull(href)),
      type: item.getAttribute('media-type') ?? '',
      props: item.getAttribute('properties') ?? '',
    );
  }
  final spineEl = opf.descendantElements.where((e) => e.name.local == 'spine').firstOrNull;
  final spine = <String>[
    for (final r in spineEl?.childElements.where((e) => e.name.local == 'itemref') ?? const <XmlElement>[])
      if (manifest[r.getAttribute('idref')] != null) manifest[r.getAttribute('idref')]!.href,
  ];
  if (spine.isEmpty) throw const ViewerException('Ce livre ne contient aucun chapitre.');

  // Titres de la table des matières (EPUB 2 : NCX, EPUB 3 : nav).
  final toc = <String, String>{};
  final ncxId = spineEl?.getAttribute('toc');
  final ncx = ncxId != null ? manifest[ncxId] : manifest.values.where((m) => m.type.contains('ncx')).firstOrNull;
  if (ncx != null) {
    final d = zipXml(a, ncx.href);
    for (final np in d?.descendantElements.where((e) => e.name.local == 'navPoint') ?? const <XmlElement>[]) {
      final label = np.childElements.where((e) => e.name.local == 'navLabel').firstOrNull?.innerText.trim();
      final src = np.childElements.where((e) => e.name.local == 'content').firstOrNull?.getAttribute('src');
      if (label == null || label.isEmpty || src == null) continue;
      toc.putIfAbsent(joinZipPath(dirOf(ncx.href), Uri.decodeFull(src.split('#').first)), () => label);
    }
  }
  final nav = manifest.values.where((m) => m.props.split(' ').contains('nav')).firstOrNull;
  if (toc.isEmpty && nav != null) {
    final html = zipText(a, nav.href) ?? '';
    for (final m in RegExp(
      r'''<a[^>]*href\s*=\s*["']([^"'#]*)[^"']*["'][^>]*>([\s\S]*?)</a>''',
      caseSensitive: false,
    ).allMatches(html)) {
      final label = decodeEntities(m[2]!.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll(RegExp(r'\s+'), ' ').trim());
      if (label.isNotEmpty && m[1]!.isNotEmpty) toc.putIfAbsent(joinZipPath(dirOf(nav.href), Uri.decodeFull(m[1]!)), () => label);
    }
  }

  final chapters = <Chapter>[];
  for (final path in spine) {
    final html = zipText(a, path);
    if (html == null) continue;
    final dir = dirOf(path);
    final blocks = htmlToBlocks(
      html,
      image: (src) {
        if (src.startsWith('data:')) return _dataUri(src);
        return zipBytes(a, joinZipPath(dir, Uri.decodeFull(src.split('#').first)));
      },
    );
    if (blocks.isEmpty) continue;
    final heading = blocks.whereType<DocHeading>().firstOrNull?.text;
    chapters.add(Chapter(toc[path] ?? heading ?? htmlTitle(html) ?? 'Chapitre ${chapters.length + 1}', blocks));
  }
  if (chapters.isEmpty) throw const ViewerException('Ce livre ne contient aucun texte lisible.');
  return Book(chapters, title: meta('title'), author: meta('creator'));
}

Uint8List? _dataUri(String src) {
  final i = src.indexOf('base64,');
  if (i < 0) return null;
  try {
    return base64.decode(src.substring(i + 7).replaceAll(RegExp(r'\s'), ''));
  } catch (_) {
    return null;
  }
}

// ------------------------------------------------------------------ FictionBook (.fb2)

const _cp1251 =
    'ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\u0098™љ›њќћџ\u00A0ЎўЈ¤Ґ¦§Ё©Є«¬\u00AD®Ї°±Ііґµ¶·ё№є»јЅѕї'
    'АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюя';

String decodeCp1251(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b < 0x80 ? String.fromCharCode(b) : _cp1251[b - 0x80]);
  }
  return sb.toString();
}

/// Décode un XML en respectant l'encodage déclaré (UTF-8, Windows-1251/1252, Latin-1).
String decodeXmlBytes(Uint8List bytes) {
  final head = latin1.decode(bytes.sublist(0, bytes.length < 200 ? bytes.length : 200), allowInvalid: true).toLowerCase();
  final enc = RegExp(r'''encoding\s*=\s*["']([^"']+)''').firstMatch(head)?[1] ?? 'utf-8';
  if (enc.contains('1251')) return decodeCp1251(bytes);
  if (enc.contains('1252') || enc.contains('8859-1') || enc.contains('latin')) return decodeCp1252(bytes);
  return utf8.decode(bytes, allowMalformed: true);
}

Book parseFb2(Uint8List bytes) {
  XmlDocument doc;
  try {
    doc = XmlDocument.parse(decodeXmlBytes(bytes).replaceFirst(RegExp(r'^\uFEFF'), ''));
  } catch (_) {
    throw const ViewerException('Ce livre est illisible.');
  }
  String local(XmlElement e) => e.name.local;
  final binaries = <String, Uint8List>{};
  for (final b in doc.descendantElements.where((e) => local(e) == 'binary')) {
    final id = b.getAttribute('id');
    if (id == null) continue;
    try {
      binaries[id] = base64.decode(b.innerText.replaceAll(RegExp(r'\s'), ''));
    } catch (_) {}
  }
  final info = doc.descendantElements.where((e) => local(e) == 'title-info').firstOrNull;
  final title = info?.childElements.where((e) => local(e) == 'book-title').firstOrNull?.innerText.trim();
  final authorEl = info?.childElements.where((e) => local(e) == 'author').firstOrNull;
  final author = authorEl == null
      ? null
      : ['first-name', 'middle-name', 'last-name', 'nickname']
            .map((n) => authorEl.childElements.where((e) => local(e) == n).firstOrNull?.innerText.trim() ?? '')
            .where((s) => s.isNotEmpty)
            .join(' ');

  List<DocSpan> spans(XmlElement e, {bool b = false, bool i = false}) => [
    for (final n in e.children)
      if (n is XmlText)
        DocSpan(n.value.replaceAll(RegExp(r'\s+'), ' '), bold: b, italic: i)
      else if (n is XmlElement)
        ...spans(n, b: b || local(n) == 'strong', i: i || local(n) == 'emphasis'),
  ];

  Uint8List? img(XmlElement e) {
    final href = e.attributes.where((x) => x.name.local == 'href').firstOrNull?.value;
    return href == null ? null : binaries[href.replaceFirst('#', '')];
  }

  void blocks(Iterable<XmlElement> children, List<DocBlock> out, int depth, {bool quote = false}) {
    for (final c in children) {
      switch (local(c)) {
        case 'title':
          final t = c.childElements.map((p) => p.innerText.trim()).where((s) => s.isNotEmpty).join(' — ');
          if (t.isNotEmpty) out.add(DocHeading(t, level: depth.clamp(1, 6)));
        case 'subtitle':
          out.add(DocHeading(c.innerText.trim(), level: 4));
        case 'p' || 'v' || 'text-author':
          out.add(DocPara(spans(c, i: local(c) == 'text-author'), quote: quote));
        case 'epigraph' || 'cite':
          blocks(c.childElements, out, depth, quote: true);
        case 'poem' || 'stanza':
          blocks(c.childElements, out, depth, quote: quote);
        case 'image':
          final b = img(c);
          if (b != null) out.add(DocImage(b));
        case 'table':
          out.add(
            DocTable([
              for (final tr in c.childElements.where((x) => local(x) == 'tr'))
                [for (final td in tr.childElements) td.innerText.trim()],
            ]),
          );
        case 'section':
          blocks(c.childElements, out, depth + 1, quote: quote);
      }
    }
  }

  final chapters = <Chapter>[];
  for (final body in doc.descendantElements.where((e) => local(e) == 'body')) {
    final isNotes = body.getAttribute('name') == 'notes';
    final sections = body.childElements.where((e) => local(e) == 'section').toList();
    final intro = <DocBlock>[];
    for (final c in body.childElements.where((e) => local(e) != 'section')) {
      if (local(c) == 'image') {
        final b = img(c);
        if (b != null) intro.add(DocImage(b));
      } else {
        blocks([c], intro, 1);
      }
    }
    if (intro.isNotEmpty) chapters.add(Chapter(isNotes ? 'Notes' : (title ?? 'Début'), tidyBlocks(intro)));
    for (final s in sections) {
      final out = <DocBlock>[];
      blocks(s.childElements, out, 1);
      final t = out.whereType<DocHeading>().firstOrNull?.text;
      if (out.isNotEmpty) chapters.add(Chapter(isNotes ? 'Notes' : (t ?? 'Chapitre ${chapters.length + 1}'), tidyBlocks(out)));
    }
  }
  if (chapters.isEmpty) throw const ViewerException('Ce livre ne contient aucun texte lisible.');
  return Book(chapters, title: title, author: (author?.isEmpty ?? true) ? null : author);
}

// ------------------------------------------------------------------ Mobipocket / Kindle (.mobi, .azw, .azw3, .prc)

int _u16(Uint8List b, int o) => o + 2 <= b.length ? (b[o] << 8) | b[o + 1] : 0;
int _u32(Uint8List b, int o) => o + 4 <= b.length ? (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3] : 0;

/// Décompression PalmDOC (LZ77 simplifié).
Uint8List palmDocDecompress(Uint8List d) {
  final out = BytesBuilder(copy: false);
  final buf = <int>[];
  var i = 0;
  while (i < d.length) {
    final c = d[i++];
    if (c == 0 || (c >= 9 && c <= 0x7F)) {
      buf.add(c);
    } else if (c >= 1 && c <= 8) {
      for (var k = 0; k < c && i < d.length; k++) {
        buf.add(d[i++]);
      }
    } else if (c >= 0xC0) {
      buf
        ..add(32)
        ..add(c ^ 0x80);
    } else {
      if (i >= d.length) break;
      final m = (c << 8) | d[i++];
      final dist = (m >> 3) & 0x7FF;
      final n = (m & 7) + 3;
      if (dist == 0 || dist > buf.length) continue;
      for (var k = 0; k < n; k++) {
        buf.add(buf[buf.length - dist]);
      }
    }
  }
  out.add(buf);
  return out.takeBytes();
}

int _trailingSize(Uint8List rec, int flags) {
  var size = 0;
  for (var bit = 15; bit >= 1; bit--) {
    if (flags & (1 << bit) == 0) continue;
    final end = rec.length - size;
    if (end <= 0) return size;
    var num = 0;
    final start = end - 4 < 0 ? 0 : end - 4;
    for (var i = start; i < end; i++) {
      if (rec[i] & 0x80 != 0) num = 0;
      num = (num << 7) | (rec[i] & 0x7F);
    }
    size += num;
  }
  if (flags & 1 != 0) {
    final at = rec.length - size - 1;
    if (at >= 0) size += (rec[at] & 3) + 1;
  }
  return size;
}

Book parseMobi(Uint8List b) {
  if (b.length < 78 + 8) throw const ViewerException('Livre Kindle illisible.');
  final n = _u16(b, 76);
  final offsets = [for (var i = 0; i < n; i++) _u32(b, 78 + i * 8)];
  if (offsets.isEmpty) throw const ViewerException('Livre Kindle illisible.');
  Uint8List rec(int i) {
    if (i < 0 || i >= n) return Uint8List(0);
    final s = offsets[i];
    final e = i + 1 < n ? offsets[i + 1] : b.length;
    if (s >= b.length || e > b.length || e < s) return Uint8List(0);
    return Uint8List.sublistView(b, s, e);
  }

  final r0 = rec(0);
  final compression = _u16(r0, 0);
  final textRecords = _u16(r0, 8);
  final encryption = _u16(r0, 12);
  if (encryption != 0) throw const ViewerException('Ce livre est protégé (DRM) : il ne peut pas être lu ici.');
  if (compression == 17480) throw const ViewerException('Compression Kindle « HUFF/CDIC » non prise en charge.');
  var encoding = 1252, extraFlags = 0, firstImage = -1;
  String? title;
  final hasMobi = r0.length > 20 && String.fromCharCodes(r0.sublist(16, 20)) == 'MOBI';
  if (hasMobi) {
    final hl = _u32(r0, 20);
    encoding = _u32(r0, 28);
    final nameOff = _u32(r0, 84), nameLen = _u32(r0, 88);
    if (nameOff + nameLen <= r0.length && nameLen > 0) {
      final raw = r0.sublist(nameOff, nameOff + nameLen);
      title = encoding == 65001 ? utf8.decode(raw, allowMalformed: true) : decodeCp1252(raw);
    }
    firstImage = _u32(r0, 16 + 0x5C);
    if (hl >= 0xE4) extraFlags = _u16(r0, 16 + 0xE2);
  }
  final text = BytesBuilder(copy: false);
  for (var i = 1; i <= textRecords && i < n; i++) {
    var r = rec(i);
    final trail = _trailingSize(r, extraFlags);
    if (trail > 0 && trail <= r.length) r = Uint8List.sublistView(r, 0, r.length - trail);
    text.add(compression == 2 ? palmDocDecompress(r) : r);
  }
  final raw = text.takeBytes();
  final html = encoding == 65001 ? utf8.decode(raw, allowMalformed: true) : decodeCp1252(raw);

  Uint8List? image(String src) {
    final idx = int.tryParse(src);
    if (idx == null || firstImage < 0 || firstImage >= n) return null;
    final r = rec(firstImage + idx - 1);
    return r.isEmpty ? null : r;
  }

  // Les « recindex » des images sont des attributs : on les transforme en src.
  final normalized = html.replaceAllMapped(
    RegExp(r'''<img([^>]*?)recindex\s*=\s*["']?0*(\d+)["']?''', caseSensitive: false),
    (m) => '<img src="${m[2]}" ${m[1]}',
  );
  final parts = normalized.split(RegExp(r'<mbp:pagebreak[^>]*>', caseSensitive: false));
  final chapters = <Chapter>[];
  for (final p in parts) {
    final blocks = htmlToBlocks(p, image: image);
    if (blocks.isEmpty) continue;
    chapters.add(Chapter(blocks.whereType<DocHeading>().firstOrNull?.text ?? 'Partie ${chapters.length + 1}', blocks));
  }
  if (chapters.isEmpty) throw const ViewerException('Ce livre ne contient aucun texte lisible.');
  return Book(chapters, title: title);
}
