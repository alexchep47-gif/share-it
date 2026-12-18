import 'package:material_ui/material_ui.dart';

/// Ce que l'app fait d'un fichier selon son extension.
enum FileKind {
  image('Image', Icons.image_rounded),
  video('Vidéo', Icons.movie_rounded),
  audio('Audio', Icons.graphic_eq_rounded),
  text('Texte', Icons.notes_rounded),
  code('Code', Icons.code_rounded),
  data('Données', Icons.data_object_rounded),
  table('Tableau', Icons.table_chart_rounded),
  pdf('PDF', Icons.picture_as_pdf_rounded),
  document('Document', Icons.description_rounded),
  ebook('Livre', Icons.menu_book_rounded),
  archive('Archive', Icons.folder_zip_rounded),
  app('Application', Icons.android_rounded),
  contact('Contact', Icons.contact_page_rounded),
  font('Police', Icons.font_download_rounded),
  other('Fichier', Icons.insert_drive_file_rounded);

  const FileKind(this.label, this.icon);
  final String label;
  final IconData icon;

  /// Lisible directement dans l'app (sinon : « Ouvrir avec »).
  bool get readableInApp => switch (this) {
        image || video || audio || text || code || data || table || archive || app || contact => true,
        _ => false,
      };
}

const _byExt = <String, FileKind>{
  // Images
  'jpg': FileKind.image, 'jpeg': FileKind.image, 'png': FileKind.image, 'gif': FileKind.image,
  'webp': FileKind.image, 'bmp': FileKind.image, 'heic': FileKind.image, 'heif': FileKind.image,
  'avif': FileKind.image, 'ico': FileKind.image, 'wbmp': FileKind.image,
  // Vidéo
  'mp4': FileKind.video, 'm4v': FileKind.video, 'mov': FileKind.video, 'mkv': FileKind.video,
  'webm': FileKind.video, '3gp': FileKind.video, 'avi': FileKind.video, 'ts': FileKind.video,
  'flv': FileKind.video, 'wmv': FileKind.video, 'mpeg': FileKind.video, 'mpg': FileKind.video,
  // Audio
  'mp3': FileKind.audio, 'wav': FileKind.audio, 'ogg': FileKind.audio, 'oga': FileKind.audio,
  'opus': FileKind.audio, 'm4a': FileKind.audio, 'aac': FileKind.audio, 'flac': FileKind.audio,
  'amr': FileKind.audio, 'mid': FileKind.audio, 'midi': FileKind.audio, 'wma': FileKind.audio,
  // Texte
  'txt': FileKind.text, 'md': FileKind.text, 'log': FileKind.text, 'rtf': FileKind.text,
  'srt': FileKind.text, 'vtt': FileKind.text, 'ini': FileKind.text, 'conf': FileKind.text,
  'cfg': FileKind.text, 'nfo': FileKind.text,
  // Code
  'html': FileKind.code, 'htm': FileKind.code, 'css': FileKind.code, 'js': FileKind.code,
  'dart': FileKind.code, 'py': FileKind.code, 'java': FileKind.code,
  'kt': FileKind.code, 'swift': FileKind.code, 'c': FileKind.code, 'cpp': FileKind.code,
  'h': FileKind.code, 'cs': FileKind.code, 'go': FileKind.code, 'rs': FileKind.code,
  'php': FileKind.code, 'rb': FileKind.code, 'sh': FileKind.code, 'sql': FileKind.code,
  'svg': FileKind.code, 'gradle': FileKind.code, 'bat': FileKind.code, 'ps1': FileKind.code,
  // Données
  'json': FileKind.data, 'xml': FileKind.data, 'yaml': FileKind.data, 'yml': FileKind.data,
  'toml': FileKind.data, 'plist': FileKind.data,
  // Tableaux
  'csv': FileKind.table, 'tsv': FileKind.table,
  // Documents
  'pdf': FileKind.pdf,
  'doc': FileKind.document, 'docx': FileKind.document, 'odt': FileKind.document,
  'xls': FileKind.document, 'xlsx': FileKind.document, 'ods': FileKind.document,
  'ppt': FileKind.document, 'pptx': FileKind.document, 'odp': FileKind.document,
  'pages': FileKind.document, 'numbers': FileKind.document, 'key': FileKind.document,
  'epub': FileKind.ebook, 'mobi': FileKind.ebook, 'azw3': FileKind.ebook, 'fb2': FileKind.ebook,
  // Archives
  'zip': FileKind.archive, 'rar': FileKind.archive, '7z': FileKind.archive, 'tar': FileKind.archive,
  'gz': FileKind.archive, 'tgz': FileKind.archive, 'bz2': FileKind.archive, 'xz': FileKind.archive,
  // Applications
  'apk': FileKind.app, 'apks': FileKind.app, 'xapk': FileKind.app, 'aab': FileKind.app,
  'ipa': FileKind.app, 'exe': FileKind.app, 'msi': FileKind.app, 'dmg': FileKind.app,
  'deb': FileKind.app, 'appimage': FileKind.app, 'jar': FileKind.app,
  // Divers
  'vcf': FileKind.contact, 'vcard': FileKind.contact,
  'ttf': FileKind.font, 'otf': FileKind.font, 'woff': FileKind.font, 'woff2': FileKind.font,
};

String extensionOf(String name) {
  final slash = name.lastIndexOf(RegExp(r'[\\/]'));
  final base = slash >= 0 ? name.substring(slash + 1) : name;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return '';
  return base.substring(dot + 1).toLowerCase();
}

FileKind kindOf(String name) => _byExt[extensionOf(name)] ?? FileKind.other;

/// Archives que l'app sait lister elle-même.
bool isBrowsableArchive(String name) =>
    const {'zip', 'tar', 'gz', 'tgz', 'jar'}.contains(extensionOf(name));

/// Paquet Android installable directement.
bool isInstallableApk(String name) => extensionOf(name) == 'apk';
