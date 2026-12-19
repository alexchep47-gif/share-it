import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

import 'native.dart';

/// Autorisations demandées au bon moment, avec la raison expliquée à l'écran.
class Perms {
  /// Créer un point d'accès : localisation (Android 8–12) ou appareils Wi-Fi à proximité (13+).
  static Future<bool> hotspot() async {
    if (!Platform.isAndroid) return false;
    final sdk = await Native.sdk();
    final p = sdk >= 33 ? Permission.nearbyWifiDevices : Permission.locationWhenInUse;
    final s = await p.request();
    return s.isGranted || s.isLimited;
  }

  static Future<bool> camera() async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    final s = await Permission.camera.request();
    return s.isGranted;
  }

  /// Notifications (Android 13+) : voir l'avancement quand on quitte l'app.
  /// Un refus ne bloque rien : le transfert continue, sans notification visible.
  static Future<void> notifications() async {
    if (!Platform.isAndroid) return;
    try {
      if (await Native.sdk() >= 33) await Permission.notification.request();
    } catch (_) {}
  }

  static Future<void> openSettings() => openAppSettings();
}
