import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'html.dart';
import 'model.dart';
import 'office.dart';

// ------------------------------------------------------------------ texte

/// Décode du texte en devinant l'encodage : BOM UTF-8/UTF-16, UTF-8, sinon Windows-1252.
String decodeText(Uint8List b) {
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    return utf8.decode(Uint8List.sublistView(b, 3), allowMalformed: true);
  }
  if (b.length >= 2 && (b[0] == 0xFF && b[1] == 0xFE || b[0] == 0xFE && b[1] == 0xFF)) {
    final le = b[0] == 0xFF;
    final codes = <int>[for (var i = 2; i + 1 < b.length; i += 2) le ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1]];
    return String.fromCharCodes(codes);
  }
  try {
    return utf8.decode(b);
  } on FormatException {
    // Un caractère UTF-8 coupé en fin d'aperçu ne doit pas faire basculer l'encodage.
    for (var k = 1; k <= 3 && k < b.length; k++) {
      final lead = b[b.length - k];
      if (lead >= 0x80 && lead < 0xC0) continue; // octet de continuation : on remonte
      if (lead < 0xC0) break;
      final need = lead >= 0xF0 ? 4 : (lead >= 0xE0 ? 3 : 2);
      if (need <= k) break;
      try {
        return utf8.decode(Uint8List.sublistView(b, 0, b.length - k));
      } on FormatException {
        break;
      }
    }
    return decodeCp1252(b);
  }
}

/// Vrai si les octets ressemblent à du texte (pas d'octet nul, peu de caractères de contrôle).
bool looksLikeText(Uint8List b) {
  if (b.isEmpty) return true;
  var ctrl = 0;
  for (final c in b) {
    if (c == 0) return false;
    if (c < 9 || (c > 13 && c < 32)) ctrl++;
  }
  return ctrl * 100 < b.length * 2;
}

// ------------------------------------------------------------------ reconnaissance par le contenu

