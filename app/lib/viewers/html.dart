import 'dart:typed_data';

import 'model.dart';

/// Résout une image référencée dans le HTML (src d'un <img>) en octets.
typedef ImageResolver = Uint8List? Function(String src);

const _entities = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': '\u00A0',
  'eacute': 'é',
  'egrave': 'è',
  'ecirc': 'ê',
  'euml': 'ë',
  'Eacute': 'É',
  'Egrave': 'È',
  'Ecirc': 'Ê',
  'agrave': 'à',
  'acirc': 'â',
  'auml': 'ä',
  'Agrave': 'À',
  'Acirc': 'Â',
  'aacute': 'á',
  'ccedil': 'ç',
  'Ccedil': 'Ç',
  'icirc': 'î',
  'iuml': 'ï',
  'iacute': 'í',
  'ocirc': 'ô',
  'ouml': 'ö',
  'oacute': 'ó',
  'ugrave': 'ù',
  'ucirc': 'û',
  'uuml': 'ü',
  'uacute': 'ú',
  'ntilde': 'ñ',
  'oelig': 'œ',
  'OElig': 'Œ',
  'aelig': 'æ',
  'szlig': 'ß',
  'laquo': '«',
  'raquo': '»',
  'lsquo': '‘',
  'rsquo': '’',
  'ldquo': '“',
  'rdquo': '”',
  'hellip': '…',
  'mdash': '—',
  'ndash': '–',
  'middot': '·',
  'bull': '•',
  'copy': '©',
  'reg': '®',
  'trade': '™',
  'euro': '€',
  'pound': '£',
  'deg': '°',
  'times': '×',
  'divide': '÷',
  'shy': '',
  'zwnj': '',
  'zwj': '',
  'thinsp': '\u2009',
  'ensp': '\u2002',
  'emsp': '\u2003',
};

final _entityRe = RegExp(r'&(#[xX][0-9a-fA-F]+|#\d+|[a-zA-Z][a-zA-Z0-9]*);');

String decodeEntities(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(_entityRe, (m) {
    final e = m[1]!;
    if (e.startsWith('#')) {
      final code = e[1] == 'x' || e[1] == 'X' ? int.tryParse(e.substring(2), radix: 16) : int.tryParse(e.substring(1));
      if (code == null || code <= 0 || code > 0x10FFFF) return m[0]!;
      return String.fromCharCode(code);
    }
    return _entities[e] ?? m[0]!;
  });
}

final _tokenRe = RegExp(r'<!--[\s\S]*?-->|<!\[CDATA\[([\s\S]*?)\]\]>|<[!?][^>]*>|<[^>]*>|[^<]+');
final _tagNameRe = RegExp(r'^<\s*(/?)\s*([a-zA-Z][a-zA-Z0-9:_-]*)');
final _attrRe = RegExp(r'''([a-zA-Z_][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))''');
final _spaces = RegExp(r'[ \t\r\n\f]+');

Map<String, String> _attrs(String tag) => {
  for (final m in _attrRe.allMatches(tag)) m[1]!.toLowerCase(): decodeEntities(m[2] ?? m[3] ?? m[4] ?? ''),
};

const _blockTags = {
  'p',
  'div',
  'section',
  'article',
  'header',
  'footer',
  'aside',
  'main',
  'nav',
  'figure',
  'figcaption',
  'ul',
  'ol',
  'dl',
  'dt',
  'dd',
  'address',
  'center',
  'body',
  'html',
  'form',
  'fieldset',
  'caption',
};
const _skipTags = {'script', 'style', 'head', 'noscript', 'template', 'object', 'iframe', 'select'};

/// Titre <title> d'une page HTML.
String? htmlTitle(String html) {
  final m = RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(html);
  final t = m == null ? null : decodeEntities(m[1]!.replaceAll(_spaces, ' ').trim());
  return (t == null || t.isEmpty) ? null : t;
}

