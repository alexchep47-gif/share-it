import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';

/// Nombre de connexions parallèles pour un gros fichier.
const kParallelConnections = 4;

/// En dessous de cette taille, une seule connexion suffit.
const kSplitThreshold = 8 << 20;

/// Taille des écritures sur disque.
const kBlockBytes = 1 << 20;

/// Morceau d'un fichier : octets [start, end), déjà reçus jusqu'à [pos].
class _Segment {
  _Segment(this.start, this.end, [int? pos]) : pos = pos ?? start;
  final int start;
  int end;
  int pos;

  static List<_Segment> split(int from, int size, int n) {
    if (size == 0) return [_Segment(0, 0)];
    final left = size - from;
    if (n <= 1 || left < kSplitThreshold) return [_Segment(0, size, from)];
    final step = (left / n).ceil();
    final l = [for (var a = from; a < size; a += step) _Segment(a, a + step > size ? size : a + step)];
    // Le premier morceau couvre aussi ce qui était déjà reçu.
    l[0] = _Segment(0, l[0].end, from);
    return l;
  }

  static int done(List<_Segment> s, int size) => s.fold(0, (a, x) => a + (x.pos - x.start));

  /// Coupe en deux le morceau qui a le plus de reste (s'il vaut la peine).
  static _Segment? steal(List<_Segment> s) {
    _Segment? best;
    for (final x in s) {
      if (best == null || x.end - x.pos > best.end - best.pos) best = x;
    }
    if (best == null || best.end - best.pos < 4 * kBlockBytes) return null;
    final mid = best.pos + ((best.end - best.pos) ~/ 2);
    final tail = _Segment(mid, best.end);
    best.end = mid;
    return tail;
  }

  static String encode(List<_Segment> s) => jsonEncode([
    for (final x in s) [x.start, x.end, x.pos],
  ]);

  static List<_Segment>? load(File plan, int size) {
    try {
      if (!plan.existsSync()) return null;
      final l = (jsonDecode(plan.readAsStringSync()) as List).map((e) {
        final v = (e as List).cast<int>();
        return _Segment(v[0], v[1], v[2]);
      }).toList();
      // Le plan doit couvrir exactement tout le fichier.
      final sorted = List.of(l)..sort((a, b) => a.start.compareTo(b.start));
      var at = 0;
      for (final x in sorted) {
        if (x.start != at || x.pos < x.start || x.pos > x.end) return null;
        at = x.end;
      }
      return at == size ? l : null;
    } catch (_) {
      return null;
    }
  }
}

class TransferException implements Exception {
  TransferException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Connexion du destinataire vers l'expéditeur, sur le réseau local.
class PeerSession {
  PeerSession._(this.host, this.port, this.token, this.offer)
    : connections = offer.connections,
      parallelFiles = offer.parallelFiles;

  final String host;
  final int port;
  final String token;
  final OfferInfo offer;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 30);
  bool _cancelled = false;

  /// Réglages conseillés par l'expéditeur, mis à jour quand d'autres téléphones arrivent.
  int connections;
  int parallelFiles;
  DateTime _lastPlan = DateTime.now();

  /// Redemande à l'expéditeur combien de connexions utiliser (au plus toutes les 3 s).
  Future<void> refreshPlan() async {
    if (_cancelled || DateTime.now().difference(_lastPlan).inSeconds < 3) return;
    _lastPlan = DateTime.now();
    try {
      final o = OfferInfo.fromJson(await _getJson(_client, _uri('/info'), token: token));
      connections = o.connections;
      parallelFiles = o.parallelFiles;
    } catch (_) {}
  }

  /// Nom de ce téléphone, donné à l'expéditeur pour son historique.
  static String clientName = '';

  static void _name(HttpClientRequest req) {
    if (clientName.isNotEmpty) req.headers.set('X-Share-Name', Uri.encodeComponent(clientName));
  }

  Uri _uri(String path) => Uri(scheme: 'http', host: host, port: port, path: path);

