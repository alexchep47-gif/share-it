import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../core/file_types.dart';
import '../state/app_state.dart';
import '../util/format.dart';
import '../widgets/common.dart';

/// Ouvre un fichier selon son extension : image, vidéo, audio, texte, code,
/// JSON, CSV, contact, archive, application… et « Ouvrir avec » pour le reste.
class ViewerScreen extends StatelessWidget {
  const ViewerScreen({super.key, required this.file});
  final File file;

  static Route<void> route(File f) => MaterialPageRoute(builder: (_) => ViewerScreen(file: f));

  String get name => file.uri.pathSegments.last;

  Future<void> _openWith(BuildContext context) async {
    final r = await OpenFilex.open(file.path);
    if (r.type != ResultType.done && context.mounted) {
      showInfo(context, r.type == ResultType.noAppToOpen
          ? 'Aucune application installée ne sait ouvrir ce fichier.'
          : 'Ouverture impossible : ${r.message}');
    }
  }

  Future<void> _delete(BuildContext context) async {
    if (!await confirm(context, 'Supprimer ce fichier ?', name, ok: 'Supprimer', danger: true)) return;
    try {
      file.deleteSync();
    } catch (_) {}
    if (!context.mounted) return;
    AppScope.read(context).filesChanged();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final kind = kindOf(name);
    return Scaffold(
      appBar: AppBar(
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Partager',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: () => SharePlus.instance.share(ShareParams(files: [XFile(file.path)])),
          ),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'open' ? _openWith(context) : _delete(context),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'open', child: Text('Ouvrir avec…')),
              PopupMenuItem(value: 'delete', child: Text('Supprimer')),
            ],
          ),
        ],
      ),
      body: SafeArea(child: _body(context, kind)),
    );
  }

  Widget _body(BuildContext context, FileKind kind) {
    switch (kind) {
      case FileKind.image:
        return InteractiveViewer(
          maxScale: 8,
          child: Center(
            child: Image.file(
              file,
              errorBuilder: (_, _, _) => _Fallback(file: file, kind: kind, onOpen: () => _openWith(context),
                  note: 'Ce format d’image ne s’affiche pas ici.'),
            ),
          ),
        );
      case FileKind.video:
      case FileKind.audio:
        return _MediaPlayer(file: file, audio: kind == FileKind.audio, onOpenWith: () => _openWith(context));
      case FileKind.text:
      case FileKind.code:
      case FileKind.data:
      case FileKind.table:
      case FileKind.contact:
        return _TextLike(file: file, kind: kind);
      case FileKind.archive:
        return isBrowsableArchive(name)
            ? _ArchiveList(file: file, onOpen: () => _openWith(context))
            : _Fallback(file: file, kind: kind, onOpen: () => _openWith(context));
      case FileKind.app:
        return _Fallback(
          file: file,
          kind: kind,
          primaryLabel: isInstallableApk(name) ? 'Installer l’application' : 'Ouvrir avec…',
          primaryIcon: isInstallableApk(name) ? Icons.install_mobile_rounded : Icons.open_in_new_rounded,
          note: isInstallableApk(name)
              ? 'Android te demandera de confirmer l’installation. N’installe que des applications de confiance.'
              : 'Ce type d’application ne s’installe pas sur Android.',
          onOpen: () => _openWith(context),
        );
      default:
        return _Fallback(file: file, kind: kind, onOpen: () => _openWith(context));
    }
  }
}

/// Fiche du fichier + action principale (ouvrir / installer).
class _Fallback extends StatelessWidget {
  const _Fallback({
    required this.file,
    required this.kind,
    required this.onOpen,
    this.note,
    this.primaryLabel = 'Ouvrir avec une autre application',
    this.primaryIcon = Icons.open_in_new_rounded,
  });
  final File file;
  final FileKind kind;
  final VoidCallback onOpen;
  final String? note;
  final String primaryLabel;
  final IconData primaryIcon;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final st = file.statSync();
    final ext = extensionOf(file.path);
    return Center(
      child: Constrained(
        maxWidth: 460,
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            KindBadge(kind, size: 88),
            const SizedBox(height: 20),
            Text(file.uri.pathSegments.last, textAlign: TextAlign.center, style: t.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('${kind.label}${ext.isNotEmpty ? ' .$ext' : ''} · ${formatBytes(st.size)} · ${relativeDate(st.modified)}',
                style: t.textTheme.bodySmall),
            if (note != null) ...[
              const SizedBox(height: 14),
              Text(note!, textAlign: TextAlign.center, style: t.textTheme.bodySmall),
            ],
            const SizedBox(height: 26),
            FilledButton.icon(onPressed: onOpen, icon: Icon(primaryIcon), label: Text(primaryLabel)),
          ]),
        ),
      ),
    );
  }
}

