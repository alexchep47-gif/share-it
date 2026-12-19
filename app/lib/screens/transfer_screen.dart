import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/background.dart';
import '../core/history.dart';
import '../core/native.dart';
import '../core/peer_client.dart';
import '../core/permissions.dart';
import '../core/protocol.dart';
import '../core/storage.dart';
import '../core/updater.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'viewer_screen.dart';

enum _St { waiting, running, done, failed, cancelled }

/// Nombre de fichiers reçus en même temps.
const kParallelFiles = 3;

class _Item {
  _Item(this.file);
  final OfferedFile file;
  _St state = _St.waiting;
  int received = 0;
  String? path;
  String? error;
}

/// Réception en cours : progression, vitesse, puis ouverture des fichiers.
class TransferScreen extends StatefulWidget {
  const TransferScreen({super.key, required this.session, this.joinedHotspot = false});
  final PeerSession session;
  final bool joinedHotspot;

  static Route<void> route(PeerSession s, {bool joinedHotspot = false}) => MaterialPageRoute(
    builder: (_) => TransferScreen(session: s, joinedHotspot: joinedHotspot),
  );

  @override
  State<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends State<TransferScreen> {
  late final _items = widget.session.offer.files.map(_Item.new).toList();
  final _watch = Stopwatch();
  bool _running = false;
  double? _updateProgress;
  final _queue = <_Item>[];

  /// Réception annulée par moi.
  bool _cancelledByMe = false;

  /// Envoi annulé par l'autre téléphone.
  bool _cancelledByOther = false;
  bool get _cancelled => _cancelledByMe || _cancelledByOther;
  bool _recorded = false;
  AppState? _app;

  int get _total => widget.session.offer.totalSize;
  int get _received => _items.fold(0, (a, i) => a + (i.state == _St.done ? i.file.size : i.received));
  bool get _allDone => _items.every((i) => i.state == _St.done);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.read(context);
  }

  @override
  void dispose() {
    _record();
    BackgroundTransfer.finish(this);
    widget.session.cancel();
    if (widget.joinedHotspot) Native.leaveWifi();
    Native.keepScreenOn(false);
    super.dispose();
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    await Perms.notifications();
    await Native.keepScreenOn(true);
    _notify(force: true);
    final dir = await Storage.receivedDir();
    _watch.start();
    // Plusieurs fichiers à la fois : les petits fichiers (photos, musique)
    // ne laissent plus le Wi-Fi au repos entre deux envois.
    _queue
      ..clear()
      ..addAll(_items.where((i) => i.state != _St.done));
    Future<void> worker(int index) async {
      while (_queue.isNotEmpty && mounted && !_cancelled) {
        // Beaucoup de téléphones servis en même temps : l'expéditeur demande moins de fichiers à la fois.
        await widget.session.refreshPlan();
        if (index >= widget.session.parallelFiles || _queue.isEmpty || _cancelled) return;
        final it = _queue.removeAt(0);
        setState(() {
          it.state = _St.running;
          it.error = null;
        });
        try {
          it.path = await widget.session.download(
            it.file,
            dir,
            onProgress: (r, _) {
              it.received = r;
              if (mounted) setState(() {});
              _notify();
            },
          );
          it.state = _St.done;
          _notify(force: true);
        } on TransferException catch (e) {
          if (e.message == kCancelledBySender) _stopAll(byOther: true);
          if (_cancelled) {
            it.state = _St.cancelled;
          } else {
            it.state = _St.failed;
            it.error = e.message;
          }
        } catch (_) {
          it.state = _St.failed;
          it.error = 'Échec de l’enregistrement';
        }
        if (mounted) setState(() {});
      }
    }

    await Future.wait([for (var i = 0; i < kParallelFiles; i++) worker(i)]);
    _watch.stop();
    if (_cancelled) {
      // Annulé : on ne garde pas les morceaux de fichiers à moitié reçus.
      for (final it in _items) {
        if (it.state != _St.done) {
          it.state = _St.cancelled;
          PeerSession.discardPartial(it.file, dir);
        }
      }
    }
    if (!mounted) return;
    _running = false;
    _finishNotice();
    await Native.keepScreenOn(false);
    if (!mounted) return;
    AppScope.read(context).filesChanged();
    if (_allDone) await widget.session.markDone();
    if (mounted) setState(() {});
  }

