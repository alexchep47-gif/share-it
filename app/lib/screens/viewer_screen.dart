import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';

import '../core/native.dart';
import '../core/file_types.dart';
import '../core/peer_client.dart' show uniquePath;
import '../core/storage.dart';
import '../state/app_state.dart';
import '../util/format.dart';
import '../viewers/apk_view.dart';
import '../viewers/archive_view.dart';
import '../viewers/doc_view.dart';
import '../viewers/ebook.dart';
import '../viewers/font_view.dart';
import '../viewers/formats.dart';
import '../viewers/hex_view.dart';
import '../viewers/media_view.dart';
import '../viewers/model.dart';
import '../viewers/office.dart';
import '../viewers/pdf_view.dart';
import '../viewers/text_view.dart';
import '../viewers/viewer_common.dart';
import '../widgets/common.dart';

export '../viewers/text_view.dart' show parseCsv;

const _rasterImages = {
  'jpg',
  'jpeg',
  'jfif',
  'png',
  'gif',
  'webp',
  'bmp',
  'dib',
  'heic',
  'heif',
  'avif',
  'ico',
  'wbmp',
  'tif',
  'tiff',
  'dng',
};
const _docExts = {
  'docx',
  'docm',
  'dotx',
  'odt',
  'ott',
  'pptx',
  'pptm',
  'ppsx',
  'odp',
  'doc',
  'dot',
  'wps',
  'ppt',
  'pps',
  'pages',
  'key',
};

