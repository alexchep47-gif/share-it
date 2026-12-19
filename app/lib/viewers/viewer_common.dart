import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/file_types.dart';
import '../core/protocol.dart';
import '../core/storage.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'model.dart';

/// Taille maximale lue en mémoire par les lecteurs de documents.
const kMaxDocumentBytes = 200 * 1024 * 1024;

/// Lit un fichier et l'analyse hors du fil d'affichage (pas de saccade).
Future<T> parseInBackground<T>(File file, T Function(Uint8List bytes) parse) async {
  final len = await file.length();
  if (len > kMaxDocumentBytes) {
    throw ViewerException('Fichier trop volumineux pour l’aperçu (${formatBytes(len)}).');
  }
  final bytes = await file.readAsBytes();
  return Isolate.run(() => parse(bytes));
}

String viewerErrorText(Object? e) {
  if (e is ViewerException) return e.message;
  if (e is FileSystemException) return 'Fichier introuvable ou illisible.';
  return 'Ce fichier n’a pas pu être lu.';
}

/// Fiche d'un fichier, avec les actions possibles quand le lecteur intégré ne
/// peut pas l'afficher.
class FileCard extends StatelessWidget {
  const FileCard({super.key, required this.file, this.kind, this.note, this.actions = const [], this.icon});
  final File file;
  final FileKind? kind;
  final String? note;
  final List<Widget> actions;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = kind ?? kindOf(file.path);
    FileStat? st;
    try {
      st = file.statSync();
    } catch (_) {}
    final ext = extensionOf(file.path);
    return Center(
      child: SingleChildScrollView(
        child: Constrained(
          maxWidth: 460,
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon ?? KindBadge(k, size: 88),
                const SizedBox(height: 20),
                Text(file.uri.pathSegments.last, textAlign: TextAlign.center, style: t.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  [
                    '${k.label}${ext.isNotEmpty ? ' .$ext' : ''}',
                    if (st != null) formatBytes(st.size),
                    if (st != null) relativeDate(st.modified),
                  ].join(' · '),
                  style: t.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                if (note != null) ...[
                  const SizedBox(height: 14),
                  Text(note!, textAlign: TextAlign.center, style: t.textTheme.bodyMedium),
                ],
                const SizedBox(height: 26),
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  SizedBox(width: double.infinity, child: actions[i]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Charge une donnée (document, livre…) puis l'affiche ; en cas d'échec,
/// affiche la fiche du fichier avec un message clair.
class ViewerLoader<T> extends StatefulWidget {
  const ViewerLoader({super.key, required this.file, required this.load, required this.builder, required this.fallbackActions});
  final File file;
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;
  final List<Widget> fallbackActions;

  @override
  State<ViewerLoader<T>> createState() => _ViewerLoaderState<T>();
}

class _ViewerLoaderState<T> extends State<ViewerLoader<T>> {
  late final Future<T> _future = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: _future,
    builder: (context, snap) {
      if (snap.hasError) {
        return FileCard(file: widget.file, note: viewerErrorText(snap.error), actions: widget.fallbackActions);
      }
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      return widget.builder(context, snap.data as T);
    },
  );
}

/// Écrit des octets dans le dossier d'aperçu et renvoie le fichier.
Future<File> writePreviewFile(String name, List<int> bytes) async {
  final dir = await Storage.previewDir();
  final safe = sanitizeFileName(name.split(RegExp(r'[\\/]')).last);
  // Un sous-dossier par aperçu : le fichier garde son vrai nom.
  final sub = Directory('${dir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}')
    ..createSync(recursive: true);
  final f = File('${sub.path}${Platform.pathSeparator}${safe.isEmpty ? 'fichier' : safe}');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

/// Bandeau d'information en haut d'un lecteur.
class ViewerNote extends StatelessWidget {
  const ViewerNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
  );
}
