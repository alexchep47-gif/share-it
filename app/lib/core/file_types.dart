import 'package:material_ui/material_ui.dart';

/// Famille d'un fichier selon son extension. Chaque famille a son lecteur
/// intégré ; ce qui n'est reconnu par rien s'ouvre dans le lecteur hexadécimal.
enum FileKind {
  image('Image', Icons.image_rounded),
  video('Vidéo', Icons.movie_rounded),
  audio('Audio', Icons.graphic_eq_rounded),
  text('Texte', Icons.notes_rounded),
  subtitle('Sous-titres', Icons.subtitles_rounded),
  code('Programme', Icons.code_rounded),
  data('Données', Icons.data_object_rounded),
  table('Tableau', Icons.table_chart_rounded),
  pdf('PDF', Icons.picture_as_pdf_rounded),
  document('Document', Icons.description_rounded),
  presentation('Présentation', Icons.slideshow_rounded),
  ebook('Livre', Icons.menu_book_rounded),
  archive('Fichier compressé', Icons.folder_zip_rounded),
  app('Application', Icons.android_rounded),
  contact('Contact', Icons.contact_page_rounded),
  calendar('Agenda', Icons.event_rounded),
  email('E-mail', Icons.mail_rounded),
  font('Police', Icons.font_download_rounded),
  other('Fichier', Icons.insert_drive_file_rounded);

  const FileKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _groups = <FileKind, String>{
  FileKind.image: 'jpg jpeg jfif png gif webp bmp dib heic heif avif ico wbmp svg svgz tif tiff dng',
  FileKind.video: 'mp4 m4v mov mkv webm 3gp 3g2 avi ts mts m2ts flv wmv mpeg mpg ogv divx vob f4v',
  FileKind.audio: 'mp3 wav ogg oga opus m4a m4b aac flac amr awb mid midi wma aif aiff mka weba ape',
  FileKind.text: 'txt text md markdown log rtf ini conf cfg nfo readme me license m3u m3u8 pls cue env properties',
  FileKind.subtitle: 'srt vtt sub ass ssa sbv',
  FileKind.code:
      'html htm xhtml css scss less js mjs ts tsx jsx dart py java kt kts swift c cpp cc h hpp m cs go rs php rb pl '
      'lua sh bash zsh sql gradle bat cmd ps1 r scala groovy vue svelte asm makefile dockerfile',
  FileKind.data: 'json jsonl geojson xml yaml yml toml plist gpx kml',
  FileKind.table: 'csv tsv xlsx xlsm xls ods numbers',
  FileKind.pdf: 'pdf',
  FileKind.document: 'doc docx docm dotx dot odt ott wps pages',
  FileKind.presentation: 'ppt pptx pptm pps ppsx odp key',
  FileKind.ebook: 'epub mobi azw azw3 prc fb2',
  FileKind.archive: 'zip rar 7z tar gz tgz bz2 tbz2 tbz xz txz zst tzst jar xapk apks apkm ipa aab',
  FileKind.app: 'apk exe msi dmg deb rpm appimage',
  FileKind.contact: 'vcf vcard',
  FileKind.calendar: 'ics ical ifb',
  FileKind.email: 'eml msg mbox',
  FileKind.font: 'ttf otf ttc woff woff2',
};

final Map<String, FileKind> _byExt = {
  for (final e in _groups.entries)
    for (final ext in e.value.split(' '))
      if (ext.isNotEmpty) ext: e.key,
};

String extensionOf(String name) {
  final slash = name.lastIndexOf(RegExp(r'[\\/]'));
  final base = slash >= 0 ? name.substring(slash + 1) : name;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return '';
  return base.substring(dot + 1).toLowerCase();
}

/// Vrai si l'extension est connue de l'app.
bool isKnownExtension(String ext) => _byExt.containsKey(ext);

FileKind kindOfExtension(String ext) => _byExt[ext] ?? FileKind.other;

FileKind kindOf(String name) => kindOfExtension(extensionOf(name));

/// Archives que l'app sait ouvrir elle-même.
bool isBrowsableArchive(String name) => const {
  'zip',
  'jar',
  'xapk',
  'apks',
  'apkm',
  'ipa',
  'aab',
  'tar',
  'gz',
  'tgz',
  'bz2',
  'tbz2',
  'tbz',
  'xz',
  'txz',
  'zst',
  'tzst',
}.contains(extensionOf(name));

/// Paquet Android installable directement.
bool isInstallableApk(String name) => extensionOf(name) == 'apk';
