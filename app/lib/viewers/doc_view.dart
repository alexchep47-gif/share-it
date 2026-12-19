import 'dart:typed_data';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/common.dart';
import 'model.dart';
import 'viewer_common.dart';

/// Taille du texte des lecteurs, partagée et mémorisée.
class ReadingScale {
  static const _key = 'reading_scale';
  static final ValueNotifier<double> value = ValueNotifier(1.0);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      value.value = p.getDouble(_key) ?? 1.0;
    } catch (_) {}
  }

  static Future<void> set(double v) async {
    value.value = v.clamp(0.8, 2.0);
    try {
      (await SharedPreferences.getInstance()).setDouble(_key, value.value);
    } catch (_) {}
  }
}

/// Boutons « A- / A+ ».
class ScaleButtons extends StatelessWidget {
  const ScaleButtons({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: ReadingScale.value,
    builder: (context, s, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Texte plus petit',
          onPressed: s <= 0.8 ? null : () => ReadingScale.set(s - 0.1),
          icon: const Icon(Icons.text_decrease_rounded),
        ),
        IconButton(
          tooltip: 'Texte plus grand',
          onPressed: s >= 2.0 ? null : () => ReadingScale.set(s + 0.1),
          icon: const Icon(Icons.text_increase_rounded),
        ),
      ],
    ),
  );
}

/// Image zoomable en plein écran.
class ZoomImageScreen extends StatelessWidget {
  const ZoomImageScreen({super.key, required this.bytes, this.svg = false});
  final Uint8List bytes;
  final bool svg;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
    body: InteractiveViewer(maxScale: 8, child: Center(child: svg ? SvgPicture.memory(bytes) : Image.memory(bytes))),
  );
}

Widget docImage(BuildContext context, DocImage b) => GestureDetector(
  onTap: () => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ZoomImageScreen(bytes: b.bytes, svg: b.svg),
    ),
  ),
  child: ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: b.svg
        ? SvgPicture.memory(b.bytes, fit: BoxFit.contain)
        : Image.memory(b.bytes, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink()),
  ),
);

/// Affiche un bloc de document.
class DocBlockView extends StatelessWidget {
  const DocBlockView(this.block, {super.key, required this.scale});
  final DocBlock block;
  final double scale;

  TextSpan _spans(List<DocSpan> spans, TextStyle base, ColorScheme cs) => TextSpan(
    style: base,
    children: [
      for (final s in spans)
        TextSpan(
          text: s.text,
          style: TextStyle(
            fontWeight: s.bold ? FontWeight.w700 : null,
            fontStyle: s.italic ? FontStyle.italic : null,
            decoration: s.underline ? TextDecoration.underline : null,
            fontFamily: s.mono ? 'monospace' : null,
            backgroundColor: s.mono ? cs.surfaceContainerHigh : null,
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final body = (t.textTheme.bodyLarge ?? const TextStyle()).copyWith(fontSize: 16 * scale, height: 1.55, color: cs.onSurface);
    final b = block;
    switch (b) {
      case DocHeading():
        final size =
            switch (b.level) {
              1 => 26.0,
              2 => 22.0,
              3 => 19.0,
              _ => 17.0,
            } *
            scale;
        return Padding(
          padding: EdgeInsets.only(top: b.level <= 2 ? 22 : 14, bottom: 8),
          child: Text(
            b.text,
            style: body.copyWith(fontSize: size, fontWeight: FontWeight.w800, height: 1.25),
          ),
        );
      case DocPara():
        if (b.mono) {
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(12)),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                b.plain,
                style: body.copyWith(fontFamily: 'monospace', fontSize: 13.5 * scale, height: 1.45),
              ),
            ),
          );
        }
        Widget text = Text.rich(_spans(b.spans, body, cs));
        if (b.bullet) {
          text = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('•  ', style: body.copyWith(fontWeight: FontWeight.w800)),
              Expanded(child: text),
            ],
          );
        }
        if (b.quote) {
          text = Container(
            padding: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: cs.outlineVariant, width: 3)),
            ),
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontStyle: FontStyle.italic),
              child: text,
            ),
          );
        }
        return Padding(
          padding: EdgeInsets.only(left: b.indent * 18.0, top: 4, bottom: 6),
          child: text,
        );
      case DocTable():
        if (b.rows.isEmpty) return const SizedBox.shrink();
        final cols = b.rows.map((r) => r.length).fold(0, (a, c) => c > a ? c : a);
        final rows = b.rows.take(500).toList();
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: TableBorder.all(color: cs.outlineVariant, borderRadius: BorderRadius.circular(8)),
              children: [
                for (var r = 0; r < rows.length; r++)
                  TableRow(
                    decoration: r == 0 ? BoxDecoration(color: cs.surfaceContainer) : null,
                    children: [
                      for (var c = 0; c < cols; c++)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 280),
                            child: Text(
                              c < rows[r].length ? rows[r][c] : '',
                              style: body.copyWith(fontSize: 14 * scale, fontWeight: r == 0 ? FontWeight.w700 : null),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      case DocImage():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Center(child: docImage(context, b)),
        );
      case DocRule():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Row(
            children: [
              const Expanded(child: Divider()),
              if (b.label != null) ...[
                Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Pill(b.label!)),
                const Expanded(child: Divider()),
              ],
            ],
          ),
        );
    }
  }
}

