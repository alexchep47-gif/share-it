import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/file_types.dart';
import '../util/format.dart';
import 'doc_view.dart';
import 'formats.dart';
import 'html.dart';
import 'model.dart';
import 'office.dart';
import 'viewer_common.dart';

const kTextPreviewBytes = 2 * 1024 * 1024;

/// Lit le début d'un fichier texte (2 Mo) en devinant l'encodage.
Future<(String, bool)> readTextPreview(File file, {int max = kTextPreviewBytes}) async {
  final len = await file.length();
  final raf = await file.open();
  try {
    final bytes = await raf.read(len > max ? max : len);
    return (decodeText(bytes), len > max);
  } finally {
    await raf.close();
  }
}

List<List<String>> parseCsv(String text, {String? separator}) {
  final firstLine = text.split('\n').first;
  final sep =
      separator ??
      (firstLine.split('\t').length > 1 && firstLine.split('\t').length >= firstLine.split(',').length
          ? '\t'
          : firstLine.split(';').length > firstLine.split(',').length
          ? ';'
          : ',');
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n') {
      row.add(cell.toString().replaceAll('\r', ''));
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

/// Tous les fichiers « texte » : texte brut, code, données, Markdown, HTML,
/// RTF, sous-titres, CSV, contacts, agenda, e-mails.
class TextView extends StatefulWidget {
  const TextView({super.key, required this.file, required this.ext, required this.openAttachment});
  final File file;
  final String ext;
  final void Function(File f) openAttachment;

  @override
  State<TextView> createState() => _TextViewState();
}

class _TextViewState extends State<TextView> {
  late final Future<(String, bool)> _text = readTextPreview(widget.file);
  bool _source = false;

  Widget _toggle(String reading) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
    child: Row(
      children: [
        Expanded(
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(reading), icon: const Icon(Icons.chrome_reader_mode_rounded)),
              const ButtonSegment(value: true, label: Text('Texte d’origine'), icon: Icon(Icons.code_rounded)),
            ],
            selected: {_source},
            onSelectionChanged: (s) => setState(() => _source = s.first),
          ),
        ),
        const ScaleButtons(),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<(String, bool)>(
    future: _text,
    builder: (context, snap) {
      if (snap.hasError) return FileCard(file: widget.file, note: viewerErrorText(snap.error));
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final (text, truncated) = snap.data!;
      final note = truncated ? 'Aperçu du début du fichier (${formatBytes(kTextPreviewBytes)})' : null;
      final ext = widget.ext;
      final kind = kindOfExtension(ext);
      switch (ext) {
        case 'md' || 'markdown':
          if (!_source) return DocView(doc: parseMarkdown(text), header: _toggle('Lecture'));
        case 'html' || 'htm' || 'xhtml':
          if (!_source) {
            final blocks = htmlToBlocks(text);
            return DocView(
              doc: Doc(blocks, note: note),
              header: _toggle('Page'),
            );
          }
        case 'rtf':
          if (!_source) {
            final raw = truncated ? text : latin1.decode(widget.file.readAsBytesSync(), allowInvalid: true);
            return DocView(doc: parseRtf(raw), header: _toggle('Document'));
          }
        case 'csv' || 'tsv':
          return SheetView(
            sheets: [Sheet('Tableau', parseCsv(text, separator: ext == 'tsv' ? '\t' : null))],
            note: note,
          );
        case 'vcf' || 'vcard':
          return ContactsView(text: text);
        case 'ics' || 'ical' || 'ifb':
          return CalendarView(events: parseIcs(text));
        case 'eml':
          return EmailView(mail: parseEml(text), openAttachment: widget.openAttachment);
        case 'srt' || 'vtt' || 'sbv':
          final cues = parseSubtitles(text);
          if (cues.isNotEmpty && !_source) return SubtitleView(cues: cues, header: _toggle('Répliques'));
      }
      var shown = text;
      if ((ext == 'json' || ext == 'geojson') && !truncated) {
        try {
          shown = const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
        } catch (_) {}
      }
      final hasToggle = const {'md', 'markdown', 'html', 'htm', 'xhtml', 'rtf', 'srt', 'vtt', 'sbv'}.contains(ext);
      return LinesView(
        text: shown,
        mono: kind == FileKind.code || kind == FileKind.data || hasToggle && ext != 'md',
        note: note,
        header: hasToggle
            ? _toggle(switch (ext) {
                'md' || 'markdown' => 'Lecture',
                'rtf' => 'Document',
                'srt' || 'vtt' || 'sbv' => 'Répliques',
                _ => 'Page',
              })
            : null,
      );
    },
  );
}

/// Texte ligne par ligne, avec numéros (code) et recherche.
class LinesView extends StatefulWidget {
  const LinesView({super.key, required this.text, this.mono = false, this.note, this.header});
  final String text;
  final bool mono;
  final String? note;
  final Widget? header;