  static Future<Map<String, dynamic>> _getJson(HttpClient c, Uri uri, {String? token}) async {
    final req = await c.getUrl(uri).timeout(const Duration(seconds: 6));
    if (token != null) req.headers.set('X-Share-Token', token);
    _name(req);
    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await utf8.decodeStream(res);
    final j = jsonDecode(body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw TransferException('${j['error'] ?? 'L’autre téléphone ne répond pas. Réessaie.'}');
    return j;
  }

  /// Se connecte avec le contenu d'un QR code (essaie chaque adresse annoncée).
  static Future<PeerSession> connect(ConnectTicket t, {int attempts = 3}) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    TransferException? last;
    for (var attempt = 0; attempt < attempts; attempt++) {
      for (final h in t.hosts) {
        try {
          final info = await _getJson(
            c,
            Uri(scheme: 'http', host: h, port: t.port, path: '/info'),
            token: t.token,
          );
          c.close();
          return PeerSession._(h, t.port, t.token, OfferInfo.fromJson(info));
        } on TransferException catch (e) {
          last = e;
        } catch (_) {}
      }
      // Juste après avoir rejoint un point d'accès, le réseau met 1 à 2 s à monter.
      if (attempt < attempts - 1) await Future<void>.delayed(const Duration(seconds: 2));
    }
    c.close();
    throw last ?? TransferException('Impossible de joindre l’autre téléphone. Rapprochez-vous et réessayez.');
  }