class _MediaPlayer extends StatefulWidget {
  const _MediaPlayer({required this.file, required this.audio, required this.onOpenWith});
  final File file;
  final bool audio;
  final VoidCallback onOpenWith;

  @override
  State<_MediaPlayer> createState() => _MediaPlayerState();
}

class _MediaPlayerState extends State<_MediaPlayer> {
  late final VideoPlayerController _c = VideoPlayerController.file(widget.file);
  bool _ready = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _c.play();
    }).catchError((Object _) {
      if (mounted) setState(() => _error = true);
    });
    _c.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String _fmt(Duration d) =>
      '${d.inMinutes.remainder(60).toString().padLeft(2, '0')}:${d.inSeconds.remainder(60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (_error) {
      return _Fallback(
        file: widget.file,
        kind: widget.audio ? FileKind.audio : FileKind.video,
        onOpen: widget.onOpenWith,
        note: 'Ce format n’est pas lu par le lecteur intégré.',
      );
    }
    if (!_ready) return const Center(child: CircularProgressIndicator());
    final v = _c.value;
    final pos = v.position, dur = v.duration;
    return Column(children: [
      Expanded(
        child: Center(
          child: widget.audio
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 200,
                    height: 200,
                    decoration: BoxDecoration(color: t.colorScheme.surfaceContainer, borderRadius: BorderRadius.circular(40)),
                    child: Icon(Icons.graphic_eq_rounded, size: 96, color: t.colorScheme.onSurface),
                  ),
                  const SizedBox(height: 24),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(widget.file.uri.pathSegments.last, textAlign: TextAlign.center, style: t.textTheme.titleLarge),
                  ),
                ])
              : AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(_c)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(children: [
          Slider(
            value: pos.inMilliseconds.clamp(0, dur.inMilliseconds).toDouble(),
            max: dur.inMilliseconds <= 0 ? 1 : dur.inMilliseconds.toDouble(),
            onChanged: (x) => _c.seekTo(Duration(milliseconds: x.round())),
          ),
          Row(children: [
            Text(_fmt(pos), style: t.textTheme.bodySmall),
            const Spacer(),
            IconButton(
              iconSize: 30,
              onPressed: () => _c.seekTo(pos - const Duration(seconds: 10)),
              icon: const Icon(Icons.replay_10_rounded),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              iconSize: 38,
              onPressed: () => v.isPlaying ? _c.pause() : _c.play(),
              icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
            const SizedBox(width: 8),
            IconButton(
              iconSize: 30,
              onPressed: () => _c.seekTo(pos + const Duration(seconds: 10)),
              icon: const Icon(Icons.forward_10_rounded),
            ),
            const Spacer(),
            Text(_fmt(dur), style: t.textTheme.bodySmall),
          ]),
        ]),
      ),
    ]);
  }
}

/// Texte, code, JSON (indenté), CSV (tableau), contacts vCard.
class _TextLike extends StatelessWidget {
  const _TextLike({required this.file, required this.kind});
  final File file;
  final FileKind kind;

  static const _maxBytes = 2 * 1024 * 1024;

