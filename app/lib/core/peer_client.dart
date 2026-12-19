import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

class TransferException implements Exception {
  TransferException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Connexion du destinataire vers l'expéditeur, sur le réseau local.
class PeerSession {
  PeerSession._(this.host, this.port, this.token, this.offer);

  final String host;
  final int port;
  final String token;
  final OfferInfo offer;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 30);
  bool _cancelled = false;

  Uri _uri(String path) => Uri(scheme: 'http', host: host, port: port, path: path);

  static Future<Map<String, dynamic>> _getJson(HttpClient c, Uri uri, {String? token}) async {
    final req = await c.getUrl(uri).timeout(const Duration(seconds: 6));
    if (token != null) req.headers.set('X-Share-Token', token);
    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await utf8.decodeStream(res);
    final j = jsonDecode(body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw TransferException('${j['error'] ?? 'Erreur ${res.statusCode}'}');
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
    throw last ?? TransferException('Appareil injoignable. Vérifie que vous êtes sur le même réseau.');
  }

  /// Se connecte avec l'adresse et le code PIN à 4 chiffres.
  static Future<PeerSession> pair(String host, int port, String pin) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await c.postUrl(Uri(scheme: 'http', host: host, port: port, path: '/pair'));
      req.headers.contentType = ContentType.json;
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
      throw TransferException('Appareil injoignable. Vérifie que vous êtes sur le même réseau.');
    } finally {
      c.close();
    }
  }

  void cancel() {
    _cancelled = true;
    _client.close(force: true);
  }

  /// Télécharge un fichier dans [dir], avec reprise si un `.part` existe.
  /// Renvoie le chemin final.
  Future<String> download(
    OfferedFile f,
    Directory dir, {
    void Function(int received, int total)? onProgress,
    bool appUpdate = false,
  }) async {
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final name = sanitizeFileName(f.name);
    final part = File('${dir.path}${Platform.pathSeparator}.$name.${f.id}.part');
    var have = part.existsSync() ? part.lengthSync() : 0;
    if (have > f.size) {
      part.deleteSync();
      have = 0;
    }
    for (var attempt = 0; ; attempt++) {
      if (_cancelled) throw TransferException('Transfert annulé');
      try {
        final req = await _client.getUrl(_uri(appUpdate ? '/app.apk' : '/file/${f.id}'));
        req.headers.set('X-Share-Token', token);
        if (have > 0) req.headers.set('Range', 'bytes=$have-');
        final res = await req.close();
        if (res.statusCode != 200 && res.statusCode != 206) {
          final body = await utf8.decodeStream(res);
          String msg = 'Erreur ${res.statusCode}';
          try {
            msg = '${(jsonDecode(body) as Map)['error']}';
          } catch (_) {}
          throw TransferException(msg);
        }
        if (res.statusCode == 200) have = 0;
        final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
        var received = have;
        try {
          await for (final chunk in res) {
            if (_cancelled) throw TransferException('Transfert annulé');
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(received, f.size);
          }
        } finally {
          await sink.close();
        }
        have = received;
        if (have < f.size) throw const SocketException('incomplet');
        break;
      } on TransferException {
        rethrow;
      } catch (_) {
        if (_cancelled) throw TransferException('Transfert annulé');
        if (attempt >= 4) throw TransferException('Connexion perdue pendant « ${f.name} ».');
        await Future<void>.delayed(Duration(milliseconds: 600 * (attempt + 1)));
        have = part.existsSync() ? part.lengthSync() : 0; // reprise là où on s'est arrêté
      }
    }
    final target = uniquePath(dir, name);
    await part.rename(target);
    return target;
  }

  Future<void> markDone() async {
    try {
      final req = await _client.postUrl(_uri('/done'));
      req.headers.set('X-Share-Token', token);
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
