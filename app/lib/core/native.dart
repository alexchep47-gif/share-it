import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class HotspotInfo {
  const HotspotInfo(this.ssid, this.passphrase, this.security, {this.band = ''});
  final String ssid;
  final String passphrase;
  final String security;

  /// « 5 » : groupe Wi-Fi Direct en 5 GHz (mode rapide). Vide : point d'accès local classique.
  final String band;
  bool get isFast => band == '5';
}

class InstalledApp {
  const InstalledApp({
    required this.label,
    required this.package,
    required this.path,
    required this.size,
    this.version,
    this.icon,
    this.split = false,
    this.system = false,
  });
  final String label;
  final String package;
  final String path;
  final int size;
  final String? version;
  final Uint8List? icon;

  /// Application en plusieurs morceaux : ne s'installe pas depuis un seul APK.
  final bool split;
  final bool system;
}

class NativeException implements Exception {
  NativeException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Pont vers la couche native Android (canal « shareit/native »).
class Native {
  static const _ch = MethodChannel('shareit/native');
  static bool get supported => Platform.isAndroid;

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!supported) return null;
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw NativeException(e.message ?? 'Erreur système');
    } on MissingPluginException {
      return null;
    }
  }

  /// [fast] : essaie d'abord un réseau Wi-Fi Direct en 5 GHz, bien plus rapide.
  static Future<HotspotInfo?> startHotspot({bool fast = true}) async {
    final m = await _call<Map<Object?, Object?>>('startHotspot', {'fast': fast});
    if (m == null) return null;
    return HotspotInfo('${m['ssid']}', '${m['passphrase']}', '${m['security']}', band: '${m['band'] ?? ''}');
  }

  /// Le Wi-Fi de ce téléphone capte-t-il la bande 5 GHz ?
  static Future<bool> supports5GHz() async => await _call<bool>('supports5GHz') ?? true;

  static final _opened = StreamController<void>.broadcast();
  static bool _listening = false;

  /// Prévient quand un fichier est ouvert depuis une autre application
  /// alors que Share it est déjà ouvert.
  static Stream<void> get onFileOpened {
    if (!_listening && supported) {
      _listening = true;
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'opened') _opened.add(null);
      });
    }
    return _opened.stream;
  }

  /// Nom du fichier ouvert depuis une autre application (« Ouvrir avec »), s'il y en a un.
  static Future<String?> openedFileName() => _call<String>('openedName');

  /// Copie ce fichier dans Share it et renvoie son chemin.
  static Future<String?> takeOpenedFile() => _call<String>('takeOpened');

  /// « Ouvrir avec » une autre application. `false` : aucune autre application ne sait l'ouvrir.
  static Future<bool?> openElsewhere(String path) => _call<bool>('openElsewhere', {'path': path});

  static Future<void> stopHotspot() => _call<bool>('stopHotspot');

  static Future<bool> joinWifi(String ssid, String passphrase, String security) async =>
      await _call<bool>('joinWifi', {'ssid': ssid, 'passphrase': passphrase, 'security': security}) ?? false;

  static Future<void> leaveWifi() => _call<bool>('leaveWifi');

  static Future<String?> ownApk() => _call<String>('ownApk');

  static Future<void> multicast(bool on) => _call<bool>('multicast', {'on': on});

  static Future<void> keepScreenOn(bool on) => _call<bool>('keepScreenOn', {'on': on});

  /// Notification de transfert en cours (le transfert continue hors de l'app).
  /// [progress] entre 0 et 1, ou null pour une barre sans fin.
  static Future<void> backgroundProgress(String title, String text, double? progress) => _call<bool>('bgProgress', {
    'title': title,
    'text': text,
    'progress': progress == null ? -1 : (progress.clamp(0.0, 1.0) * 1000).round(),
  });

  /// Fin du transfert : arrête le travail en arrière-plan et, si [title] est donné, prévient l'utilisateur.
  static Future<void> backgroundDone([String? title, String? text]) => _call<bool>('bgDone', {'title': title, 'text': text});

  /// Notification « terminé » pendant que d'autres transferts continuent.
  static Future<void> backgroundAlert(String title, String text) => _call<bool>('bgAlert', {'title': title, 'text': text});

  static Future<int> sdk() async => await _call<int>('sdk') ?? 0;

  static Future<List<InstalledApp>> installedApps() async {
    final list = await _call<List<Object?>>('installedApps') ?? const [];
    return list.map((e) {
      final m = (e as Map).cast<Object?, Object?>();
      return InstalledApp(
        label: '${m['label']}',
        package: '${m['package']}',
        path: '${m['path']}',
        size: (m['size'] as num?)?.toInt() ?? 0,
        version: m['version'] as String?,
        icon: m['icon'] as Uint8List?,
        split: m['split'] == true,
        system: m['system'] == true,
      );
    }).toList();
  }

  /// Ouvre un PDF avec le moteur d'Android. Renvoie l'identifiant et la taille de chaque page (en points).
  static Future<PdfDoc?> pdfOpen(String path) async {
    final m = await _call<Map<Object?, Object?>>('pdfOpen', {'path': path});
    if (m == null) return null;
    final sizes = [
      for (final s in (m['sizes'] as List? ?? const []))
        ((s as List)[0] as num).toDouble() / ((s[1] as num).toDouble() == 0 ? 1 : (s[1] as num).toDouble()),
    ];
    return PdfDoc((m['id'] as num).toInt(), sizes);
  }

  /// Image JPEG d'une page, à la largeur demandée (en pixels).
  static Future<Uint8List?> pdfRender(int id, int page, int width) =>
      _call<Uint8List>('pdfRender', {'id': id, 'page': page, 'width': width});

  static Future<void> pdfClose(int id) => _call<bool>('pdfClose', {'id': id});

  static Future<ApkInfo?> apkInfo(String path) async {
    final m = await _call<Map<Object?, Object?>>('apkInfo', {'path': path});
    if (m == null) return null;
    return ApkInfo(
      label: m['label'] as String?,
      package: '${m['package']}',
      version: m['version'] as String?,
      versionCode: (m['versionCode'] as num?)?.toInt(),
      minSdk: (m['minSdk'] as num?)?.toInt(),
      targetSdk: (m['targetSdk'] as num?)?.toInt(),
      permissions: [for (final p in (m['permissions'] as List? ?? const [])) '$p'],
      icon: m['icon'] as Uint8List?,
      installedVersion: m['installedVersion'] as String?,
    );
  }
}

class PdfDoc {
  const PdfDoc(this.id, this.aspectRatios);
  final int id;

  /// Largeur / hauteur de chaque page.
  final List<double> aspectRatios;
  int get pageCount => aspectRatios.length;
}

class ApkInfo {
  const ApkInfo({
    required this.package,
    required this.permissions,
    this.label,
    this.version,
    this.versionCode,
    this.minSdk,
    this.targetSdk,
    this.icon,
    this.installedVersion,
  });
  final String? label;
  final String package;
  final String? version;
  final int? versionCode;
  final int? minSdk;
  final int? targetSdk;
  final List<String> permissions;
  final Uint8List? icon;

  /// Version déjà installée sur ce téléphone (null si absente).
  final String? installedVersion;
}
