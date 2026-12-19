import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'file_types.dart';

class ReceivedFile {
  ReceivedFile(this.file, this.size, this.modified);
  final File file;
  final int size;
  final DateTime modified;
  String get name => file.uri.pathSegments.last;
  FileKind get kind => kindOf(name);
}

/// Dossier des fichiers reçus (dans l'espace de l'app, visible via « Fichiers »).
class Storage {
  static Directory? _cache;

  static Future<Directory> receivedDir() async {
    if (_cache != null) return _cache!;
    Directory? base;
    if (Platform.isAndroid) base = await getExternalStorageDirectory();
    base ??= await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}Reçus');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return _cache = dir;
  }

  static Future<Directory> updatesDir() async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}updates');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// Dossier temporaire où l'on extrait un fichier pour l'afficher
  /// (élément d'une archive, pièce jointe d'un e-mail…).
  static Future<Directory> previewDir() async {
    Directory base;
    try {
      base = await getTemporaryDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final dir = Directory('${base.path}${Platform.pathSeparator}preview');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static Future<List<ReceivedFile>> listReceived() async {
    final dir = await receivedDir();
    final out = <ReceivedFile>[];
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      // Ignore les fichiers cachés (.part en cours) et les dossiers cachés.
      final rel = e.path.substring(dir.path.length);
      if (rel.split(RegExp(r'[\\/]')).any((p) => p.startsWith('.'))) continue;
      final st = await e.stat();
      out.add(ReceivedFile(e, st.size, st.modified));
    }
    out.sort((a, b) => b.modified.compareTo(a.modified));
    return out;
  }
}
