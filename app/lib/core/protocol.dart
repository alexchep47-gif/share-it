import 'dart:convert';

import 'file_types.dart';

/// Version du protocole de transfert entre deux appareils.
const kProtocolVersion = 1;

/// Port UDP des annonces « appareil à proximité ».
const kDiscoveryPort = 47823;

/// Fichier proposé par l'appareil qui envoie.
class OfferedFile {
  const OfferedFile({required this.id, required this.name, required this.size, this.isApp = false});
  final String id;
  final String name;
  final int size;

  /// Application installée envoyée en .apk.
  final bool isApp;

  FileKind get kind => kindOf(name);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'size': size, if (isApp) 'app': true};

  factory OfferedFile.fromJson(Map<String, dynamic> j) =>
      OfferedFile(id: j['id'] as String, name: j['name'] as String, size: j['size'] as int, isApp: j['app'] == true);
}

/// Ce que l'expéditeur annonce au destinataire une fois connecté.
class OfferInfo {
  const OfferInfo({
    required this.deviceName,
    required this.files,
    required this.appVersion,
    required this.appBuild,
    required this.canShareApp,
    this.appSize = 0,
    this.connections = 4,
    this.parallelFiles = 3,
  });

  final String deviceName;
  final List<OfferedFile> files;
  final String appVersion;
  final int appBuild;

  /// L'expéditeur peut fournir son propre APK (mise à jour hors ligne).
  final bool canShareApp;
  final int appSize;

  /// Conseillé par l'expéditeur selon le nombre de téléphones servis en même temps :
  /// connexions par gros fichier, et fichiers reçus à la fois.
  final int connections;
  final int parallelFiles;

  int get totalSize => files.fold(0, (a, f) => a + f.size);

  Map<String, Object?> toJson() => {
    'v': kProtocolVersion,
    'name': deviceName,
    'files': files.map((f) => f.toJson()).toList(),
    'appVersion': appVersion,
    'appBuild': appBuild,
    'canShareApp': canShareApp,
    'appSize': appSize,
    'conn': connections,
    'par': parallelFiles,
  };

  factory OfferInfo.fromJson(Map<String, dynamic> j) => OfferInfo(
    deviceName: j['name'] as String,
    files: (j['files'] as List).map((f) => OfferedFile.fromJson(f as Map<String, dynamic>)).toList(),
    appVersion: (j['appVersion'] as String?) ?? '0.0.0',
    appBuild: (j['appBuild'] as int?) ?? 0,
    canShareApp: j['canShareApp'] == true,
    appSize: (j['appSize'] as int?) ?? 0,
    connections: ((j['conn'] as int?) ?? 4).clamp(1, 8),
    parallelFiles: ((j['par'] as int?) ?? 3).clamp(1, 6),
  );
}

/// Contenu du QR code affiché par l'expéditeur.
///
/// `shareit://c?h=192.168.1.4,10.0.0.2&p=8765&t=<jeton>&n=<nom>&s=<wifi>&k=<clé>&w=<sécurité>`
class ConnectTicket {
  const ConnectTicket({
    required this.hosts,
    required this.port,
    required this.token,
    required this.deviceName,
    this.ssid,
    this.passphrase,
    this.security = 'WPA2',
    this.band = '',
  });

  final List<String> hosts;
  final int port;
  final String token;
  final String deviceName;

  /// Point d'accès créé par l'expéditeur (facultatif).
  final String? ssid;
  final String? passphrase;
  final String security;

  /// « 5 » quand le réseau de l'expéditeur est en 5 GHz (mode rapide).
  final String band;

  bool get hasHotspot => ssid != null && ssid!.isNotEmpty;

  String encode() => Uri(
    scheme: 'shareit',
    host: 'c',
    queryParameters: {
      'h': hosts.join(','),
      'p': '$port',
      't': token,
      'n': deviceName,
      if (hasHotspot) 's': ssid!,
      if (hasHotspot && passphrase != null) 'k': passphrase!,
      if (hasHotspot) 'w': security,
      if (hasHotspot && band.isNotEmpty) 'b': band,
    },
  ).toString();

  static ConnectTicket? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'shareit') return null;
    final q = uri.queryParameters;
    final port = int.tryParse(q['p'] ?? '');
    final token = q['t'] ?? '';
    final hosts = (q['h'] ?? '').split(',').where((h) => h.isNotEmpty).toList();
    if (port == null || port <= 0 || port > 65535 || token.length < 16 || hosts.isEmpty) return null;
    return ConnectTicket(
      hosts: hosts,
      port: port,
      token: token,
      deviceName: q['n'] ?? 'Appareil',
      ssid: q['s'],
      passphrase: q['k'],
      security: q['w'] ?? 'WPA2',
      band: q['b'] ?? '',
    );
  }
}

/// Annonce UDP envoyée en boucle par l'expéditeur.
class Beacon {
  const Beacon({required this.deviceName, required this.port, required this.sessionId, required this.fileCount});
  final String deviceName;
  final int port;
  final String sessionId;
  final int fileCount;

  List<int> encode() => utf8.encode(
    jsonEncode({'app': 'share-it', 'v': kProtocolVersion, 'name': deviceName, 'port': port, 'sid': sessionId, 'n': fileCount}),
  );

  static Beacon? tryDecode(List<int> data) {
    try {
      final j = jsonDecode(utf8.decode(data));
      if (j is! Map || j['app'] != 'share-it') return null;
      return Beacon(
        deviceName: '${j['name']}',
        port: j['port'] as int,
        sessionId: '${j['sid']}',
        fileCount: (j['n'] as int?) ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Nettoie un nom de fichier reçu : jamais de chemin, jamais de caractère piège.
String sanitizeFileName(String raw) {
  var name = raw.split(RegExp(r'[\\/]')).last;
  name = name.replaceAll(RegExp(r'[\x00-\x1F\x7F"<>|:*?]'), '_').trim();
  while (name.startsWith('.')) {
    name = name.substring(1);
  }
  if (name.isEmpty) name = 'fichier';
  if (name.length > 150) {
    final ext = extensionOf(name);
    name = ext.isEmpty ? name.substring(0, 150) : '${name.substring(0, 140)}.$ext';
  }
  return name;
}

/// Compare deux versions « 1.2.3 » + numéro de build.
bool isNewer(String version, int build, String thanVersion, int thanBuild) {
  if (build != thanBuild && build > 0 && thanBuild > 0) return build > thanBuild;
  List<int> parts(String v) => v.split(RegExp(r'[.+-]')).map((s) => int.tryParse(s) ?? 0).toList();
  final a = parts(version), b = parts(thanVersion);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Message reçu par l'autre téléphone quand l'expéditeur annule.
const kCancelledBySender = 'L’envoi a été annulé par l’expéditeur.';

/// Nombre maximal de téléphones qui reçoivent en même temps.
const kMaxPeers = 10;

const kTooManyPeers = 'Déjà $kMaxPeers téléphones reçoivent ces fichiers. Réessaie quand l’un d’eux a fini.';