  /// Notification de progression : fichier en cours, fichiers reçus sur le total.
  void _notify({bool force = false}) {
    if (!_running || _cancelled) return;
    final o = widget.session.offer;
    final n = _items.length;
    final done = _items.where((i) => i.state == _St.done).length;
    final current = _items.where((i) => i.state == _St.running).map((i) => displayName(i.file.name, isApp: i.file.isApp));
    final ratio = _total == 0 ? 0.0 : (_received / _total).clamp(0.0, 1.0);
    final secs = _watch.elapsedMilliseconds / 1000;
    final speed = secs > 1 ? _received / secs : 0.0;
    BackgroundTransfer.update(
      this,
      TransferNotice(
        title: 'Réception de ${o.deviceName} · ${(ratio * 100).round()} %',
        text: [
          '$done/$n fichier${n > 1 ? 's' : ''} reçu${done > 1 ? 's' : ''}${current.isEmpty ? '' : ' · ${current.first}'}',
          if (current.isNotEmpty) 'En cours : ${current.join(', ')}',
          ['${formatBytes(_received)} sur ${formatBytes(_total)}', if (speed > 0) formatSpeed(speed)].join(' · '),
        ].join('\n'),
        progress: ratio,
      ),
      force: force,
    );
  }

  /// Fin de la réception : la notification annonce le résultat.
  void _finishNotice() {
    final o = widget.session.offer;
    final n = _items.length;
    final done = _items.where((i) => i.state == _St.done).length;
    if (_allDone) {
      BackgroundTransfer.finish(
        this,
        title: 'Réception terminée',
        text:
            '${plural(n, 'fichier')} reçu${n > 1 ? 's' : ''} de ${o.deviceName} (${formatBytes(_total)}) en ${formatDuration(_watch.elapsed)}.',
      );
    } else if (_cancelledByOther) {
      BackgroundTransfer.finish(
        this,
        title: 'Réception annulée',
        text: '${o.deviceName} a annulé l’envoi. $done/$n fichiers reçus.',
      );
    } else if (_cancelledByMe) {
      BackgroundTransfer.finish(this);
    } else {
      BackgroundTransfer.finish(
        this,
        title: 'Transfert interrompu',
        text: '$done/$n fichiers reçus de ${o.deviceName}. Ouvre Share it pour reprendre.',
      );
    }
  }

  /// Arrête tous les téléchargements en cours.
  void _stopAll({required bool byOther}) {
    if (_cancelled) return;
    if (byOther) {
      _cancelledByOther = true;
      widget.session.cancel();
    } else {
      _cancelledByMe = true;
      widget.session.cancelTransfer();
    }
    for (final it in _queue) {
      it.state = _St.cancelled;
    }
    _queue.clear();
    if (mounted) setState(() {});
  }

