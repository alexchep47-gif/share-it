import 'dart:io';

import 'package:flutter/services.dart';

class HotspotInfo {
  const HotspotInfo(this.ssid, this.passphrase, this.security);
  final String ssid;
  final String passphrase;
  final String security;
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

  static Future<HotspotInfo?> startHotspot() async {
    final m = await _call<Map<Object?, Object?>>('startHotspot');
    if (m == null) return null;
    return HotspotInfo('${m['ssid']}', '${m['passphrase']}', '${m['security']}');
  }

  static Future<void> stopHotspot() => _call<bool>('stopHotspot');

  static Future<bool> joinWifi(String ssid, String passphrase, String security) async =>
      await _call<bool>('joinWifi', {'ssid': ssid, 'passphrase': passphrase, 'security': security}) ?? false;

  static Future<void> leaveWifi() => _call<bool>('leaveWifi');

  static Future<String?> ownApk() => _call<String>('ownApk');

  static Future<void> multicast(bool on) => _call<bool>('multicast', {'on': on});

  static Future<void> keepScreenOn(bool on) => _call<bool>('keepScreenOn', {'on': on});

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
}