/// Ouvre n'importe quel fichier dans le lecteur intégré adapté à son type :
/// image, vidéo, audio, PDF, Word, Excel, PowerPoint, OpenDocument, livre,
/// archive, application, police, texte, code, agenda, e-mail… et, pour tout le
/// reste, le lecteur hexadécimal.
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.file, this.temporary = false, this.forceHex = false});
  final File file;

  /// Fichier extrait pour l'aperçu (élément d'archive, pièce jointe) : pas de suppression, mais « Enregistrer ».
  final bool temporary;
  final bool forceHex;

  static Route<void> route(File f, {bool temporary = false, bool forceHex = false}) => MaterialPageRoute(
    builder: (_) => ViewerScreen(file: f, temporary: temporary, forceHex: forceHex),
  );

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  late final String _name = widget.file.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? 'fichier';
  late final String _nameExt = extensionOf(_name);
  late final Future<String> _ext = widget.forceHex
      ? Future.value('')
      : effectiveExtension(widget.file, _nameExt, isKnownExtension(_nameExt));

  File get file => widget.file;

  Future<void> _openWith() async {
    if (Native.supported) {
      try {
        final ok = await Native.openElsewhere(file.path);
        if (ok != null) {
          if (!ok && mounted) showInfo(context, 'Aucune autre application installée ne sait ouvrir ce fichier.');
          return;
        }
      } on NativeException {
        // Dossier non partageable : on passe par la méthode générique ci-dessous.
      }
    }
    final r = await OpenFilex.open(file.path);
    if (r.type != ResultType.done && mounted) {
      showInfo(
        context,
        r.type == ResultType.noAppToOpen
            ? 'Aucune autre application installée ne sait ouvrir ce fichier.'
            : 'Ouverture impossible.',
      );
    }
  }

  void _hex() => Navigator.of(context).push(ViewerScreen.route(file, temporary: true, forceHex: true));

  void _openChild(File f) => Navigator.of(context).push(ViewerScreen.route(f, temporary: true));

  Future<void> _delete() async {
    if (!await confirm(context, 'Supprimer ce fichier ?', _name, ok: 'Supprimer', danger: true)) return;
    try {
      file.deleteSync();
    } catch (_) {}
    if (!mounted) return;
    AppScope.read(context).filesChanged();
    Navigator.of(context).pop();
  }

  Future<void> _save() async {
    try {
      final dir = await Storage.receivedDir();
      final target = uniquePath(dir, _name);
      await file.copy(target);
      if (!mounted) return;
      AppScope.read(context).filesChanged();
      showInfo(context, 'Enregistré dans « Fichiers ».');
    } catch (_) {
      if (mounted) showInfo(context, 'Enregistrement impossible.');
    }
  }

  void _info(String ext) {
    FileStat? st;
    try {
      st = file.statSync();
    } catch (_) {}
    final kind = kindOfExtension(ext);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_name, style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 12),
              _infoRow(c, 'Type', '${kind.label}${ext != _nameExt && ext.isNotEmpty ? ' — reconnu d’après son contenu' : ''}'),
              if (st != null) _infoRow(c, 'Taille', formatBytes(st.size)),
              if (st != null) _infoRow(c, 'Modifié', relativeDate(st.modified)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(BuildContext c, String k, String v) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 90, child: Text(k, style: Theme.of(c).textTheme.labelLarge)),
        Expanded(child: Text(v)),
      ],
    ),
  );

  List<Widget> get _fallback => [
    OutlinedButton.icon(
      onPressed: _hex,
      icon: const Icon(Icons.data_array_rounded),
      label: const Text('Voir le contenu tel quel'),
    ),
    OutlinedButton.icon(
      onPressed: _openWith,
      icon: const Icon(Icons.open_in_new_rounded),
      label: const Text('Ouvrir avec une autre application'),
    ),
  ];

  Future<void> _install() async {
    final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
    if (r.type != ResultType.done && mounted) {
      showInfo(
        context,
        r.type == ResultType.permissionDenied
            ? 'Autorise Share it à installer des applications dans les réglages du téléphone.'
            : 'Installation impossible.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _ext,
    builder: (context, snap) {
      final ext = snap.data;
      return Scaffold(
        appBar: AppBar(
          title: Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (ext != null && _docExts.contains(ext)) const ScaleButtons(),
            IconButton(
              tooltip: 'Partager',
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: () => SharePlus.instance.share(ShareParams(files: [XFile(file.path)])),
            ),
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'open' => _openWith(),
                'hex' => _hex(),
                'info' => _info(ext ?? _nameExt),
                'save' => _save(),
                _ => _delete(),
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'open', child: Text('Ouvrir avec…')),
                if (!widget.forceHex) const PopupMenuItem(value: 'hex', child: Text('Voir le contenu tel quel')),
                const PopupMenuItem(value: 'info', child: Text('Informations')),
                if (widget.temporary && !widget.forceHex)
                  const PopupMenuItem(value: 'save', child: Text('Enregistrer dans Fichiers')),
                if (!widget.temporary) const PopupMenuItem(value: 'delete', child: Text('Supprimer')),
              ],
            ),
          ],
        ),
        body: SafeArea(child: ext == null ? const Center(child: CircularProgressIndicator()) : _body(ext)),
      );
    },
  );

  Widget _doc(Doc Function(Uint8List) parse) => ViewerLoader<Doc>(
    file: file,
    load: () => parseInBackground(file, parse),
    builder: (c, d) => DocView(doc: d),
    fallbackActions: _fallback,
  );

  Widget _sheets(List<Sheet> Function(Uint8List) parse) => ViewerLoader<List<Sheet>>(
    file: file,
    load: () => parseInBackground(file, parse),
    builder: (c, s) => SheetView(sheets: s),
    fallbackActions: _fallback,
  );

  Widget _book(Book Function(Uint8List) parse) => ViewerLoader<Book>(
    file: file,
    load: () => parseInBackground(file, parse),
    builder: (c, b) => BookView(book: b, memoryKey: '$_name:${file.lengthSync()}'),
    fallbackActions: _fallback,
  );

  Widget _body(String ext) {
    if (widget.forceHex) return HexView(file: file);
    if (_rasterImages.contains(ext)) {
      return InteractiveViewer(
        maxScale: 10,
        child: Center(
          child: Image.file(
            file,
            errorBuilder: (_, _, _) => FileCard(file: file, note: 'Cette image ne peut pas être décodée.', actions: _fallback),
          ),
        ),
      );
    }
    if (ext == 'svg' || ext == 'svgz') {
      return ViewerLoader<Uint8List>(
        file: file,
        load: () => parseInBackground(file, (b) => ext == 'svgz' ? GZipDecoder().decodeBytes(b) : b),
        builder: (c, b) => InteractiveViewer(
          maxScale: 10,
          child: Center(
            child: SvgPicture.memory(
              b,
              errorBuilder: (_, _, _) => FileCard(file: file, note: 'Cette image est abîmée.', actions: _fallback),
            ),
          ),
        ),
        fallbackActions: _fallback,
      );
    }
    final kind = kindOfExtension(ext);
    if (kind == FileKind.video || kind == FileKind.audio) {
      return MediaView(file: file, audio: kind == FileKind.audio, fallbackActions: _fallback);
    }
    switch (ext) {
      case 'pdf':
        return PdfView(file: file, fallbackActions: _fallback);
      case 'docx' || 'docm' || 'dotx':
        return _doc(parseDocx);
      case 'odt' || 'ott':
        return _doc(parseOdt);
      case 'pptx' || 'pptm' || 'ppsx':
        return _doc(parsePptx);
      case 'odp':
        return _doc(parseOdp);
      case 'xlsx' || 'xlsm':
        return _sheets(parseXlsx);
      case 'ods':
        return _sheets(parseOds);
      case 'xls':
        return ViewerLoader<Doc>(
          file: file,
          load: () => parseInBackground(file, parseLegacyOffice),
          builder: (c, d) => DocView(doc: d),
          fallbackActions: _fallback,
        );
      case 'doc' || 'dot' || 'wps' || 'ppt' || 'pps' || 'msg':
        return _doc(parseLegacyOffice);
      case 'pages' || 'numbers' || 'key':
        return _doc(parseIWork);
      case 'epub':
        return _book(parseEpub);
      case 'fb2':
        return _book(parseFb2);
      case 'mobi' || 'azw' || 'azw3' || 'prc':
        return _book(parseMobi);
      case 'apk':
        return ApkView(file: file, onInstall: _install, fallbackActions: _fallback);
      case 'ttf' || 'otf' || 'ttc':
        return FontView(file: file, fallbackActions: _fallback);
      case 'woff' || 'woff2':
        return FileCard(file: file, note: 'Cette police ne peut pas être affichée.', actions: _fallback);
      case '7z' || 'rar':
        return FileCard(file: file, note: 'Ce type de fichier compressé ne s’ouvre pas encore ici.', actions: _fallback);
      case 'exe' || 'msi' || 'dmg' || 'deb' || 'rpm' || 'appimage':
        return FileCard(
          file: file,
          note: 'Application pour ordinateur : elle ne s’installe pas sur Android.',
          actions: _fallback,
        );
      case 'mbox':
        return TextView(file: file, ext: 'txt', openAttachment: _openChild);
    }
    if (isBrowsableArchive('x.$ext')) {
      final android = const {'xapk', 'apks', 'apkm', 'aab'}.contains(ext);
      return ArchiveView(
        file: file,
        openEntry: _openChild,
        fallbackActions: _fallback,
        header: android
            ? const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('Application en plusieurs morceaux : ouvre le morceau principal pour l’installer.'),
              )
            : null,
      );
    }
    if (const {
      FileKind.text,
      FileKind.subtitle,
      FileKind.code,
      FileKind.data,
      FileKind.table,
      FileKind.contact,
      FileKind.calendar,
      FileKind.email,
    }.contains(kind)) {
      return TextView(file: file, ext: ext, openAttachment: _openChild);
    }
    // Inconnu : texte s'il en a l'air, sinon contenu brut.
    return FutureBuilder<bool>(
      future: () async {
        final raf = await file.open();
        try {
          return looksLikeText(await raf.read(4096));
        } finally {
          await raf.close();
        }
      }(),
      builder: (c, s) {
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        return s.data!
            ? TextView(file: file, ext: 'txt', openAttachment: _openChild)
            : HexView(file: file, note: 'Type de fichier inconnu : voici son contenu tel quel.');
      },
    );
  }
}
