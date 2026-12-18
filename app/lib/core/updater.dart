import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';

import 'protocol.dart';
import 'storage.dart';

/// Adresse du manifeste OTA (`version.json`), fixée au build par la CI.
const kUpdateUrl = String.fromEnvironment('UPDATE_URL');

/// Mise à jour décrite par `version.json` :
/// `{"version":"1.1.0","build":3,"apk":"https://…/share-it.apk","sha256":"…","notes":"…","mandatory":false}`
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.build,
    required this.apkUrl,
    required this.sha256,
    this.notes = '',
    this.mandatory = false,
  });
  final String version;
  final int build;
  final String apkUrl;
  final String sha256;
  final String notes;
  final bool mandatory;

  static UpdateInfo? fromJson(Map<String, dynamic> j) {
    final apk = j['apk'] as String?;
    final sha = j['sha256'] as String?;
    if (apk == null || !apk.startsWith('https://') || sha == null || sha.length != 64) return null;
    return UpdateInfo(
      version: '${j['version']}',
      build: (j['build'] as num?)?.toInt() ?? 0,
      apkUrl: apk,
      sha256: sha.toLowerCase(),
      notes: (j['notes'] as String?) ?? '',
      mandatory: j['mandatory'] == true,
    );
  }
}

/// Mises à jour OTA, en deux couches :
/// - en ligne : `version.json` + APK publiés à chaque release (empreinte SHA-256 vérifiée) ;
/// - hors ligne : un ami à proximité qui a une version plus récente te la transmet.
/// Android refuse toute mise à jour qui n'est pas signée avec la même clé.
class Updater {
  Updater({required this.currentVersion, required this.currentBuild, http.Client? client, this.url = kUpdateUrl})
      : _client = client ?? http.Client();

  final String currentVersion;
  final int currentBuild;
  final String url;
  final http.Client _client;

  /// Renvoie la mise à jour disponible, ou `null` (à jour, hors ligne, non configuré).
  Future<UpdateInfo?> check() async {
    if (url.isEmpty) return null;
    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final info = UpdateInfo.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
      if (info == null) return null;
      return isNewer(info.version, info.build, currentVersion, currentBuild) ? info : null;
    } catch (_) {
      return null; // pas de connexion : l'app continue normalement
    }
  }

  /// Télécharge l'APK et vérifie son empreinte avant de le proposer.
  Future<String> download(UpdateInfo info, {void Function(double)? onProgress, Directory? into}) async {
    final dir = into ?? await Storage.updatesDir();
    final file = File('${dir.path}${Platform.pathSeparator}share-it-${info.build}.apk');
    final res = await _client.send(http.Request('GET', Uri.parse(info.apkUrl)));
    if (res.statusCode != 200) throw Exception('Téléchargement impossible (${res.statusCode})');
    final total = res.contentLength ?? 0;
    final sink = file.openWrite();
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    var got = 0;
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        hasher.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call(got / total);
      }
    } finally {
      await sink.close();
      hasher.close();
    }
    if (digestSink.value.toString() != info.sha256) {
      file.deleteSync();
      throw Exception('Fichier de mise à jour corrompu : installation annulée.');
    }
    return file.path;
  }

  static Future<String?> install(String apkPath) async {
    final r = await OpenFilex.open(apkPath, type: 'application/vnd.android.package-archive');
    return r.type == ResultType.done ? null : r.message;
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