/// Devine l'extension d'un fichier à partir de ses premiers octets, quand son
/// nom ne dit rien (ou ment).
String? sniffExtension(Uint8List h, {Uint8List? zipNames}) {
  bool at(int o, List<int> sig) {
    if (h.length < o + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (h[o + i] != sig[i]) return false;
    }
    return true;
  }

  String ascii(int o, int n) => h.length < o + n ? '' : String.fromCharCodes(h.sublist(o, o + n));

  if (at(0, [0x25, 0x50, 0x44, 0x46])) return 'pdf';
  if (at(0, [0x89, 0x50, 0x4E, 0x47])) return 'png';
  if (at(0, [0xFF, 0xD8, 0xFF])) return 'jpg';
  if (ascii(0, 4) == 'GIF8') return 'gif';
  if (ascii(0, 4) == 'RIFF' && ascii(8, 4) == 'WEBP') return 'webp';
  if (ascii(0, 4) == 'RIFF' && ascii(8, 4) == 'WAVE') return 'wav';
  if (ascii(0, 4) == 'RIFF' && ascii(8, 4) == 'AVI ') return 'avi';
  if (ascii(0, 2) == 'BM') return 'bmp';
  if (ascii(4, 4) == 'ftyp') {
    final brand = ascii(8, 4);
    if (brand.startsWith('heic') || brand.startsWith('heix') || brand.startsWith('mif1')) return 'heic';
    if (brand.startsWith('avif')) return 'avif';
    if (brand.startsWith('M4A')) return 'm4a';
    if (brand.startsWith('qt')) return 'mov';
    return 'mp4';
  }
  if (at(0, [0x1A, 0x45, 0xDF, 0xA3])) return 'mkv';
  if (ascii(0, 3) == 'ID3' || at(0, [0xFF, 0xFB]) || at(0, [0xFF, 0xF3]) || at(0, [0xFF, 0xF2])) return 'mp3';
  if (ascii(0, 4) == 'OggS') return 'ogg';
  if (ascii(0, 4) == 'fLaC') return 'flac';
  if (ascii(0, 6) == '#!AMR\n') return 'amr';
  if (ascii(0, 4) == 'MThd') return 'mid';
  if (at(0, [0x1F, 0x8B])) return 'gz';
  if (ascii(0, 3) == 'BZh') return 'bz2';
  if (at(0, [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) return 'xz';
  if (at(0, [0x28, 0xB5, 0x2F, 0xFD])) return 'zst';
  if (ascii(0, 6) == '7z\xBC\xAF\x27\x1C') return '7z';
  if (ascii(0, 4) == 'Rar!') return 'rar';
  if (ascii(257, 5) == 'ustar') return 'tar';
  if (at(0, [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])) return 'doc';
  if (ascii(0, 5) == '{\\rtf') return 'rtf';
  if (ascii(60, 8) == 'BOOKMOBI') return 'mobi';
  if (at(0, [0x00, 0x01, 0x00, 0x00]) || ascii(0, 4) == 'OTTO' || ascii(0, 4) == 'true') return 'ttf';
  if (ascii(0, 4) == 'wOFF') return 'woff';
  if (ascii(0, 4) == 'PK\x03\x04') {
    final names = zipNames == null ? '' : latin1.decode(zipNames, allowInvalid: true);
    if (ascii(30, 8) == 'mimetype') {
      final mt = ascii(38, 60);
      if (mt.contains('epub')) return 'epub';
      if (mt.contains('opendocument.text')) return 'odt';
      if (mt.contains('opendocument.spreadsheet')) return 'ods';
      if (mt.contains('opendocument.presentation')) return 'odp';
    }
    if (names.contains('META-INF/container.xml') && !names.contains('content.xml')) return 'epub';
    if (names.contains('word/')) return 'docx';
    if (names.contains('xl/')) return 'xlsx';
    if (names.contains('ppt/')) return 'pptx';
    if (names.contains('AndroidManifest.xml')) return 'apk';
    return 'zip';
  }
  if (looksLikeText(h)) {
    final t = decodeText(h).trimLeft();
    final low = t.toLowerCase();
    if (low.startsWith('begin:vcard')) return 'vcf';
    if (low.startsWith('begin:vcalendar')) return 'ics';
    if (low.startsWith('<!doctype html') || low.startsWith('<html')) return 'html';
    if (low.startsWith('<svg') || (low.startsWith('<?xml') && low.contains('<svg'))) return 'svg';
    if (low.startsWith('<?xml') && low.contains('<fictionbook')) return 'fb2';
    if (low.startsWith('<?xml') || low.startsWith('<')) return 'xml';
    if (t.startsWith('{') || t.startsWith('[')) return 'json';
    if (RegExp(r'^\d+\s*\r?\n\d\d:\d\d:\d\d[,.]\d+ --> ').hasMatch(t)) return 'srt';
    if (t.startsWith('WEBVTT')) return 'vtt';
    if (RegExp(r'^(from|received|return-path|message-id|mime-version|date|subject):', caseSensitive: false).hasMatch(t)) {
      return 'eml';
    }
    return 'txt';
  }
  return null;
}

/// Extension effective d'un fichier : celle du nom si elle est connue, sinon devinée.
Future<String> effectiveExtension(File f, String ext, bool known) async {
  if (known && ext.isNotEmpty) return ext;
  try {
    final raf = await f.open();
    try {
      final head = await raf.read(4096);
      Uint8List? names;
      if (head.length > 4 && head[0] == 0x50 && head[1] == 0x4B) {
        final len = await f.length();
        // Les noms des entrées d'un zip se trouvent dans le répertoire central, en fin de fichier.
        final start = len > 65536 ? len - 65536 : 0;
        await raf.setPosition(start);
        names = Uint8List.fromList([...head, ...await raf.read(65536)]);
      }
      return sniffExtension(head, zipNames: names) ?? ext;
    } finally {
      await raf.close();
    }
  } catch (_) {
    return ext;
  }
}

// ------------------------------------------------------------------ agenda (.ics)

class CalEvent {
  const CalEvent({required this.summary, this.start, this.end, this.allDay = false, this.location, this.description});
  final String summary;
  final DateTime? start;
  final DateTime? end;
  final bool allDay;
  final String? location;
  final String? description;
}

List<String> _unfold(String text) {
  final lines = <String>[];
  for (final l in const LineSplitter().convert(text)) {
    if ((l.startsWith(' ') || l.startsWith('\t')) && lines.isNotEmpty) {
      lines[lines.length - 1] += l.substring(1);
    } else {
      lines.add(l);
    }
  }
  return lines;
}

String _icsUnescape(String s) =>
    s.replaceAll(r'\n', '\n').replaceAll(r'\N', '\n').replaceAll(r'\,', ',').replaceAll(r'\;', ';').replaceAll(r'\\', r'\');

(DateTime?, bool) _icsDate(String v) {
  final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?').firstMatch(v.trim());
  if (m == null) return (null, false);
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  if (m[4] == null) return (DateTime(y, mo, d), true);
  final h = int.parse(m[4]!), mi = int.parse(m[5]!), s = int.parse(m[6] ?? '0');
  return (m[7] != null ? DateTime.utc(y, mo, d, h, mi, s).toLocal() : DateTime(y, mo, d, h, mi, s), false);
}

List<CalEvent> parseIcs(String text) {
  final events = <CalEvent>[];
  Map<String, String>? cur;
  for (final line in _unfold(text)) {
    final up = line.toUpperCase();
    if (up == 'BEGIN:VEVENT') {
      cur = {};
    } else if (up == 'END:VEVENT') {
      if (cur != null) {
        final (start, allDay) = _icsDate(cur['DTSTART'] ?? '');
        final (end, _) = _icsDate(cur['DTEND'] ?? '');
        events.add(
          CalEvent(
            summary: _icsUnescape(cur['SUMMARY'] ?? 'Sans titre'),
            start: start,
            end: end,
            allDay: allDay,
            location: cur['LOCATION'] == null ? null : _icsUnescape(cur['LOCATION']!),
            description: cur['DESCRIPTION'] == null ? null : _icsUnescape(cur['DESCRIPTION']!),
          ),
        );
      }
      cur = null;
    } else if (cur != null) {
      final i = line.indexOf(':');
      if (i > 0) cur.putIfAbsent(line.substring(0, i).split(';').first.toUpperCase(), () => line.substring(i + 1));
    }
  }
  events.sort((a, b) => (a.start ?? DateTime(9999)).compareTo(b.start ?? DateTime(9999)));
  return events;
}

// ------------------------------------------------------------------ e-mail (.eml)

class MailAttachment {
  const MailAttachment(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

class Mail {
  const Mail({required this.headers, required this.body, required this.attachments, this.html = false});
  final Map<String, String> headers;
  final String body;
  final bool html;
  final List<MailAttachment> attachments;
  String get subject => headers['subject'] ?? '(sans objet)';
}

/// Décode les mots encodés RFC 2047 (=?utf-8?B?…?=).
String decodeMimeWords(String s) => s.replaceAllMapped(RegExp(r'=\?([^?]+)\?([bBqQ])\?([^?]*)\?=(\s+(?==\?))?'), (m) {
  final charset = m[1]!.toLowerCase();
  List<int> bytes;
  try {
    bytes = m[2]!.toLowerCase() == 'b' ? base64.decode(_padB64(m[3]!)) : _qp(m[3]!.replaceAll('_', ' '));
  } catch (_) {
    return m[0]!;
  }
  return _charset(bytes, charset);
});

String _padB64(String s) {
  final t = s.replaceAll(RegExp(r'[^A-Za-z0-9+/]'), '');
  return t.padRight((t.length + 3) ~/ 4 * 4, '=');
}

String _charset(List<int> bytes, String cs) {
  cs = cs.toLowerCase();
  if (cs.contains('utf-8') || cs.contains('utf8')) return utf8.decode(bytes, allowMalformed: true);
  if (cs.contains('1251') || cs.contains('koi8')) return utf8.decode(bytes, allowMalformed: true);
  return decodeCp1252(bytes);
}

List<int> _qp(String s) {
  final out = <int>[];
  final src = s.replaceAll(RegExp(r'=\r?\n'), '');
  for (var i = 0; i < src.length; i++) {
    final c = src[i];
    if (c == '=' && i + 2 < src.length) {
      final v = int.tryParse(src.substring(i + 1, i + 3), radix: 16);
      if (v != null) {
        out.add(v);
        i += 2;
        continue;
      }
    }
    out.addAll(utf8.encode(c));
  }
  return out;
}

(Map<String, String>, String) _splitHeaders(String raw) {
  final idx = raw.indexOf(RegExp(r'\r?\n\r?\n'));
  final head = idx < 0 ? raw : raw.substring(0, idx);
  final body = idx < 0 ? '' : raw.substring(idx).replaceFirst(RegExp(r'^\r?\n\r?\n'), '');
  final headers = <String, String>{};
  for (final l in _unfold(head)) {
    final i = l.indexOf(':');
    if (i > 0) headers.putIfAbsent(l.substring(0, i).trim().toLowerCase(), () => l.substring(i + 1).trim());
  }
  return (headers, body);
}

String? _param(String header, String name) {
  final m = RegExp('$name\\*?\\s*=\\s*(?:"([^"]*)"|([^;\\s]+))', caseSensitive: false).firstMatch(header);
  final v = m?[1] ?? m?[2];
  if (v == null) return null;
  // RFC 2231 : utf-8''nom%20encod%C3%A9
  final q = v.indexOf("''");
  if (q > 0) return Uri.decodeComponent(v.substring(q + 2));
  return decodeMimeWords(v);
}

Uint8List _decodePart(String body, String? enc) {
  enc = (enc ?? '').toLowerCase();
  if (enc.contains('base64')) {
    try {
      return base64.decode(_padB64(body));
    } catch (_) {
      return Uint8List(0);
    }
  }
  if (enc.contains('quoted-printable')) return Uint8List.fromList(_qp(body));
  return Uint8List.fromList(latin1.encode(body.replaceAll(RegExp(r'[^\x00-\xFF]'), '?')));
}

Mail parseEml(String raw) {
  final (headers, body) = _splitHeaders(raw);
  final h = {for (final e in headers.entries) e.key: decodeMimeWords(e.value)};
  String? plain, html;
  final attachments = <MailAttachment>[];

  void part(Map<String, String> hd, String b, int depth) {
    final ct = (hd['content-type'] ?? 'text/plain').toLowerCase();
    final boundary = _param(hd['content-type'] ?? '', 'boundary');
    if (ct.startsWith('multipart/') && boundary != null && depth < 8) {
      for (final p in b.split('--$boundary').skip(1)) {
        if (p.startsWith('--')) break;
        final (ph, pb) = _splitHeaders(p.replaceFirst(RegExp(r'^\r?\n'), ''));
        part(ph, pb, depth + 1);
      }
      return;
    }
    final disp = hd['content-disposition'] ?? '';
    final name = _param(disp, 'filename') ?? _param(hd['content-type'] ?? '', 'name');
    final bytes = _decodePart(b, hd['content-transfer-encoding']);
    if (name != null || disp.toLowerCase().startsWith('attachment')) {
      attachments.add(MailAttachment(name ?? 'piece-jointe', bytes));
      return;
    }
    final text = _charset(bytes, _param(hd['content-type'] ?? '', 'charset') ?? 'utf-8');
    if (ct.startsWith('text/html')) {
      html ??= text;
    } else if (ct.startsWith('text/')) {
      plain ??= text;
    }
  }

  part(headers, body, 0);
  final useHtml = plain == null && html != null;
  return Mail(
    headers: h,
    body: (plain ?? (html == null ? '' : htmlToText(html!))).trim(),
    html: useHtml,
    attachments: attachments,
  );
}

// ------------------------------------------------------------------ sous-titres (.srt, .vtt)

class Cue {
  const Cue(this.start, this.end, this.text);
  final Duration start;
  final Duration end;
  final String text;
}

Duration _ts(String s) {
  final m = RegExp(r'(?:(\d+):)?(\d{1,2}):(\d{2})[,.](\d{1,3})').firstMatch(s);
  if (m == null) return Duration.zero;
  return Duration(
    hours: int.parse(m[1] ?? '0'),
    minutes: int.parse(m[2]!),
    seconds: int.parse(m[3]!),
    milliseconds: int.parse(m[4]!.padRight(3, '0')),
  );
}

List<Cue> parseSubtitles(String text) {
  final cues = <Cue>[];
  final blocks = text.replaceAll('\r', '').split(RegExp(r'\n\s*\n'));
  for (final b in blocks) {
    final lines = b.split('\n').where((l) => l.trim().isNotEmpty).toList();
    final i = lines.indexWhere((l) => l.contains('-->'));
    if (i < 0) continue;
    final parts = lines[i].split('-->');
    final body = lines.sublist(i + 1).join('\n').replaceAll(RegExp(r'<[^>]+>|\{\\[^}]+\}'), '').trim();
    if (body.isEmpty) continue;
    cues.add(Cue(_ts(parts[0]), _ts(parts[1]), body));
  }
  return cues;
}

// ------------------------------------------------------------------ Markdown

List<DocSpan> _mdInline(String s) {
  final out = <DocSpan>[];
  final re = RegExp(r'(\*\*|__)(.+?)\1|(\*|_)(?!\s)(.+?)(?<!\s)\3|`([^`]+)`|\[([^\]]+)\]\([^)]*\)');
  var last = 0;
  for (final m in re.allMatches(s)) {
    if (m.start > last) out.add(DocSpan(s.substring(last, m.start)));
    if (m[2] != null) {
      out.add(DocSpan(m[2]!, bold: true));
    } else if (m[4] != null) {
      out.add(DocSpan(m[4]!, italic: true));
    } else if (m[5] != null) {
      out.add(DocSpan(m[5]!, mono: true));
    } else if (m[6] != null) {
      out.add(DocSpan(m[6]!, underline: true));
    }
    last = m.end;
  }
  if (last < s.length) out.add(DocSpan(s.substring(last)));
  return out;
}

Doc parseMarkdown(String text) {
  final out = <DocBlock>[];
  final lines = text.replaceAll('\r', '').split('\n');
  final para = <String>[];
  void flush() {
    if (para.isEmpty) return;
    out.add(DocPara(_mdInline(para.join(' '))));
    para.clear();
  }

  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    final t = l.trim();
    if (t.startsWith('```') || t.startsWith('~~~')) {
      flush();
      final code = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith(t.substring(0, 3))) {
        code.add(lines[i]);
        i++;
      }
      out.add(DocPara.text(code.join('\n'), mono: true));
      continue;
    }
    final h = RegExp(r'^(#{1,6})\s+(.*?)\s*#*$').firstMatch(t);
    if (h != null) {
      flush();
      out.add(DocHeading(h[2]!, level: h[1]!.length));
    } else if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(t)) {
      flush();
      out.add(const DocRule());
    } else if (RegExp(r'^([-*+]|\d+[.)])\s+').hasMatch(t)) {
      flush();
      final indent = (l.length - l.trimLeft().length) ~/ 2;
      out.add(DocPara(_mdInline(t.replaceFirst(RegExp(r'^([-*+]|\d+[.)])\s+'), '')), bullet: true, indent: indent));
    } else if (t.startsWith('>')) {
      flush();
      out.add(DocPara(_mdInline(t.replaceFirst(RegExp(r'^>\s?'), '')), quote: true));
    } else if (t.startsWith('|') && t.endsWith('|')) {
      flush();
      final rows = <List<String>>[];
      while (i < lines.length && lines[i].trim().startsWith('|')) {
        final cells = lines[i].trim().replaceAll(RegExp(r'^\||\|$'), '').split('|').map((c) => c.trim()).toList();
        if (!cells.every((c) => RegExp(r'^:?-+:?$').hasMatch(c))) rows.add(cells);
        i++;
      }
      i--;
      out.add(DocTable(rows));
    } else if (t.isEmpty) {
      flush();
    } else if (i + 1 < lines.length && RegExp(r'^(=+|-+)\s*$').hasMatch(lines[i + 1].trim()) && para.isEmpty) {
      out.add(DocHeading(t, level: lines[i + 1].trim().startsWith('=') ? 1 : 2));
      i++;
    } else {
      para.add(t);
    }
  }
  flush();
  return Doc(out);
}

// ------------------------------------------------------------------ polices

/// Nom complet d'une police TrueType/OpenType (table « name »).
String? fontFullName(Uint8List b) {
  int u16(int o) => o + 2 <= b.length ? (b[o] << 8) | b[o + 1] : 0;
  int u32(int o) => o + 4 <= b.length ? (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3] : 0;
  final numTables = u16(4);
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + i * 16;
    if (String.fromCharCodes(b.sublist(rec, rec + 4 <= b.length ? rec + 4 : b.length)) != 'name') continue;
    final off = u32(rec + 8);
    final count = u16(off + 2), strings = off + u16(off + 4);
    String? best;
    for (var k = 0; k < count; k++) {
      final r = off + 6 + k * 12;
      final platform = u16(r), nameId = u16(r + 6), len = u16(r + 8), sOff = u16(r + 10);
      if (nameId != 4 && nameId != 1) continue;
      final s = strings + sOff;
      if (s + len > b.length) continue;
      final raw = b.sublist(s, s + len);
      final str = platform == 3 || platform == 0
          ? String.fromCharCodes([for (var j = 0; j + 1 < raw.length; j += 2) (raw[j] << 8) | raw[j + 1]])
          : latin1.decode(raw);
      if (nameId == 4) return str;
      best ??= str;
    }
    return best;
  }
  return null;
}
