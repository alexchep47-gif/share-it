import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'protocol.dart';

/// Fichier local proposé à l'envoi.
class HostFile {
  HostFile({required this.id, required this.name, required this.path, required this.size, this.isApp = false});
  final String id;
  final String name;
  final String path;
  final int size;
  final bool isApp;
}

/// Progression vue par l'expéditeur, pour un destinataire.
class PeerProgress {
  PeerProgress(this.address);
  final String address;

  /// Nom choisi par l'autre téléphone (vide s'il ne l'a pas donné).
  String name = '';
  final Map<String, int> sentByFile = {};
  bool finished = false;

  /// Envoi annulé par moi (l'expéditeur).
  bool cancelled = false;

  /// Réception annulée par l'autre téléphone.
  bool cancelledByPeer = false;
  final DateTime startedAt = DateTime.now();
  DateTime lastSeen = DateTime.now();

  bool get stopped => finished || cancelled || cancelledByPeer;

  /// Dernier fichier demandé : celui qui est en cours d'envoi.
  String? current;

  /// Encore en train de recevoir (ou connecté depuis peu).
  bool get active => !stopped && DateTime.now().difference(lastSeen).inSeconds < 30;

  /// Fichiers entièrement envoyés à ce téléphone.
  int filesDone(List<HostFile> files) => finished ? files.length : files.where((f) => (sentByFile[f.id] ?? 0) >= f.size).length;

  int get sent => sentByFile.values.fold(0, (a, b) => a + b);
}

final _rng = Random.secure();
String randomToken([int length = 32]) {
  const chars = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  return List.generate(length, (_) => chars[_rng.nextInt(chars.length)]).join();
}

String _pin() => (1000 + _rng.nextInt(9000)).toString();

bool _sameToken(String a, String b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return d == 0;
}

/// Petit serveur HTTP local qui sert les fichiers aux appareils à proximité.
/// Aucun serveur distant, aucun compte : tout passe par le réseau local
/// (point d'accès créé par l'app ou Wi-Fi partagé).
class TransferHost {
  TransferHost({
    required this.deviceName,
    required this.files,
    required this.appVersion,
    required this.appBuild,
    this.ownApkPath,
    this.port = 0,
    this.enableBeacon = true,
  });

  final String deviceName;
  final List<HostFile> files;
  final String appVersion;
  final int appBuild;
  final String? ownApkPath;
  final int port;
  final bool enableBeacon;

  final String token = randomToken();
  final String sessionId = randomToken(10);
  String _pinCode = _pin();
  int _badPins = 0;

  HttpServer? _server;
  RawDatagramSocket? _beaconSocket;
  Timer? _beaconTimer;
  final peers = <String, PeerProgress>{};
  final _changes = StreamController<void>.broadcast();

  /// Code à 4 chiffres pour se connecter sans QR code.
  String get pin => _pinCode;
  int get boundPort => _server?.port ?? 0;
  int get totalSize => files.fold(0, (a, f) => a + f.size);
  Stream<void> get changes => _changes.stream;

  /// Téléphones en train de recevoir.
  int get activePeers => peers.values.where((p) => p.active).length;

  /// Avec beaucoup de téléphones, chacun ouvre moins de connexions : le Wi-Fi est
  /// partagé équitablement et ne s'étouffe pas sous des dizaines de connexions.
  (int, int) get _plan {
    final n = activePeers;
    if (n <= 2) return (4, 3);
    if (n <= 4) return (2, 2);
    return (1, 2);
  }

  OfferInfo get offer => OfferInfo(
    connections: _plan.$1,
    parallelFiles: _plan.$2,
    deviceName: deviceName,
    files: files.map((f) => OfferedFile(id: f.id, name: f.name, size: f.size, isApp: f.isApp)).toList(),
    appVersion: appVersion,
    appBuild: appBuild,
    canShareApp: ownApkPath != null,
    appSize: ownApkPath == null ? 0 : (File(ownApkPath!).existsSync() ? File(ownApkPath!).lengthSync() : 0),
  );

  Future<void> start() async {
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
    server.idleTimeout = const Duration(minutes: 2);
    _server = server;
    server.listen((req) {
      _handle(req).catchError((Object _) {
        try {
          req.response.statusCode = 500;
          req.response.close();
        } catch (_) {}
      });
    });
    if (enableBeacon) await _startBeacon();
  }

  Future<void> stop() async {
    _beaconTimer?.cancel();
    _beaconSocket?.close();
    await _server?.close(force: true);
    _server = null;
    await _changes.close();
  }

