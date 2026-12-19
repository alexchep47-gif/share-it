import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';

import '../core/file_types.dart';
import '../core/protocol.dart';
import '../core/storage.dart';
import '../state/app_state.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'model.dart';
import 'viewer_common.dart';

/// Archive ouverte. Pour un zip, les entrées sont lues à la demande dans le fichier.
class OpenedArchive {
  OpenedArchive(this.archive, [this._stream]);
  final Archive archive;
  final InputFileStream? _stream;
  List<ArchiveFile> get files => archive.files.where((f) => f.isFile).toList();
  Future<void> close() async => _stream?.close();
}

class ArchivePasswordNeeded implements Exception {
  const ArchivePasswordNeeded();
}

Uint8List _decompress(String ext, Uint8List b) => switch (ext) {
  'gz' || 'tgz' => GZipDecoder().decodeBytes(b),
  'bz2' || 'tbz2' || 'tbz' => BZip2Decoder().decodeBytes(b),
  'xz' || 'txz' => XZDecoder().decodeBytes(b),
  'zst' || 'tzst' => ZstdDecoder().decodeBytes(b),
  _ => b,
};

/// Ouvre zip, jar, xapk, apks, ipa, tar, tar.gz, tar.bz2, tar.xz, tar.zst, ou un simple .gz/.bz2/.xz/.zst.
Future<OpenedArchive> openArchiveFile(File f, {String? password}) async {
  final ext = extensionOf(f.path);
  if (const {'tar', 'gz', 'tgz', 'bz2', 'tbz2', 'tbz', 'xz', 'txz', 'zst', 'tzst'}.contains(ext)) {
    final len = await f.length();
    if (len > kMaxDocumentBytes) throw ViewerException('Fichier compressé trop gros pour l’aperçu (${formatBytes(len)}).');
    final raw = await f.readAsBytes();
    final data = ext == 'tar' ? raw : await Isolate.run(() => _decompress(ext, raw));
    final isTar = data.length > 262 && String.fromCharCodes(data.sublist(257, 262)) == 'ustar';
    if (isTar || ext == 'tar' || ext.startsWith('t')) {
      return OpenedArchive(TarDecoder().decodeBytes(data));
    }
    // Fichier unique compressé : « notes.txt.gz » contient « notes.txt ».
    final name = f.uri.pathSegments.last;
    final inner = name.substring(0, name.length - ext.length - 1);
    return OpenedArchive(Archive()..add(ArchiveFile.bytes(inner.isEmpty ? 'fichier' : inner, data)));
  }
  final input = InputFileStream(f.path);
  try {
    final a = ZipDecoder().decodeStream(input, password: password);
    return OpenedArchive(a, input);
  } on ArchivePasswordException {
    await input.close();
    throw const ArchivePasswordNeeded();
  } catch (_) {
    await input.close();
    throw const ViewerException('Ce fichier compressé est abîmé ou ne peut pas être ouvert ici.');
  }
}

/// Chemin sûr à l'intérieur du dossier de destination (aucun « .. », aucun chemin absolu).
String safeRelativePath(String entry) {
  final parts = entry
      .split(RegExp(r'[\\/]'))
      .where((p) => p.isNotEmpty && p != '.' && p != '..')
      .map(sanitizeFileName)
      .where((p) => p.isNotEmpty)
      .toList();
  return parts.isEmpty ? 'fichier' : parts.join(Platform.pathSeparator);
}

/// Lecteur d'archive : liste du contenu, ouverture d'un élément, extraction.
class ArchiveView extends StatefulWidget {
  const ArchiveView({super.key, required this.file, required this.openEntry, required this.fallbackActions, this.header});
  final File file;
  final void Function(File extracted) openEntry;
  final List<Widget> fallbackActions;
  final Widget? header;

  @override
  State<ArchiveView> createState() => _ArchiveViewState();
}