  /// Se connecte avec l'adresse et le code PIN à 4 chiffres.
  static Future<PeerSession> pair(String host, int port, String pin) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await c.postUrl(Uri(scheme: 'http', host: host, port: port, path: '/pair'));
      req.headers.contentType = ContentType.json;
      _name(req);
      req.write(jsonEncode({'pin': pin.trim()}));
      final res = await req.close().timeout(const Duration(seconds: 8));
      final j = jsonDecode(await utf8.decodeStream(res)) as Map<String, dynamic>;
      if (res.statusCode != 200) throw TransferException('${j['error'] ?? 'Connexion refusée'}');
      final token = j['token'] as String;
      final info = await _getJson(
        c,
        Uri(scheme: 'http', host: host, port: port, path: '/info'),
        token: token,
      );
      return PeerSession._(host, port, token, OfferInfo.fromJson(info));
    } on TransferException {
      rethrow;
    } catch (_) {
      throw TransferException('Impossible de joindre l’autre téléphone. Rapprochez-vous et réessayez.');
    } finally {
      c.close();
    }
  }

  void cancel() {
    _cancelled = true;
    _client.close(force: true);
  }

  bool get isCancelled => _cancelled;

  /// Annule la réception : prévient l'expéditeur puis coupe les téléchargements.
  Future<void> cancelTransfer() async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await c.postUrl(_uri('/cancel')).timeout(const Duration(seconds: 2));
      req.headers.set('X-Share-Token', token);
      _name(req);
      await (await req.close().timeout(const Duration(seconds: 2))).drain<void>();
    } catch (_) {
      // L'autre téléphone est peut-être déjà parti : on annule quand même.
    } finally {
      c.close(force: true);
      cancel();
    }
  }

  /// Supprime les morceaux déjà reçus d'un fichier dont la réception est annulée.
  static void discardPartial(OfferedFile f, Directory dir) {
    final part = File('${dir.path}${Platform.pathSeparator}.${sanitizeFileName(f.name)}.${f.id}.part');
    for (final file in [part, File('${part.path}.plan')]) {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  /// Télécharge un fichier dans [dir], avec reprise si un `.part` existe.
  /// Les gros fichiers sont découpés en morceaux téléchargés en parallèle sur
  /// plusieurs connexions : le Wi-Fi est bien mieux exploité qu'avec une seule.
  /// Renvoie le chemin final.
  Future<String> download(
    OfferedFile f,
    Directory dir, {
    void Function(int received, int total)? onProgress,
    bool appUpdate = false,
    int? connections,
  }) async {
    final conns = connections ?? this.connections;
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final name = sanitizeFileName(f.name);
    final part = File('${dir.path}${Platform.pathSeparator}.$name.${f.id}.part');
    final plan = File('${part.path}.plan');
    final path = appUpdate ? '/app.apk' : '/file/${f.id}';

    // Reprise : soit un plan de morceaux enregistré, soit un début de fichier continu.
    var segments = _Segment.load(plan, f.size);
    if (segments == null) {
      var have = part.existsSync() ? part.lengthSync() : 0;
      if (have > f.size) have = 0;
      segments = _Segment.split(have, f.size, f.size >= kSplitThreshold ? conns : 1);
      if (have == 0 && part.existsSync()) part.deleteSync();
    }
    final raf = await part.open(mode: FileMode.append);
    var lastReport = DateTime(2000);
    void report({bool force = false}) {
      if (onProgress == null) return;
      final now = DateTime.now();
      if (!force && now.difference(lastReport).inMilliseconds < 100) return;
      lastReport = now;
      onProgress(_Segment.done(segments!, f.size), f.size);
    }

    var lastSave = DateTime.now();
    Future<void> save() async {
      if (segments!.length > 1 || segments.first.start > 0) {
        await plan.writeAsString(_Segment.encode(segments));
      }
    }

    // L'écriture sur disque est sérialisée : un seul RandomAccessFile partagé.
    var writing = Future<void>.value();
    Future<void> write(int at, Uint8List data) {
      final next = writing.then((_) async {
        await raf.setPosition(at);
        await raf.writeFrom(data);
      });
      writing = next;
      return next;
    }

    Future<void> worker(_Segment seg) async {
      for (var attempt = 0; seg.pos < seg.end; attempt++) {
        if (_cancelled) throw TransferException('Transfert annulé');
        try {
          final req = await _client.getUrl(_uri(path));
          req.headers.set('X-Share-Token', token);
          req.headers.set('Range', 'bytes=${seg.pos}-${seg.end - 1}');
          _name(req);
          final res = await req.close();
          if (res.statusCode != 206 && !(res.statusCode == 200 && seg.pos == 0 && seg.end == f.size)) {
            final body = await utf8.decodeStream(res);
            String msg = 'Le transfert a échoué. Réessaie.';
            try {
              msg = '${(jsonDecode(body) as Map)['error']}';
            } catch (_) {}
            throw TransferException(msg);
          }
          // On regroupe les petits paquets réseau en blocs de 1 Mo avant d'écrire.
          final buf = BytesBuilder(copy: false);
          var bufAt = seg.pos;
          Future<void> flush() async {
            if (buf.isEmpty) return;
            final n = buf.length;
            await write(bufAt, buf.takeBytes());
            bufAt += n;
            seg.pos = bufAt;
          }

          await for (final chunk in res) {
            if (_cancelled) throw TransferException('Transfert annulé');
            final room = seg.end - (bufAt + buf.length);
            if (room <= 0) break; // morceau raccourci par un autre travailleur
            buf.add(chunk.length > room ? chunk.sublist(0, room) : chunk);
            if (buf.length >= kBlockBytes) {
              await flush();
              report();
              if (DateTime.now().difference(lastSave).inSeconds >= 2) {
                lastSave = DateTime.now();
                await save();
              }
            }
            if (bufAt + buf.length >= seg.end) break;
          }
          await flush();
          report();
          if (seg.pos < seg.end) throw const SocketException('incomplet');
        } on TransferException {
          rethrow;
        } catch (_) {
          if (_cancelled) throw TransferException('Transfert annulé');
          if (attempt >= 5) throw TransferException('Connexion perdue pendant « ${f.name} ».');
          await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
        }
      }
    }

    // Quand un travailleur a fini, il reprend la moitié du plus gros morceau restant.
    Future<void> runFrom(_Segment first) async {
      var seg = first;
      while (true) {
        await worker(seg);
        final next = _Segment.steal(segments!);
        if (next == null) return;
        segments.add(next);
        seg = next;
      }
    }

    try {
      await Future.wait([
        for (final seg in List.of(segments))
          if (seg.pos < seg.end) runFrom(seg),
      ]);
      await writing;
      if (await raf.length() > f.size) await raf.truncate(f.size);
    } catch (e) {
      try {
        await writing;
      } catch (_) {}
      await raf.close();
      await save().catchError((_) {});
      rethrow;
    }
    await raf.close();
    report(force: true);
    if (plan.existsSync()) plan.deleteSync();
    final target = uniquePath(dir, name);
    await part.rename(target);
    return target;
  }

  Future<void> markDone() async {
    try {
      final req = await _client.postUrl(_uri('/done'));
      req.headers.set('X-Share-Token', token);
      _name(req);
      await (await req.close()).drain<void>();
    } catch (_) {}
  }

  void close() => _client.close(force: true);
}

/// `photo.jpg` existe déjà ? → `photo (1).jpg`.
String uniquePath(Directory dir, String name) {
  final sep = Platform.pathSeparator;
  var path = '${dir.path}$sep$name';
  if (!File(path).existsSync()) return path;
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var i = 1; ; i++) {
    path = '${dir.path}$sep$stem ($i)$ext';
    if (!File(path).existsSync()) return path;
  }
}