/// Document complet, défilant, sélectionnable.
class DocView extends StatefulWidget {
  const DocView({super.key, required this.doc, this.header});
  final Doc doc;
  final Widget? header;

  @override
  State<DocView> createState() => _DocViewState();
}

class _DocViewState extends State<DocView> {
  @override
  void initState() {
    super.initState();
    ReadingScale.load();
  }

  @override
  Widget build(BuildContext context) {
    final blocks = widget.doc.blocks;
    return Column(
      children: [
        if (widget.doc.note != null) ViewerNote(widget.doc.note!),
        if (widget.header != null) widget.header!,
        Expanded(
          child: blocks.isEmpty
              ? const Center(child: Text('Ce document est vide.'))
              : ValueListenableBuilder<double>(
                  valueListenable: ReadingScale.value,
                  builder: (context, scale, _) => SelectionArea(
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                      itemCount: blocks.length,
                      itemBuilder: (c, i) => Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: DocBlockView(blocks[i], scale: scale),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Liseuse : chapitres, position mémorisée, taille du texte.
class BookView extends StatefulWidget {
  const BookView({super.key, required this.book, required this.memoryKey});
  final Book book;
  final String memoryKey;

  @override
  State<BookView> createState() => _BookViewState();
}

class _BookViewState extends State<BookView> {
  int _chapter = 0;
  final _scroll = ScrollController();

  String get _key => 'book:${widget.memoryKey}';

  @override
  void initState() {
    super.initState();
    ReadingScale.load();
    SharedPreferences.getInstance()
        .then((p) {
          final saved = p.getInt(_key) ?? 0;
          if (mounted && saved > 0 && saved < widget.book.chapters.length) setState(() => _chapter = saved);
        })
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _go(int i) {
    if (i < 0 || i >= widget.book.chapters.length) return;
    setState(() => _chapter = i);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    SharedPreferences.getInstance().then((p) => p.setInt(_key, i)).catchError((Object _) => false);
  }

  Future<void> _toc() async {
    final ch = widget.book.chapters;
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (c, sc) => ListView.builder(
          controller: sc,
          itemCount: ch.length + 1,
          itemBuilder: (c, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Table des matières', style: Theme.of(c).textTheme.titleLarge),
              );
            }
            final k = i - 1;
            return ListTile(
              selected: k == _chapter,
              leading: Text('${k + 1}'),
              title: Text(ch[k].title, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.of(c).pop(k),
            );
          },
        ),
      ),
    );
    if (picked != null) _go(picked);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final b = widget.book;
    final ch = b.chapters[_chapter];
    return Column(
      children: [
        Material(
          color: t.colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                IconButton(tooltip: 'Table des matières', onPressed: _toc, icon: const Icon(Icons.toc_rounded)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(b.title ?? ch.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.titleSmall),
                      Text(
                        [if (b.author != null) b.author!, 'Chapitre ${_chapter + 1} / ${b.chapters.length}'].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const ScaleButtons(),
              ],
            ),
          ),
        ),
        Expanded(
          child: ValueListenableBuilder<double>(
            valueListenable: ReadingScale.value,
            builder: (context, scale, _) => SelectionArea(
              child: ListView.builder(
                key: ValueKey(_chapter),
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                itemCount: ch.blocks.length + 1,
                itemBuilder: (c, i) {
                  if (i == ch.blocks.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 28),
                      child: Row(
                        children: [
                          Expanded(
                            child: _chapter > 0
                                ? OutlinedButton.icon(
                                    onPressed: () => _go(_chapter - 1),
                                    icon: const Icon(Icons.chevron_left_rounded),
                                    label: const Text('Précédent'),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _chapter < b.chapters.length - 1
                                ? FilledButton.icon(
                                    onPressed: () => _go(_chapter + 1),
                                    icon: const Icon(Icons.chevron_right_rounded),
                                    label: const Text('Suivant'),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    );
                  }
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: DocBlockView(ch.blocks[i], scale: scale),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String columnName(int i) {
  var n = i + 1;
  final sb = StringBuffer();
  while (n > 0) {
    final r = (n - 1) % 26;
    sb.write(String.fromCharCode(65 + r));
    n = (n - 1) ~/ 26;
  }
  return sb.toString().split('').reversed.join();
}

/// Tableur : feuilles, lignes et colonnes numérotées, défilement fluide même
/// sur des milliers de lignes.
class SheetView extends StatefulWidget {
  const SheetView({super.key, required this.sheets, this.note});
  final List<Sheet> sheets;
  final String? note;

  @override
  State<SheetView> createState() => _SheetViewState();
}

class _SheetViewState extends State<SheetView> {
  int _i = 0;
  static const _cellW = 132.0, _rowH = 40.0, _numW = 52.0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    if (widget.sheets.isEmpty) return const Center(child: Text('Classeur vide.'));
    final sheet = widget.sheets[_i];
    final rows = sheet.rows;
    final cols = rows.fold(0, (a, r) => r.length > a ? r.length : a);
    final style = t.textTheme.bodyMedium!.copyWith(color: cs.onSurface);
    final head = t.textTheme.labelMedium!.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700);
    Widget cell(String s, {TextStyle? st, double w = _cellW, Color? bg, Alignment align = Alignment.centerLeft}) => Container(
      width: w,
      height: _rowH,
      alignment: align,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          right: BorderSide(color: cs.outlineVariant, width: 0.5),
          bottom: BorderSide(color: cs.outlineVariant, width: 0.5),
        ),
      ),
      child: Text(s, maxLines: 2, overflow: TextOverflow.ellipsis, style: st ?? style),
    );

    return Column(
      children: [
        if (widget.note != null) ViewerNote(widget.note!),
        if (widget.sheets.length > 1)
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                for (var k = 0; k < widget.sheets.length; k++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(widget.sheets[k].name),
                      selected: k == _i,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _i = k),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${rows.length} ligne${rows.length > 1 ? 's' : ''} · $cols colonne${cols > 1 ? 's' : ''}',
              style: t.textTheme.bodySmall,
            ),
          ),
        ),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('Feuille vide.'))
              : SingleChildScrollView(
                  key: ValueKey(_i),
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: _numW + cols * _cellW,
                    child: Column(
                      children: [
                        Row(
                          children: [
                            cell('', w: _numW, bg: cs.surfaceContainer),
                            for (var c = 0; c < cols; c++)
                              cell(columnName(c), st: head, bg: cs.surfaceContainer, align: Alignment.center),
                          ],
                        ),
                        Expanded(
                          child: SelectionArea(
                            child: ListView.builder(
                              itemExtent: _rowH,
                              itemCount: rows.length,
                              itemBuilder: (c, r) => Row(
                                children: [
                                  cell('${r + 1}', st: head, w: _numW, bg: cs.surfaceContainer, align: Alignment.center),
                                  for (var k = 0; k < cols; k++) cell(k < rows[r].length ? rows[r][k] : ''),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}
