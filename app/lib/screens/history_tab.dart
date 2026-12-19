import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/file_types.dart';
import '../core/history.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'viewer_screen.dart';

enum _Filter { all, sent, received }

/// Historique des transferts envoyés et reçus, gardé sur le téléphone.
class HistoryTab extends StatefulWidget {
  const HistoryTab({super.key});

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  _Filter _filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    final history = AppScope.of(context).history;
    return ListenableBuilder(
      listenable: history,
      builder: (context, _) {
        final all = history.entries;
        final list = switch (_filter) {
          _Filter.all => all,
          _Filter.sent => all.where((e) => e.direction == TransferDirection.sent).toList(),
          _Filter.received => all.where((e) => e.direction == TransferDirection.received).toList(),
        };
        return Constrained(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _chip('Tout', _Filter.all),
                            _chip('Envoyés', _Filter.sent),
                            _chip('Reçus', _Filter.received),
                          ],
                        ),
                      ),
                    ),
                    if (all.isNotEmpty)
                      IconButton(
                        key: const Key('clear-history'),
                        tooltip: 'Effacer l’historique',
                        icon: const Icon(Icons.delete_sweep_outlined),
                        onPressed: () => _confirmClear(history),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? EmptyState(
                        icon: Icons.history_rounded,
                        title: switch (_filter) {
                          _Filter.all => 'Aucun transfert',
                          _Filter.sent => 'Aucun envoi',
                          _Filter.received => 'Aucune réception',
                        },
                        text: 'Tes envois et réceptions apparaîtront ici.',
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: list.length,
                        itemBuilder: (context, i) => _EntryTile(entry: list[i]),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _chip(String label, _Filter f) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      label: Text(label),
      selected: _filter == f,
      onSelected: (_) => setState(() => _filter = f),
      showCheckmark: false,
    ),
  );

  Future<void> _confirmClear(TransferHistory history) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Effacer l’historique ?'),
        content: const Text('Seule la liste est effacée : les fichiers restent sur ton téléphone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Garder')),
          FilledButton(key: const Key('confirm-clear'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Effacer')),
        ],
      ),
    );
    if (ok == true) await history.clear();
  }
}

String _title(HistoryEntry e) => e.direction == TransferDirection.sent ? 'Envoyé à ${e.peer}' : 'Reçu de ${e.peer}';

String _summary(HistoryEntry e) {
  final n = e.files.length;
  final done = e.files.where((f) => f.complete).length;
  final count = e.outcome == TransferOutcome.done || done == n
      ? '$n élément${n > 1 ? 's' : ''}'
      : '$done sur $n élément${n > 1 ? 's' : ''}';
  final size = e.outcome == TransferOutcome.done ? formatBytes(e.total) : '${formatBytes(e.bytes)} / ${formatBytes(e.total)}';
  return '$count · $size';
}

Color _statusColor(HistoryEntry e, ThemeData t) => switch (e.outcome) {
  TransferOutcome.done => Brand.success,
  TransferOutcome.cancelled => Brand.danger,
  TransferOutcome.interrupted => t.colorScheme.onSurfaceVariant,
};

String _fullDate(DateTime d) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)}:${two(d.minute)}';
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry});
  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final e = entry;
    final sent = e.direction == TransferDirection.sent;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
        leading: CircleAvatar(
          backgroundColor: (sent ? t.colorScheme.primary : Brand.accent).withValues(alpha: 0.15),
          child: Icon(
            sent ? Icons.north_east_rounded : Icons.south_west_rounded,
            color: sent ? t.colorScheme.primary : Brand.accent,
          ),
        ),
        title: Text(_title(e), maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('${_summary(e)}\n${relativeDate(e.at)}', maxLines: 2),
        isThreeLine: true,
        trailing: Text(e.statusLabel, style: t.textTheme.labelMedium?.copyWith(color: _statusColor(e, t))),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => _EntrySheet(entry: e),
        ),
      ),
    );
  }
}

class _EntrySheet extends StatelessWidget {
  const _EntrySheet({required this.entry});
  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final e = entry;
    final history = AppScope.read(context).history;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.92,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Text(_title(e), style: t.textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            [_fullDate(e.at), e.statusLabel, if (e.duration.inSeconds > 0) 'en ${formatDuration(e.duration)}'].join(' · '),
            style: t.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Text(_summary(e), style: t.textTheme.bodySmall),
          const SizedBox(height: 12),
          for (final f in e.files) _fileRow(context, f),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('delete-entry'),
            onPressed: () {
              history.remove(e.id);
              Navigator.of(context).pop();
            },
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Retirer de l’historique'),
          ),
        ],
      ),
    );
  }

  Widget _fileRow(BuildContext context, HistoryFile f) {
    final exists = f.complete && f.path != null && File(f.path!).existsSync();
    return FileRow(
      title: displayName(f.name, isApp: f.isApp),
      kind: f.isApp ? FileKind.app : kindOf(f.name),
      subtitle: [
        formatBytes(f.size),
        if (!f.complete)
          'pas reçu en entier'
        else if (exists)
          'touche pour ouvrir'
        else if (entry.direction == TransferDirection.received)
          'supprimé du téléphone',
      ].join(' · '),
      trailing: f.complete ? null : const Icon(Icons.block_rounded, size: 20),
      // Fichier envoyé = fichier d'origine : on l'ouvre sans proposer de le supprimer.
      onTap: exists
          ? () =>
                Navigator.of(context)
                    .push(ViewerScreen.route(File(f.path!), temporary: entry.direction == TransferDirection.sent))
          : null,
    );
  }
}
