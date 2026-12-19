import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TransferDirection { sent, received }

enum TransferOutcome {
  done('Terminé'),
  cancelled('Annulé'),
  interrupted('Interrompu');

  const TransferOutcome(this.label);
  final String label;
}

/// Un fichier d'un transfert passé.
class HistoryFile {
  const HistoryFile({required this.name, required this.size, this.isApp = false, this.path, this.complete = true});
  final String name;
  final int size;
  final bool isApp;

  /// Où le retrouver sur ce téléphone (fichier reçu, ou fichier d'origine envoyé).
  final String? path;
  final bool complete;

  Map<String, Object?> toJson() => {
    'n': name,
    's': size,
    if (isApp) 'a': true,
    if (path != null) 'p': path,
    if (!complete) 'c': false,
  };

  factory HistoryFile.fromJson(Map<String, dynamic> j) => HistoryFile(
    name: j['n'] as String,
    size: j['s'] as int,
    isApp: j['a'] == true,
    path: j['p'] as String?,
    complete: j['c'] != false,
  );
}

/// Un transfert passé, envoyé ou reçu.
class HistoryEntry {
  HistoryEntry({
    String? id,
    required this.direction,
    required this.peer,
    required this.at,
    required this.files,
    required this.bytes,
    required this.outcome,
    this.duration = Duration.zero,
    this.cancelledByOther = false,
  }) : id = id ?? '${at.microsecondsSinceEpoch}-${peer.hashCode}';

  final String id;
  final TransferDirection direction;

  /// Nom de l'autre téléphone.
  final String peer;
  final DateTime at;
  final List<HistoryFile> files;

  /// Quantité réellement transférée.
  final int bytes;
  final TransferOutcome outcome;
  final Duration duration;

  /// Annulé par l'autre téléphone (et non par moi).
  final bool cancelledByOther;

  int get total => files.fold(0, (a, f) => a + f.size);

  String get statusLabel => outcome == TransferOutcome.cancelled && cancelledByOther ? 'Annulé par $peer' : outcome.label;

  Map<String, Object?> toJson() => {
    'id': id,
    'd': direction.name,
    'p': peer,
    't': at.millisecondsSinceEpoch,
    'f': files.map((f) => f.toJson()).toList(),
    'b': bytes,
    'o': outcome.name,
    if (duration > Duration.zero) 'ms': duration.inMilliseconds,
    if (cancelledByOther) 'x': true,
  };

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
    id: j['id'] as String,
    direction: TransferDirection.values.byName(j['d'] as String),
    peer: j['p'] as String,
    at: DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
    files: (j['f'] as List).map((f) => HistoryFile.fromJson(f as Map<String, dynamic>)).toList(),
    bytes: j['b'] as int,
    outcome: TransferOutcome.values.byName(j['o'] as String),
    duration: Duration(milliseconds: (j['ms'] as int?) ?? 0),
    cancelledByOther: j['x'] == true,
  );
}

/// Historique des transferts, gardé sur le téléphone uniquement.
class TransferHistory extends ChangeNotifier {
  TransferHistory(this._prefs) {
    try {
      final raw = _prefs.getString(_key);
      if (raw != null) {
        _items.addAll((jsonDecode(raw) as List).map((e) => HistoryEntry.fromJson(e as Map<String, dynamic>)));
      }
    } catch (_) {
      // Historique illisible : on repart de zéro plutôt que de bloquer l'app.
    }
  }

  static const _key = 'history';
  static const maxEntries = 300;
  final SharedPreferences _prefs;
  final List<HistoryEntry> _items = [];

  /// Du plus récent au plus ancien.
  List<HistoryEntry> get entries => List.unmodifiable(_items);

  Future<void> add(HistoryEntry e) async {
    _items.insert(0, e);
    if (_items.length > maxEntries) _items.removeRange(maxEntries, _items.length);
    notifyListeners();
    await _save();
  }

  Future<void> remove(String id) async {
    _items.removeWhere((e) => e.id == id);
    notifyListeners();
    await _save();
  }

  Future<void> clear() async {
    _items.clear();
    notifyListeners();
    await _save();
  }

  Future<void> _save() => _prefs.setString(_key, jsonEncode(_items.map((e) => e.toJson()).toList()));
}
