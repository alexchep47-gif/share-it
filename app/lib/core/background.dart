import 'native.dart';

/// Ce qu'affiche la notification d'un transfert en cours.
class TransferNotice {
  const TransferNotice({required this.title, required this.text, this.progress});
  final String title;

  /// Première ligne : visible notification repliée ; les suivantes quand on la déplie.
  final String text;
  final double? progress;
}

/// Garde le transfert actif quand on quitte l'application, et le montre dans la
/// barre de notifications. Les mises à jour sont espacées (1 par seconde au plus) :
/// Android ignore de toute façon celles qui arrivent plus vite.
class BackgroundTransfer {
  BackgroundTransfer._();

  static Object? _owner;
  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  static String _lastKey = '';

  /// Délai minimal entre deux mises à jour de la notification.
  static const interval = Duration(milliseconds: 900);

  /// [owner] : l'écran qui transfère. [force] : changement important (fichier terminé…).
  static Future<void> update(Object owner, TransferNotice n, {bool force = false}) async {
    _owner = owner;
    final now = DateTime.now();
    final key = '${n.title}|${n.text}';
    if (!force && now.difference(_last) < interval) return;
    if (!force && key == _lastKey && n.progress == null) return;
    _last = now;
    _lastKey = key;
    try {
      await Native.backgroundProgress(n.title, n.text, n.progress);
    } catch (_) {}
  }

  /// Prévient d'un transfert fini sans arrêter les autres.
  static Future<void> alert(String title, String text) async {
    try {
      await Native.backgroundAlert(title, text);
    } catch (_) {}
  }

  /// Fin : arrête le service, et prévient l'utilisateur si [title] est donné.
  static Future<void> finish(Object owner, {String? title, String? text}) async {
    // Un autre transfert a pris la main : on ne coupe pas le sien.
    if (_owner != null && !identical(_owner, owner)) return;
    _owner = null;
    _lastKey = '';
    _last = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      await Native.backgroundDone(title, text);
    } catch (_) {}
  }
}

String plural(int n, String one, [String? many]) => '$n ${n > 1 ? (many ?? '${one}s') : one}';
