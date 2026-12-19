import 'dart:typed_data';

/// Modèle commun à tous les lecteurs de documents (Word, ODT, PowerPoint,
/// EPUB, HTML, Markdown, RTF…) : une suite de blocs simples que la même vue
/// sait afficher.
sealed class DocBlock {
  const DocBlock();
}

class DocSpan {
  const DocSpan(this.text, {this.bold = false, this.italic = false, this.underline = false, this.mono = false});
  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool mono;
}

class DocHeading extends DocBlock {
  const DocHeading(this.text, {this.level = 1});
  final String text;
  final int level;
}

class DocPara extends DocBlock {
  const DocPara(this.spans, {this.bullet = false, this.quote = false, this.mono = false, this.indent = 0});
  DocPara.text(String t, {this.bullet = false, this.quote = false, this.mono = false, this.indent = 0}) : spans = [DocSpan(t)];
  final List<DocSpan> spans;
  final bool bullet;
  final bool quote;
  final bool mono;
  final int indent;

  String get plain => spans.map((s) => s.text).join();
}

class DocTable extends DocBlock {
  const DocTable(this.rows);
  final List<List<String>> rows;
}

class DocImage extends DocBlock {
  const DocImage(this.bytes, {this.svg = false});
  final Uint8List bytes;
  final bool svg;
}

/// Séparation visible (changement de diapositive, de page…).
class DocRule extends DocBlock {
  const DocRule([this.label]);
  final String? label;
}

class Doc {
  const Doc(this.blocks, {this.title, this.note});
  final List<DocBlock> blocks;
  final String? title;

  /// Avertissement affiché en tête (aperçu partiel, format ancien…).
  final String? note;

  bool get isEmpty => blocks.isEmpty;
}

class Chapter {
  const Chapter(this.title, this.blocks);
  final String title;
  final List<DocBlock> blocks;
}

class Book {
  const Book(this.chapters, {this.title, this.author});
  final String? title;
  final String? author;
  final List<Chapter> chapters;
}

class Sheet {
  const Sheet(this.name, this.rows);
  final String name;
  final List<List<String>> rows;
}

/// Erreur de lecture présentable à l'utilisateur.
class ViewerException implements Exception {
  const ViewerException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Fusionne les paragraphes vides consécutifs et retire ceux de fin.
List<DocBlock> tidyBlocks(List<DocBlock> blocks) {
  final out = <DocBlock>[];
  for (final b in blocks) {
    if (b is DocPara && b.plain.trim().isEmpty) continue;
    if (b is DocHeading && b.text.trim().isEmpty) continue;
    out.add(b);
  }
  return out;
}