  Future<(String, bool)> _read() async {
    final len = await file.length();
    final raf = await file.open();
    try {
      final bytes = await raf.read(len > _maxBytes ? _maxBytes : len);
      return (utf8.decode(bytes, allowMalformed: true), len > _maxBytes);
    } finally {
      await raf.close();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(String, bool)>(
        future: _read(),
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final (text, truncated) = snap.data!;
          final ext = extensionOf(file.path);
          Widget content;
          if (kind == FileKind.table) {
            content = _CsvTable(text: text, separator: ext == 'tsv' ? '\t' : null);
          } else if (kind == FileKind.contact) {
            content = _Contacts(text: text);
          } else {
            var shown = text;
            if (ext == 'json' && !truncated) {
              try {
                shown = const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
              } catch (_) {}
            }
            final mono = kind == FileKind.code || kind == FileKind.data;
            content = SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: SelectableText(
                shown,
                style: TextStyle(
                  fontFamily: mono ? 'monospace' : null,
                  fontSize: mono ? 13 : 15,
                  height: 1.5,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            );
          }
          return Column(children: [
            if (truncated)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                color: Theme.of(context).colorScheme.surfaceContainer,
                child: const Text('Aperçu des 2 premiers Mo', textAlign: TextAlign.center),
              ),
            Expanded(child: content),
          ]);
        },
      );
}

List<List<String>> parseCsv(String text, {String? separator}) {
  final firstLine = text.split('\n').first;
  final sep = separator ?? (firstLine.split(';').length > firstLine.split(',').length ? ';' : ',');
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

class _CsvTable extends StatelessWidget {
  const _CsvTable({required this.text, this.separator});
  final String text;
  final String? separator;

  @override
  Widget build(BuildContext context) {
    final rows = parseCsv(text, separator: separator).take(500).toList();
    if (rows.isEmpty) return const Center(child: Text('Tableau vide'));
    final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    String at(List<String> r, int i) => i < r.length ? r[i] : '';
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingTextStyle: const TextStyle(fontWeight: FontWeight.w700),
          columns: [for (var i = 0; i < cols; i++) DataColumn(label: Text(at(rows.first, i)))],
          rows: [
            for (final r in rows.skip(1)) DataRow(cells: [for (var i = 0; i < cols; i++) DataCell(Text(at(r, i)))]),
          ],
        ),
      ),
    );
  }
}

class _Contacts extends StatelessWidget {
  const _Contacts({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cards = <Map<String, List<String>>>[];
    Map<String, List<String>>? cur;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.toUpperCase() == 'BEGIN:VCARD') {
        cur = {};
      } else if (line.toUpperCase() == 'END:VCARD') {
        if (cur != null) cards.add(cur);
        cur = null;
      } else if (cur != null && line.contains(':')) {
        final i = line.indexOf(':');
        final key = line.substring(0, i).split(';').first.toUpperCase();
        if (const {'FN', 'TEL', 'EMAIL', 'ORG', 'ADR'}.contains(key)) {
          cur.putIfAbsent(key, () => []).add(line.substring(i + 1).replaceAll(';', ' ').trim());
        }
      }
    }
    if (cards.isEmpty) return const Center(child: Text('Aucun contact lisible'));
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final c in cards)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.person_rounded),
                title: Text(c['FN']?.first ?? 'Sans nom'),
                subtitle: Text([...?c['TEL'], ...?c['EMAIL'], ...?c['ORG']].join('\n')),
              ),
            ),
          ),
      ],
    );
  }
}

class _ArchiveList extends StatelessWidget {
  const _ArchiveList({required this.file, required this.onOpen});
  final File file;
  final VoidCallback onOpen;

  Future<List<ArchiveFile>> _load() async {
    final ext = extensionOf(file.path);
    final input = InputFileStream(file.path);
    try {
      Archive a;
      if (ext == 'zip' || ext == 'jar') {
        a = ZipDecoder().decodeStream(input);
      } else if (ext == 'tar') {
        a = TarDecoder().decodeStream(input);
      } else {
        final tar = GZipDecoder().decodeBytes(await file.readAsBytes());
        a = TarDecoder().decodeBytes(tar);
      }
      return a.files.where((f) => f.isFile).toList();
    } finally {
      await input.close();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ArchiveFile>>(
        future: _load(),
        builder: (context, snap) {
          if (snap.hasError) {
            return _Fallback(file: file, kind: FileKind.archive, onOpen: onOpen, note: 'Archive illisible ou protégée.');
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final files = snap.data!;
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            itemCount: files.length + 1,
            itemBuilder: (c, i) {
              if (i == 0) {
                return SectionTitle('${files.length} fichier${files.length > 1 ? 's' : ''} dans l’archive');
              }
              final f = files[i - 1];
              return FileRow(title: f.name.split('/').last, subtitle: '${f.name} · ${formatBytes(f.size)}', kind: kindOf(f.name));
            },
          );
        },
      );
}
