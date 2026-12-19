import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/history.dart';
import '../core/peer_client.dart';
import '../core/updater.dart';

/// État global : nom de l'appareil, thème, version, mise à jour disponible.
/// Pas de compte, pas de serveur : tout reste sur l'appareil.
class AppState extends ChangeNotifier {
  AppState(this._prefs, {required this.version, required this.build}) {
    var name = _prefs.getString('deviceName');
    if (name == null || name.trim().isEmpty) {
      const animals = ['Lynx', 'Panda', 'Koala', 'Faucon', 'Renard', 'Loutre', 'Colibri', 'Manchot', 'Zèbre', 'Lama'];
      name = '${animals[Random().nextInt(animals.length)]} ${100 + Random().nextInt(900)}';
      _prefs.setString('deviceName', name);
    }
    _deviceName = name;
    PeerSession.clientName = name;
    _themeMode = ThemeMode.values.firstWhere((m) => m.name == _prefs.getString('theme'), orElse: () => ThemeMode.dark);
  }

  static Future<AppState> load() async {
    final prefs = await SharedPreferences.getInstance();
    var version = '1.0.0';
    var build = 1;
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.version;
      build = int.tryParse(info.buildNumber) ?? 1;
    } catch (_) {}
    return AppState(prefs, version: version, build: build);
  }

  final SharedPreferences _prefs;

  /// Historique des transferts envoyés et reçus.
  late final TransferHistory history = TransferHistory(_prefs);
  final String version;
  final int build;
  late String _deviceName;
  late ThemeMode _themeMode;
  UpdateInfo? _update;
  int _filesVersion = 0;

  String get deviceName => _deviceName;
  ThemeMode get themeMode => _themeMode;
  UpdateInfo? get update => _update;

  /// Incrémenté quand des fichiers sont reçus : la liste se recharge.
  int get filesVersion => _filesVersion;

  Future<void> setDeviceName(String name) async {
    final n = name.trim();
    if (n.isEmpty || n.length > 40) return;
    _deviceName = n;
    PeerSession.clientName = n;
    await _prefs.setString('deviceName', n);
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode m) async {
    _themeMode = m;
    await _prefs.setString('theme', m.name);
    notifyListeners();
  }

  void filesChanged() {
    _filesVersion++;
    notifyListeners();
  }

  /// Vérifie en silence s'il existe une mise à jour (si internet est disponible).
  Future<UpdateInfo?> checkForUpdate({Updater? updater}) async {
    final u = await (updater ?? Updater(currentVersion: version, currentBuild: build)).check();
    _update = u;
    notifyListeners();
    return u;
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