  @override
  State<LinesView> createState() => _LinesViewState();
}

class _LinesViewState extends State<LinesView> {
  late final List<String> _lines = const LineSplitter().convert(widget.text);
  bool _searching = false;
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final q = _q.text.toLowerCase();
    final idx = <int>[
      for (var i = 0; i < _lines.length; i++)
        if (q.isEmpty || _lines[i].toLowerCase().contains(q)) i,
    ];
    final style = TextStyle(
      fontFamily: widget.mono ? 'monospace' : null,
      fontSize: widget.mono ? 13 : 15.5,
      height: 1.5,
      color: cs.onSurface,
    );
    final numStyle = style.copyWith(color: cs.onSurfaceVariant, fontSize: 12);
    final numW = widget.mono || q.isNotEmpty ? 8.0 * '${_lines.length}'.length + 16 : 0.0;

    Widget line(int i) {
      final s = _lines[i];
      if (q.isEmpty) return Text(s.isEmpty ? ' ' : s, style: style);
      final spans = <TextSpan>[];
      final low = s.toLowerCase();
      var at = 0;
      while (true) {
        final k = low.indexOf(q, at);
        if (k < 0) break;
        if (k > at) spans.add(TextSpan(text: s.substring(at, k)));
        spans.add(
          TextSpan(
            text: s.substring(k, k + q.length),
            style: TextStyle(backgroundColor: cs.primary, color: cs.onPrimary),
          ),
        );
        at = k + q.length;
      }
      if (at < s.length) spans.add(TextSpan(text: s.substring(at)));
      return Text.rich(TextSpan(style: style, children: spans));
    }