class _ArchiveViewState extends State<ArchiveView> {
  OpenedArchive? _a;
  String? _error;
  bool _needPassword = false;
  bool _busy = false;
  String? _password;
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final a = await openArchiveFile(widget.file, password: _password);
      if (!mounted) {
        await a.close();
        return;
      }
      setState(() {
        _a = a;
        _error = null;
        _needPassword = false;
      });
    } on ArchivePasswordNeeded {
      if (mounted) setState(() => _needPassword = true);
    } catch (e) {
      if (mounted) setState(() => _error = viewerErrorText(e));
    }
  }

  @override
  void dispose() {
    _a?.close();
    _query.dispose();
    super.dispose();
  }

  Future<void> _askPassword() async {
    final c = TextEditingController();
    final p = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fichier protégé'),
        content: TextField(
          controller: c,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Mot de passe'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(c.text), child: const Text('Ouvrir')),
        ],
      ),
    );
    if (p == null || p.isEmpty) return;
    _password = p;
    await _open();
    if (_needPassword && mounted) showInfo(context, 'Mot de passe incorrect.');
  }

  Future<void> _openEntry(ArchiveFile e) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = e.content;
      final f = await writePreviewFile(e.name, bytes);
      if (mounted) widget.openEntry(f);
    } catch (_) {
      if (mounted) showInfo(context, 'Cet élément n’a pas pu être extrait.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _extractAll() async {
    final a = _a;
    if (a == null || _busy) return;
    setState(() => _busy = true);
    var n = 0;
    try {
      final base = await Storage.receivedDir();
      final name = widget.file.uri.pathSegments.last;
      final dot = name.indexOf('.');
      final folderName = sanitizeFileName(dot > 0 ? name.substring(0, dot) : name);
      var dir = Directory('${base.path}${Platform.pathSeparator}$folderName');
      for (var i = 1; dir.existsSync(); i++) {
        dir = Directory('${base.path}${Platform.pathSeparator}$folderName ($i)');
      }
      for (final e in a.files) {
        final out = File('${dir.path}${Platform.pathSeparator}${safeRelativePath(e.name)}');
        await out.parent.create(recursive: true);
        await out.writeAsBytes(e.content, flush: true);
        n++;
      }
      if (!mounted) return;
      AppScope.read(context).filesChanged();
      showInfo(
        context,
        '$n fichier${n > 1 ? 's' : ''} extrait${n > 1 ? 's' : ''} dans « ${dir.uri.pathSegments.where((s) => s.isNotEmpty).last} ».',
      );
    } catch (_) {
      if (mounted) showInfo(context, n == 0 ? 'Extraction impossible.' : 'Extraction interrompue après $n fichier(s).');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_needPassword) {
      return FileCard(
        file: widget.file,
        kind: FileKind.archive,
        note: 'Ce fichier compressé est protégé par un mot de passe.',
        actions: [
          FilledButton.icon(
            onPressed: _askPassword,
            icon: const Icon(Icons.lock_open_rounded),
            label: const Text('Saisir le mot de passe'),
          ),
          ...widget.fallbackActions,
        ],
      );
    }
    if (_error != null) return FileCard(file: widget.file, kind: FileKind.archive, note: _error, actions: widget.fallbackActions);
    final a = _a;
    if (a == null) return const Center(child: CircularProgressIndicator());
    final all = a.files;
    final q = _query.text.trim().toLowerCase();
    final files = q.isEmpty ? all : all.where((f) => f.name.toLowerCase().contains(q)).toList();
    final total = all.fold<int>(0, (s, f) => s + f.size);
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
          itemCount: files.length + 1,
          itemBuilder: (c, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.header != null) widget.header!,
                  SectionTitle('${all.length} fichier${all.length > 1 ? 's' : ''} · ${formatBytes(total)}'),
                  if (all.length > 12)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextField(
                        controller: _query,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: 'Chercher dans ce fichier',
                        ),
                      ),
                    ),
                ],
              );
            }
            final f = files[i - 1];
            final short = f.name.split('/').where((s) => s.isNotEmpty).lastOrNull ?? f.name;
            return FileRow(
              title: short,
              subtitle: '${f.name == short ? '' : '${f.name} · '}${formatBytes(f.size)}',
              kind: kindOf(short),
              onTap: () => _openEntry(f),
            );
          },
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 20,
          child: SafeArea(
            top: false,
            child: FilledButton.icon(
              onPressed: _busy || all.isEmpty ? null : _extractAll,
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.unarchive_rounded),
              label: const Text('Tout extraire dans « Fichiers »'),
            ),
          ),
        ),
      ],
    );
  }
}