  Future<void> _askCancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annuler la réception ?'),
        content: const Text('Les fichiers déjà reçus en entier sont gardés. Les autres ne seront pas enregistrés.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continuer')),
          FilledButton(
            key: const Key('confirm-cancel'),
            style: FilledButton.styleFrom(backgroundColor: Brand.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Annuler la réception'),
          ),
        ],
      ),
    );
    if (ok == true && mounted && _running && !_allDone) _stopAll(byOther: false);
  }

  /// Ajoute ce transfert à l'historique (une seule fois, en quittant l'écran).
  void _record() {
    final app = _app;
    if (_recorded || app == null) return;
    _recorded = true;
    final anyDone = _items.any((i) => i.state == _St.done);
    // Quitter pendant la réception revient à l'annuler.
    if (_running && !_cancelled && !_allDone) _cancelledByMe = true;
    final outcome = _allDone
        ? TransferOutcome.done
        : _cancelled
        ? TransferOutcome.cancelled
        : TransferOutcome.interrupted;
    if (outcome == TransferOutcome.interrupted && !anyDone && _received == 0) return;
    app.history.add(
      HistoryEntry(
        direction: TransferDirection.received,
        peer: widget.session.offer.deviceName,
        at: DateTime.now(),
        files: [
          for (final it in _items)
            HistoryFile(
              name: it.path != null ? it.path!.split(Platform.pathSeparator).last : it.file.name,
              size: it.file.size,
              isApp: it.file.isApp,
              path: it.path,
              complete: it.state == _St.done,
            ),
        ],
        bytes: _received,
        outcome: outcome,
        duration: _watch.elapsed,
        cancelledByOther: _cancelledByOther,
      ),
    );
    if (_running && _cancelledByMe) widget.session.cancelTransfer();
  }

  Future<void> _peerUpdate() async {
    final o = widget.session.offer;
    setState(() => _updateProgress = 0);
    try {
      final dir = await Storage.updatesDir();
      final path = await widget.session.download(
        OfferedFile(id: '_app', name: 'Share it ${o.appVersion}.apk', size: o.appSize),
        dir,
        appUpdate: true,
        onProgress: (r, t) {
          if (mounted && t > 0) setState(() => _updateProgress = r / t);
        },
      );
      final err = await Updater.install(path);
      if (err != null && mounted) showInfo(context, 'Installation impossible : $err');
    } catch (e) {
      if (mounted) showInfo(context, e.toString());
    } finally {
      if (mounted) setState(() => _updateProgress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final state = AppScope.of(context);
    final o = widget.session.offer;
    final ratio = _total == 0 ? 1.0 : (_received / _total).clamp(0.0, 1.0);
    final secs = _watch.elapsedMilliseconds / 1000;
    final speed = secs > 0.5 ? _received / secs : 0.0;
    final eta = speed > 0 ? Duration(seconds: ((_total - _received) / speed).round()) : null;
    final failed = _items.where((i) => i.state == _St.failed).length;
    final newer = o.canShareApp && o.appSize > 0 && isNewer(o.appVersion, o.appBuild, state.version, state.build);

    return PopScope(
      canPop: !_running || _cancelled || _allDone,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askCancel();
      },
      child: Scaffold(
        appBar: AppBar(title: Text('De ${o.deviceName}')),
        body: SafeArea(
          child: Constrained(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _allDone
                                    ? 'Tout est reçu'
                                    : _cancelledByOther
                                    ? 'Annulé par ${o.deviceName}'
                                    : _cancelledByMe
                                    ? 'Réception annulée'
                                    : (failed > 0 && !_running ? 'Transfert interrompu' : 'Réception…'),
                                style: t.textTheme.headlineSmall,
                              ),
                            ),
                            Text('${(ratio * 100).round()} %', style: t.textTheme.titleLarge),
                          ],
                        ),
                        const SizedBox(height: 14),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: LinearProgressIndicator(value: ratio, minHeight: 8),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          [
                            '${formatBytes(_received)} / ${formatBytes(_total)}',
                            if (speed > 0) formatSpeed(speed),
                            if (_running && eta != null) 'reste ${formatDuration(eta)}',
                            if (_allDone) 'en ${formatDuration(_watch.elapsed)}',
                          ].join(' · '),
                          style: t.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                if (newer) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.system_update_rounded, color: Brand.accent),
                      title: Text('Share it ${o.appVersion} disponible'),
                      subtitle: _updateProgress != null
                          ? LinearProgressIndicator(value: _updateProgress)
                          : Text('Mets à jour depuis ${o.deviceName}, sans internet.'),
                      trailing: TextButton(
                        onPressed: _updateProgress == null ? _peerUpdate : null,
                        child: const Text('Installer'),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SectionTitle('${_items.length} élément${_items.length > 1 ? 's' : ''}'),
                for (final it in _items)
                  FileRow(
                    title: displayName(it.file.name, isApp: it.file.isApp),
                    kind: it.file.kind,
                    subtitle: switch (it.state) {
                      _St.waiting => 'En attente · ${formatBytes(it.file.size)}',
                      _St.running => '${formatBytes(it.received)} / ${formatBytes(it.file.size)}',
                      _St.done => '${it.file.kind.label} · ${formatBytes(it.file.size)} · touche pour ouvrir',
                      _St.failed => it.error ?? 'Échec',
                      _St.cancelled => 'Annulé',
                    },
                    progress: it.state == _St.running && it.file.size > 0 ? it.received / it.file.size : null,
                    onTap: it.state == _St.done && it.path != null
                        ? () => Navigator.of(context).push(ViewerScreen.route(File(it.path!)))
                        : null,
                    trailing: switch (it.state) {
                      _St.done => const Icon(Icons.check_circle_rounded, color: Brand.success),
                      _St.failed => const Icon(Icons.error_outline_rounded, color: Brand.danger),
                      _St.cancelled => const Icon(Icons.block_rounded),
                      _St.running => const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                      _ => null,
                    },
                  ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: _cancelled
                ? FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fermer'))
                : failed > 0 && !_running
                ? FilledButton.icon(onPressed: _run, icon: const Icon(Icons.refresh_rounded), label: const Text('Reprendre'))
                : _allDone
                ? FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Terminé'))
                : OutlinedButton.icon(
                    key: const Key('cancel-transfer'),
                    onPressed: _askCancel,
                    icon: const Icon(Icons.close_rounded),
                    label: const Text('Annuler la réception'),
                  ),
          ),
        ),
      ),
    );
  }
}