/// Convertit du HTML (même mal formé) en blocs lisibles : titres, paragraphes
/// avec gras/italique, listes, citations, code, tableaux et images.
List<DocBlock> htmlToBlocks(String html, {ImageResolver? image}) {
  final out = <DocBlock>[];
  final spans = <DocSpan>[];
  var bold = 0, italic = 0, under = 0, mono = 0, pre = 0, quote = 0, listDepth = 0;
  var skip = 0;
  String? skipTag;
  int? heading;
  var bullet = false;

  // Tableau en cours (un seul niveau : les tableaux imbriqués deviennent du texte).
  List<List<String>>? table;
  List<String>? row;
  StringBuffer? cell;
  var tableDepth = 0;

  void flush() {
    if (spans.isEmpty) return;
    // Retire les espaces de début et de fin du paragraphe.
    final text = spans.map((s) => s.text).join();
    if (text.trim().isEmpty) {
      spans.clear();
      return;
    }
    if (heading != null) {
      out.add(DocHeading(text.replaceAll(_spaces, ' ').trim(), level: heading));
    } else {
      final trimmed = <DocSpan>[];
      for (var i = 0; i < spans.length; i++) {
        var t = spans[i].text;
        if (i == 0) t = t.replaceFirst(RegExp(r'^[ \t]+'), '');
        if (i == spans.length - 1) t = t.replaceFirst(RegExp(r'[ \t\n]+$'), '');
        if (t.isEmpty) continue;
        final s = spans[i];
        trimmed.add(DocSpan(t, bold: s.bold, italic: s.italic, underline: s.underline, mono: s.mono));
      }
      out.add(DocPara(trimmed, bullet: bullet, quote: quote > 0, mono: pre > 0, indent: listDepth > 1 ? listDepth - 1 : 0));
    }
    spans.clear();
    bullet = false;
  }

  void addText(String raw) {
    var t = decodeEntities(raw);
    if (pre == 0) t = t.replaceAll(_spaces, ' ');
    if (t.isEmpty) return;
    if (cell != null) {
      cell.write(t);
      return;
    }
    if (spans.isEmpty && pre == 0 && t.trim().isEmpty) return;
    spans.add(DocSpan(t, bold: bold > 0 || heading != null, italic: italic > 0, underline: under > 0, mono: mono > 0 || pre > 0));
  }

  for (final m in _tokenRe.allMatches(html)) {
    final tok = m[0]!;
    if (tok.startsWith('<!--') || tok.startsWith('<!') && m[1] == null || tok.startsWith('<?')) continue;
    if (m[1] != null) {
      if (skip == 0) addText(m[1]!);
      continue;
    }
    if (!tok.startsWith('<')) {
      if (skip == 0) addText(tok);
      continue;
    }
    final nm = _tagNameRe.firstMatch(tok);
    if (nm == null) {
      if (skip == 0) addText(tok);
      continue;
    }
    final closing = nm[1] == '/';
    var name = nm[2]!.toLowerCase();
    final colon = name.indexOf(':');
    if (colon >= 0) name = name.substring(colon + 1);
    final selfClosing = tok.endsWith('/>');

    if (skip > 0) {
      if (name == skipTag) skip += closing ? -1 : (selfClosing ? 0 : 1);
      continue;
    }
    if (!closing && _skipTags.contains(name) && !selfClosing) {
      skip = 1;
      skipTag = name;
      continue;
    }

    switch (name) {
      case 'b' || 'strong':
        bold += closing ? -1 : 1;
      case 'i' || 'em' || 'cite' || 'var':
        italic += closing ? -1 : 1;
      case 'u' || 'ins':
        under += closing ? -1 : 1;
      case 'code' || 'tt' || 'kbd' || 'samp':
        mono += closing ? -1 : 1;
      case 'pre':
        flush();
        pre += closing ? -1 : 1;
      case 'blockquote':
        flush();
        quote += closing ? -1 : 1;
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        flush();
        heading = closing ? null : int.parse(name.substring(1));
      case 'ul' || 'ol':
        flush();
        listDepth += closing ? -1 : 1;
      case 'li':
        flush();
        if (!closing) bullet = true;
      case 'br':
        if (cell != null) {
          cell.write('\n');
        } else {
          spans.add(const DocSpan('\n'));
        }
      case 'hr':
        flush();
        out.add(const DocRule());
      case 'table':
        if (closing) {
          tableDepth--;
          if (tableDepth == 0 && table != null) {
            if (row != null && row.isNotEmpty) table.add(row);
            if (table.isNotEmpty) out.add(DocTable(table));
            table = null;
            row = null;
            cell = null;
          }
        } else {
          tableDepth++;
          if (tableDepth == 1) {
            flush();
            table = [];
          }
        }
      case 'tr' when tableDepth == 1:
        if (closing) {
          if (row != null) table!.add(row);
          row = null;
        } else {
          if (row != null) table!.add(row);
          row = [];
        }
      case 'td' || 'th' when tableDepth == 1:
        if (closing) {
          if (cell != null) (row ??= []).add(cell.toString().replaceAll(RegExp(r' *\n *'), '\n').trim());
          cell = null;
        } else {
          if (cell != null) (row ??= []).add(cell.toString().trim());
          cell = StringBuffer();
        }
      case 'img' || 'image':
        if (closing) break;
        final a = _attrs(tok);
        final src = a['src'] ?? a['href'] ?? a['xlink:href'] ?? a['recindex'];
        final bytes = src == null || image == null ? null : image(src);
        if (bytes != null) {
          flush();
          out.add(DocImage(bytes, svg: src!.toLowerCase().endsWith('.svg')));
        } else if (a['alt'] != null && a['alt']!.trim().isNotEmpty) {
          addText('[${a['alt']}]');
        }
      default:
        if (_blockTags.contains(name) || name == 'pagebreak') {
          flush();
          if (name == 'pagebreak') out.add(const DocRule());
        } else if (name == 'td' || name == 'th') {
          addText(' ');
        }
    }
    if (bold < 0) bold = 0;
    if (italic < 0) italic = 0;
    if (under < 0) under = 0;
    if (mono < 0) mono = 0;
    if (pre < 0) pre = 0;
    if (quote < 0) quote = 0;
    if (listDepth < 0) listDepth = 0;
  }
  flush();
  if (table != null && table.isNotEmpty) out.add(DocTable(table));
  return tidyBlocks(out);
}

/// Texte brut d'un fragment HTML (pour les e-mails, aperçus…).
String htmlToText(String html) => htmlToBlocks(html)
    .map(
      (b) => switch (b) {
        DocHeading(:final text) => text,
        DocPara() => (b.bullet ? '• ' : '') + b.plain,
        DocTable(:final rows) => rows.map((r) => r.join('\t')).join('\n'),
        DocRule() => '—',
        DocImage() => '',
      },
    )
    .where((s) => s.isNotEmpty)
    .join('\n\n');