    return Column(
      children: [
        if (widget.note != null) ViewerNote(widget.note!),
        if (widget.header != null) widget.header!,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: _searching
              ? TextField(
                  controller: _q,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Chercher dans le texte',
                    suffixText: q.isEmpty ? null : '${idx.length} ligne${idx.length > 1 ? 's' : ''}',
                    suffixIcon: IconButton(
                      tooltip: 'Fermer la recherche',
                      onPressed: () => setState(() {
                        _searching = false;
                        _q.clear();
                      }),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                )
              : Row(
                  children: [
                    Expanded(child: Text('${_lines.length} ligne${_lines.length > 1 ? 's' : ''}', style: t.textTheme.bodySmall)),
                    IconButton(
                      tooltip: 'Chercher',
                      onPressed: () => setState(() => _searching = true),
                      icon: const Icon(Icons.search_rounded),
                    ),
                  ],
                ),
        ),
        Expanded(
          child: idx.isEmpty
              ? Center(child: Text(q.isEmpty ? 'Fichier vide.' : 'Aucun résultat.'))
              : SelectionArea(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 16, 32),
                    itemCount: idx.length,
                    itemBuilder: (c, k) {
                      final i = idx[k];
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (numW > 0)
                            SizedBox(
                              width: numW,
                              child: SelectionContainer.disabled(
                                child: Text(
                                  '${i + 1}',
                                  textAlign: TextAlign.right,
                                  style: numStyle.copyWith(height: style.height! * style.fontSize! / 12),
                                ),
                              ),
                            ),
                          if (numW > 0) const SizedBox(width: 12),
                          Expanded(child: line(i)),
                        ],
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class SubtitleView extends StatelessWidget {
  const SubtitleView({super.key, required this.cues, this.header});
  final List<Cue> cues;
  final Widget? header;

  String _t(Duration d) =>
      '${d.inHours.toString().padLeft(2, '0')}:${d.inMinutes.remainder(60).toString().padLeft(2, '0')}:${d.inSeconds.remainder(60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      children: [
        ?header,
        Expanded(
          child: SelectionArea(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              itemCount: cues.length,
              separatorBuilder: (_, _) => const Divider(height: 18),
              itemBuilder: (c, i) => Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 76,
                    child: Text(_t(cues[i].start), style: t.textTheme.labelMedium?.copyWith(fontFamily: 'monospace')),
                  ),
                  Expanded(child: Text(cues[i].text, style: t.textTheme.bodyLarge)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class ContactsView extends StatelessWidget {
  const ContactsView({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cards = <Map<String, List<String>>>[];
    Map<String, List<String>>? cur;
    final lines = <String>[];
    for (final l in const LineSplitter().convert(text)) {
      if ((l.startsWith(' ') || l.startsWith('\t')) && lines.isNotEmpty) {
        lines[lines.length - 1] += l.substring(1);
      } else {
        lines.add(l);
      }
    }
    for (final raw in lines) {
      final line = raw.trim();
      if (line.toUpperCase() == 'BEGIN:VCARD') {
        cur = {};
      } else if (line.toUpperCase() == 'END:VCARD') {
        if (cur != null) cards.add(cur);
        cur = null;
      } else if (cur != null && line.contains(':')) {
        final i = line.indexOf(':');
        final params = line.substring(0, i).toUpperCase();
        final key = params.split(';').first.split('.').last;
        var value = line.substring(i + 1);
        if (params.contains('QUOTED-PRINTABLE')) value = decodeMimeWords('=?utf-8?Q?${value.replaceAll(' ', '_')}?=');
        if (key == 'N' && value.replaceAll(';', '').trim().isNotEmpty) {
          final p = value.split(';');
          cur.putIfAbsent('N', () => []).add([if (p.length > 1) p[1], p[0]].where((s) => s.isNotEmpty).join(' '));
        } else if (const {'FN', 'TEL', 'EMAIL', 'ORG', 'ADR', 'NOTE', 'BDAY', 'URL'}.contains(key)) {
          cur.putIfAbsent(key, () => []).add(value.replaceAll(';', ' ').replaceAll(r'\n', '\n').replaceAll(r'\,', ',').trim());
        }
      }
    }
    if (cards.isEmpty) return const Center(child: Text('Aucun contact lisible.'));
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('${cards.length} contact${cards.length > 1 ? 's' : ''}', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        for (final c in cards)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              child: ListTile(
                leading: CircleAvatar(
                  child: Text(((c['FN']?.first ?? c['N']?.first ?? '?').trim().characters.firstOrNull ?? '?').toUpperCase()),
                ),
                title: SelectableText(c['FN']?.first ?? c['N']?.first ?? 'Sans nom'),
                subtitle: SelectableText(
                  [
                    ...?c['TEL'],
                    ...?c['EMAIL'],
                    ...?c['ORG'],
                    ...?c['ADR'],
                    if (c['BDAY'] != null) 'Anniversaire : ${c['BDAY']!.first}',
                    ...?c['URL'],
                    ...?c['NOTE'],
                  ].where((s) => s.trim().isNotEmpty).join('\n'),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

const _months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
const _days = ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];

String frenchDate(DateTime d, {bool time = true}) {
  final s = '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} ${d.year}';
  return time ? '$s · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}' : s;
}

class CalendarView extends StatelessWidget {
  const CalendarView({super.key, required this.events});
  final List<CalEvent> events;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (events.isEmpty) return const Center(child: Text('Aucun évènement dans ce fichier.'));
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('${events.length} évènement${events.length > 1 ? 's' : ''}', style: t.textTheme.bodySmall),
        const SizedBox(height: 8),
        for (final e in events)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 54,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
                    child: Column(
                      children: [
                        Text(
                          e.start == null ? '?' : '${e.start!.day}',
                          style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        Text(e.start == null ? '' : _months[e.start!.month - 1], style: t.textTheme.labelSmall),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: SelectionArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.summary, style: t.textTheme.titleMedium),
                          if (e.start != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              frenchDate(e.start!, time: !e.allDay) +
                                  (e.end != null && !e.allDay
                                      ? ' → ${e.end!.hour.toString().padLeft(2, '0')}:${e.end!.minute.toString().padLeft(2, '0')}'
                                      : ''),
                              style: t.textTheme.bodySmall,
                            ),
                          ],
                          if (e.location != null && e.location!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const Icon(Icons.place_rounded, size: 16),
                                const SizedBox(width: 4),
                                Expanded(child: Text(e.location!, style: t.textTheme.bodySmall)),
                              ],
                            ),
                          ],
                          if (e.description != null && e.description!.trim().isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(e.description!.trim(), style: t.textTheme.bodyMedium),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class EmailView extends StatelessWidget {
  const EmailView({super.key, required this.mail, required this.openAttachment});
  final Mail mail;
  final void Function(File f) openAttachment;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final h = mail.headers;
    Widget row(String label, String? v) => v == null || v.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label  ',
                    style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
                  TextSpan(text: v, style: t.textTheme.bodyMedium),
                ],
              ),
            ),
          );
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(mail.subject, style: t.textTheme.headlineSmall),
          const SizedBox(height: 12),
          row('De', h['from']),
          row('À', h['to']),
          row('Cc', h['cc']),
          row('Date', h['date']),
          const Divider(height: 28),
          Text(mail.body.isEmpty ? '(message vide)' : mail.body, style: t.textTheme.bodyLarge?.copyWith(height: 1.5)),
          if (mail.attachments.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(
              '${mail.attachments.length} pièce${mail.attachments.length > 1 ? 's' : ''} jointe${mail.attachments.length > 1 ? 's' : ''}',
              style: t.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            for (final a in mail.attachments)
              Card(
                child: ListTile(
                  leading: Icon(kindOf(a.name).icon),
                  title: Text(a.name),
                  subtitle: Text(formatBytes(a.bytes.length)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async => openAttachment(await writePreviewFile(a.name, a.bytes)),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