  /// Adresses IPv4 locales de l'appareil (Wi-Fi, point d'accès…).
  static Future<List<String>> localAddresses() async {
    final out = <String>[];
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      // Les interfaces de point d'accès d'abord : c'est par là que passent les invités.
      ifs.sort((a, b) => _rank(a.name).compareTo(_rank(b.name)));
      for (final i in ifs) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !a.address.startsWith('169.254.')) out.add(a.address);
        }
      }
    } catch (_) {}
    return out;
  }

  static int _rank(String name) {
    final n = name.toLowerCase();
    if (n.contains('ap') || n.contains('swlan') || n.contains('softap') || n.contains('p2p')) return 0;
    if (n.startsWith('wlan')) return 1;
    if (n.startsWith('eth')) return 2;
    if (n.startsWith('rmnet') || n.startsWith('ccmni') || n.startsWith('tun')) return 9;
    return 5;
  }

  Future<void> _startBeacon() async {
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      _beaconSocket = socket;
      final beacon = Beacon(deviceName: deviceName, port: boundPort, sessionId: sessionId, fileCount: files.length);
      void send() async {
        final targets = {'255.255.255.255'};
        for (final a in await localAddresses()) {
          final p = a.split('.');
          if (p.length == 4) targets.add('${p[0]}.${p[1]}.${p[2]}.255');
        }
        for (final t in targets) {
          try {
            socket.send(beacon.encode(), InternetAddress(t), kDiscoveryPort);
          } catch (_) {}
        }
      }

      send();
      _beaconTimer = Timer.periodic(const Duration(seconds: 1), (_) => send());
    } catch (_) {
      // Pas de diffusion possible : le QR code et le code PIN restent disponibles.
    }
  }

  void _json(HttpRequest req, int status, Object body) {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..headers.set('Cache-Control', 'no-store')
      ..headers.set('X-Content-Type-Options', 'nosniff')
      ..write(jsonEncode(body));
    req.response.close();
  }

  bool _authorized(HttpRequest req) {
    final t = req.headers.value('x-share-token') ?? req.uri.queryParameters['t'] ?? '';
    return _sameToken(t, token);
  }

  PeerProgress _peer(HttpRequest req) {
    final ip = req.connectionInfo?.remoteAddress.address ?? '?';
    final p = peers.putIfAbsent(ip, () => PeerProgress(ip));
    p.lastSeen = DateTime.now();
    final name = req.headers.value('x-share-name');
    if (name != null && name.isNotEmpty) {
      try {
        p.name = Uri.decodeComponent(name).trim();
        if (p.name.length > 40) p.name = p.name.substring(0, 40);
      } catch (_) {}
    }
    return p;
  }

  /// Arrête l'envoi vers un téléphone : ses téléchargements en cours sont coupés.
  void cancelPeer(String address) {
    final p = peers[address];
    if (p == null || p.finished) return;
    p.cancelled = true;
    _notify();
  }

  DateTime _lastNotify = DateTime(2000);

  /// Prévient l'écran. Pendant un transfert, au plus ~8 fois par seconde :
  /// redessiner l'écran à chaque morceau reçu ralentit nettement les petits téléphones.
  void _notify({bool force = true}) {
    if (_changes.isClosed) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastNotify).inMilliseconds < 120) return;
    _lastNotify = now;
    _changes.add(null);
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    if (req.method == 'GET' && path == '/ping') return _json(req, 200, {'app': 'share-it', 'name': deviceName});

    if (req.method == 'POST' && path == '/pair') {
      if (_badPins >= 5) return _json(req, 429, {'error': 'Trop d’essais. Un nouveau code a été généré.'});
      final body = await utf8.decoder.bind(req).take(1).join().timeout(const Duration(seconds: 5), onTimeout: () => '');
      String pin = '';
      try {
        pin = '${(jsonDecode(body) as Map)['pin']}';
      } catch (_) {}
      if (!_sameToken(pin, _pinCode)) {
        _badPins++;
        if (_badPins >= 5) {
          _pinCode = _pin();
          _badPins = 0;
          _notify();
        }
        return _json(req, 401, {'error': 'Code incorrect'});
      }
      _badPins = 0;
      return _json(req, 200, {'token': token});
    }

    if (!_authorized(req)) return _json(req, 401, {'error': 'Accès refusé'});

    // Au plus [kMaxPeers] téléphones à la fois : au-delà, le débit de chacun s'effondre.
    final ip = req.connectionInfo?.remoteAddress.address ?? '?';
    final known = peers[ip];
    if ((known == null || !known.active) && activePeers >= kMaxPeers) {
      return _json(req, 503, {'error': kTooManyPeers});
    }

    if (req.method == 'GET' && path == '/info') {
      // Un téléphone qui revient après avoir tout reçu ou annulé : nouveau transfert.
      final old = peers[ip];
      if (old != null && (old.finished || old.cancelledByPeer)) peers[ip] = PeerProgress(ip);
      _peer(req);
      _notify();
      return _json(req, 200, offer.toJson());
    }

    if (req.method == 'POST' && path == '/cancel') {
      _peer(req).cancelledByPeer = true;
      _notify();
      return _json(req, 200, {'ok': true});
    }

    if (req.method == 'POST' && path == '/done') {
      _peer(req).finished = true;
      _notify();
      return _json(req, 200, {'ok': true});
    }

    if ((req.method == 'GET' || req.method == 'HEAD') && (path.startsWith('/file/') || path == '/app.apk')) {
      HostFile? f;
      if (path == '/app.apk') {
        if (ownApkPath == null) return _json(req, 404, {'error': 'Indisponible'});
        final file = File(ownApkPath!);
        f = HostFile(id: '_app', name: 'Share it.apk', path: ownApkPath!, size: file.lengthSync());
      } else {
        final id = path.substring(6);
        for (final x in files) {
          if (x.id == id) f = x;
        }
      }
      if (f == null) return _json(req, 404, {'error': 'Fichier introuvable'});
      if (_peer(req).cancelled) return _json(req, 403, {'error': kCancelledBySender});
      return _serveFile(req, f);
    }

    return _json(req, 404, {'error': 'Introuvable'});
  }

  Future<void> _serveFile(HttpRequest req, HostFile f) async {
    final file = File(f.path);
    if (!file.existsSync()) return _json(req, 410, {'error': 'Fichier plus disponible'});
    final size = file.lengthSync();
    var start = 0, end = size - 1;
    final range = req.headers.value('range');
    final res = req.response;
    if (range != null) {
      final m = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range.trim());
      if (m == null) return _json(req, 416, {'error': 'Le transfert a échoué. Réessaie.'});
      start = int.parse(m.group(1)!);
      if (m.group(2)!.isNotEmpty) end = min(int.parse(m.group(2)!), size - 1);
      if (start >= size || start > end) {
        res.headers.set('Content-Range', 'bytes */$size');
        return _json(req, 416, {'error': 'Le transfert a échoué. Réessaie.'});
      }
      res.statusCode = 206;
      res.headers.set('Content-Range', 'bytes $start-$end/$size');
    } else {
      res.statusCode = 200;
    }
    final ascii = f.name.replaceAll(RegExp(r'[^\x20-\x7E]'), '_').replaceAll('"', '');
    res.headers
      ..contentType = ContentType.binary
      ..contentLength = end - start + 1
      ..set('Accept-Ranges', 'bytes')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Content-Disposition', 'attachment; filename="$ascii"; filename*=UTF-8\'\'${Uri.encodeComponent(f.name)}');
    if (req.method == 'HEAD') return res.close();

    final peer = _peer(req);
    peer.sentByFile.putIfAbsent(f.id, () => 0);
    peer.current = f.name;
    // Lecture par gros blocs (1 Mo) : beaucoup moins d'allers-retours qu'avec
    // les blocs de 64 Ko par défaut, et la mémoire reste plate même pour des Go.
    try {
      await res.addStream(
        readBlocks(file, start, end + 1).map((chunk) {
          if (peer.cancelled) throw const HttpException('annulé');
          // Plusieurs morceaux d'un même fichier partent en parallèle : on additionne.
          peer.sentByFile[f.id] = min(size, peer.sentByFile[f.id]! + chunk.length);
          peer.lastSeen = DateTime.now();
          _notify(force: false);
          return chunk;
        }),
      );
    } catch (_) {
      // Envoi annulé ou connexion coupée : on ferme sans attendre.
      _notify();
      try {
        await res.close();
      } catch (_) {}
      return;
    }
    _notify();
    await res.close();
  }
}

/// Taille des blocs lus sur le disque et envoyés sur le réseau.
const kBlockSize = 1 << 20;

/// Lit [file] de [start] (inclus) à [end] (exclu) par blocs de [kBlockSize].
Stream<List<int>> readBlocks(File file, int start, int end) async* {
  final raf = await file.open();
  try {
    await raf.setPosition(start);
    var left = end - start;
    while (left > 0) {
      final b = await raf.read(min(left, kBlockSize));
      if (b.isEmpty) break;
      left -= b.length;
      yield b;
    }
  } finally {
    await raf.close();
  }
}
