import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/native.dart';
import '../core/peer_client.dart';
import '../core/protocol.dart';
import '../core/storage.dart';
import '../core/updater.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'viewer_screen.dart';

enum _St { waiting, running, done, failed }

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

  int get _total => widget.session.offer.totalSize;
  int get _received => _items.fold(0, (a, i) => a + (i.state == _St.done ? i.file.size : i.received));
  bool get _allDone => _items.every((i) => i.state == _St.done);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    widget.session.cancel();
    if (widget.joinedHotspot) Native.leaveWifi();
    Native.keepScreenOn(false);
    super.dispose();
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    await Native.keepScreenOn(true);
    final dir = await Storage.receivedDir();
    _watch.start();
    // Plusieurs fichiers à la fois : les petits fichiers (photos, musique)
    // ne laissent plus le Wi-Fi au repos entre deux envois.
    final queue = _items.where((i) => i.state != _St.done).toList();
    Future<void> worker() async {
      while (queue.isNotEmpty && mounted) {
        final it = queue.removeAt(0);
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
            },
          );
          it.state = _St.done;
        } on TransferException catch (e) {
          it.state = _St.failed;
          it.error = e.message;
        } catch (_) {
          it.state = _St.failed;
          it.error = 'Échec de l’enregistrement';
        }
        if (mounted) setState(() {});
      }
    }

    await Future.wait([for (var i = 0; i < kParallelFiles; i++) worker()]);
    if (!mounted) return;
    _watch.stop();
    _running = false;
    await Native.keepScreenOn(false);
    if (!mounted) return;
    AppScope.read(context).filesChanged();
    if (_allDone) await widget.session.markDone();
    if (mounted) setState(() {});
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

    return Scaffold(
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
                              _allDone ? 'Tout est reçu' : (failed > 0 && !_running ? 'Transfert interrompu' : 'Réception…'),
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
                    trailing: TextButton(onPressed: _updateProgress == null ? _peerUpdate : null, child: const Text('Installer')),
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
                  },
                  progress: it.state == _St.running && it.file.size > 0 ? it.received / it.file.size : null,
                  onTap: it.state == _St.done && it.path != null
                      ? () => Navigator.of(context).push(ViewerScreen.route(File(it.path!)))
                      : null,
                  trailing: switch (it.state) {
                    _St.done => const Icon(Icons.check_circle_rounded, color: Brand.success),
                    _St.failed => const Icon(Icons.error_outline_rounded, color: Brand.danger),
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
          child: failed > 0 && !_running
              ? FilledButton.icon(onPressed: _run, icon: const Icon(Icons.refresh_rounded), label: const Text('Reprendre'))
              : _allDone
              ? FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Terminé'))
              : OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
        ),
      ),
    );
  }
}
