import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/background.dart';
import '../core/file_types.dart';
import '../core/history.dart';
import '../core/host.dart';
import '../core/native.dart';
import '../core/permissions.dart';
import '../core/protocol.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'send_pick_screen.dart';

enum _Mode { starting, hotspot, localNetwork, failed }

/// L'expéditeur ouvre une session : point d'accès local + QR code à scanner.
/// Fonctionne sans internet. Les destinataires se connectent en scannant le QR
/// code, ou depuis la liste « à proximité » avec le code PIN.
class HostScreen extends StatefulWidget {
  const HostScreen({super.key, required this.items, this.useHotspot = true});
  final List<SendItem> items;
  final bool useHotspot;

  static Route<void> route(List<SendItem> items) => MaterialPageRoute(builder: (_) => HostScreen(items: items));

  @override
  State<HostScreen> createState() => _HostScreenState();
}

class _HostScreenState extends State<HostScreen> {
  TransferHost? _host;
  HotspotInfo? _hotspot;
  List<String> _ips = const [];
  _Mode _mode = _Mode.starting;
  String? _error;
  StreamSubscription<void>? _sub;
  late bool _wantHotspot = widget.useHotspot && Native.supported;

  /// Mode rapide : réseau Wi-Fi Direct en 5 GHz quand les deux téléphones le permettent.
  bool _fast = true;

  /// Envois déjà ajoutés à l'historique.
  final _recorded = <PeerProgress>{};
  AppState? _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.read(context);
  }

  static String _peerName(PeerProgress p, int index) => p.name.isNotEmpty ? p.name : 'Téléphone $index';

  /// Ajoute à l'historique les envois terminés ou annulés. [closing] : on quitte,
  /// les envois encore en cours sont comptés comme annulés.
  void _recordPeers(TransferHost h, {bool closing = false}) {
    final app = _app;
    if (app == null) return;
    for (final (i, p) in h.peers.values.indexed) {
      if (_recorded.contains(p)) continue;
      if (!p.stopped && !closing) continue;
      if (!p.stopped && p.sent == 0) continue;
      _recorded.add(p);
      final outcome = p.finished
          ? TransferOutcome.done
          : (p.cancelled || p.cancelledByPeer || DateTime.now().difference(p.lastSeen).inSeconds < 15)
          ? TransferOutcome.cancelled
          : TransferOutcome.interrupted;
      app.history.add(
        HistoryEntry(
          direction: TransferDirection.sent,
          peer: _peerName(p, i + 1),
          at: DateTime.now(),
          files: [
            for (final f in h.files)
              HistoryFile(
                name: f.name,
                size: f.size,
                isApp: f.isApp,
                path: f.path,
                complete: p.finished || (p.sentByFile[f.id] ?? 0) >= f.size,
              ),
            if (p.sentByFile.containsKey('_app') && h.ownApkPath != null)
              HistoryFile(name: 'Share it.apk', size: File(h.ownApkPath!).lengthSync(), isApp: true),
          ],
          bytes: p.sent,
          outcome: outcome,
          duration: p.lastSeen.difference(p.startedAt),
          cancelledByOther: p.cancelledByPeer && !p.finished,
        ),
      );
    }
  }

  /// Téléphones dont la fin d'envoi a déjà été annoncée.
  final _announced = <PeerProgress>{};
  bool _allAnnounced = false;

  /// Notification : à qui on envoie, quel fichier, combien de fichiers sont partis.
  void _notice(TransferHost h, {bool force = false}) {
    final list = h.peers.values.toList();
    String name(PeerProgress p) => _peerName(p, list.indexOf(p) + 1);
    final n = h.files.length;

    // Un téléphone a tout reçu : notification dédiée.
    final newlyDone = list.where((p) => p.finished && !_announced.contains(p)).toList();
    _announced.addAll(newlyDone);
    final active = list.where((p) => p.active).toList();
    if (active.isNotEmpty) {
      _allAnnounced = false;
      for (final p in newlyDone) {
        BackgroundTransfer.alert('Envoi terminé', '${name(p)} a reçu ${plural(n, 'fichier')} (${formatBytes(h.totalSize)}).');
      }
      final ratio =
          active.fold(0.0, (a, p) => a + (h.totalSize == 0 ? 1.0 : (p.sent / h.totalSize).clamp(0.0, 1.0))) / active.length;
      String line(PeerProgress p) =>
          '${name(p)} : ${p.filesDone(h.files)}/$n fichiers${p.current == null ? '' : ' · ${displayName(p.current!)}'}';
      BackgroundTransfer.update(
        this,
        TransferNotice(
          title: active.length == 1
              ? 'Envoi à ${name(active.first)} · ${(ratio * 100).round()} %'
              : 'Envoi à ${active.length} téléphones · ${(ratio * 100).round()} %',
          text: active.length == 1
              ? [
                  '${active.first.filesDone(h.files)}/$n fichier${n > 1 ? 's' : ''} envoyé${n > 1 ? 's' : ''}'
                      '${active.first.current == null ? '' : ' · ${displayName(active.first.current!)}'}',
                  if (active.first.current != null) 'En cours : ${displayName(active.first.current!)}',
                  '${formatBytes(active.first.sent)} sur ${formatBytes(h.totalSize)}',
                ].join('\n')
              : active.map(line).join('\n'),
          progress: ratio,
        ),
        force: force || newlyDone.isNotEmpty,
      );
    } else if (list.any((p) => p.finished)) {
      // Plus personne en cours : on annonce la fin et on libère le téléphone.
      if (_allAnnounced) return;
      _allAnnounced = true;
      final done = list.where((p) => p.finished).map(name).toList();
      BackgroundTransfer.finish(
        this,
        title: 'Envoi terminé',
        text: done.length == 1
            ? '${done.first} a reçu ${plural(n, 'fichier')} (${formatBytes(h.totalSize)}).'
            : '${done.length} téléphones ont tout reçu : ${done.join(', ')}.',
      );
    } else if (!_allAnnounced) {
      BackgroundTransfer.update(
        this,
        TransferNotice(title: 'Prêt à envoyer', text: 'En attente d’un téléphone · ${plural(n, 'fichier')}'),
        force: force,
      );
    }
  }

  Future<void> _cancelPeer(PeerProgress p, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Arrêter l’envoi vers $name ?'),
        content: const Text('Les fichiers pas encore reçus en entier ne lui seront pas envoyés.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continuer')),
          FilledButton(
            key: const Key('confirm-cancel'),
            style: FilledButton.styleFrom(backgroundColor: Brand.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Arrêter l’envoi'),
          ),
        ],
      ),
    );
    final h = _host;
    if (ok != true || h == null || p.stopped) return;
    h.cancelPeer(p.address);
    _recordPeers(h);
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_host != null) _recordPeers(_host!, closing: true);
    BackgroundTransfer.finish(this);
    _host?.stop();
    if (_hotspot != null) Native.stopHotspot();
    Native.keepScreenOn(false);
    super.dispose();
  }

  Future<void> _start() async {
    final state = AppScope.read(context);
    setState(() {
      _mode = _Mode.starting;
      _error = null;
    });
    await _sub?.cancel();
    if (_host != null) _recordPeers(_host!, closing: true);
    await _host?.stop();
    if (_hotspot != null) {
      await Native.stopHotspot();
      _hotspot = null;
    }

    if (_wantHotspot) {
      try {
        if (await Perms.hotspot()) {
          _hotspot = await Native.startHotspot(fast: _fast);
          // Laisse à l'interface du point d'accès le temps d'obtenir son adresse.
          await Future<void>.delayed(const Duration(milliseconds: 1200));
        } else {
          _error = 'Autorisation refusée : on passe par le Wi-Fi actuel.';
        }
      } on NativeException catch (e) {
        _error = '${e.message}. On passe par le Wi-Fi actuel.';
      }
    }

    final ownApk = await Native.ownApk().catchError((_) => null);
    final host = TransferHost(
      deviceName: state.deviceName,
      appVersion: state.version,
      appBuild: state.build,
      ownApkPath: ownApk,
      files: [
        for (var i = 0; i < widget.items.length; i++)
          HostFile(
            id: 'f$i',
            name: widget.items[i].name,
            path: widget.items[i].path,
            size: widget.items[i].size,
            isApp: widget.items[i].isApp,
          ),
      ],
    );
    try {
      await host.start();
    } catch (_) {
      if (mounted) {
        setState(() {
          _mode = _Mode.failed;
          _error = 'Impossible de démarrer le partage sur cet appareil.';
        });
      }
      return;
    }
    _host = host;
    _ips = await TransferHost.localAddresses();
    await Perms.notifications();
    await Native.keepScreenOn(true);
    _sub = host.changes.listen((_) {
      _recordPeers(host);
      _notice(host);
      if (mounted) setState(() {});
    });
    _notice(host, force: true);
    if (!mounted) return;
    setState(() {
      _mode = _ips.isEmpty && _hotspot == null ? _Mode.failed : (_hotspot != null ? _Mode.hotspot : _Mode.localNetwork);
      if (_mode == _Mode.failed) {
        _error = 'Connexion impossible : active le Wi-Fi, puis réessaie.';
      }
    });
  }

  ConnectTicket? get _ticket {
    final h = _host;
    if (h == null || _ips.isEmpty) return null;
    return ConnectTicket(
      hosts: _ips,
      port: h.boundPort,
      token: h.token,
      deviceName: h.deviceName,
      ssid: _hotspot?.ssid,
      passphrase: _hotspot?.passphrase,
      security: _hotspot?.security ?? 'WPA2',
      band: _hotspot?.band ?? '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final h = _host;
    final ticket = _ticket;
    return Scaffold(
      appBar: AppBar(title: const Text('Prêt à envoyer')),
      body: SafeArea(
        child: Constrained(
          maxWidth: 560,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            children: [
              if (_mode == _Mode.starting)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 80),
                  child: Column(children: [CircularProgressIndicator(), SizedBox(height: 18), Text('Création de la connexion…')]),
                )
              else if (_mode == _Mode.failed)
                EmptyState(
                  icon: Icons.wifi_off_rounded,
                  title: 'Connexion impossible',
                  text: _error ?? '',
                  action: SizedBox(
                    width: 220,
                    child: FilledButton(onPressed: _start, child: const Text('Réessayer')),
                  ),
                )
              else if (h != null && ticket != null) ...[
                Text(
                  'Sur l’autre appareil : ouvre Share it, touche « Recevoir » et scanne ce code.',
                  textAlign: TextAlign.center,
                  style: t.textTheme.bodySmall?.copyWith(fontSize: 15),
                ),
                const SizedBox(height: 18),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                          child: QrImageView(
                            key: const Key('connect-qr'),
                            data: ticket.encode(),
                            size: 220,
                            backgroundColor: Colors.white,
                            eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.circle, color: Color(0xFF111111)),
                            dataModuleStyle: const QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.circle,
                              color: Color(0xFF111111),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(h.deviceName, style: t.textTheme.titleLarge),
                        const SizedBox(height: 6),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Pill(
                              _mode == _Mode.hotspot ? 'Réseau Share it' : 'Même Wi-Fi',
                              icon: _mode == _Mode.hotspot ? Icons.wifi_tethering_rounded : Icons.wifi_rounded,
                              positive: true,
                            ),
                            if (_hotspot?.isFast == true) const Pill('Mode rapide', icon: Icons.bolt_rounded, positive: true),
                            Pill('Code ${h.pin}', icon: Icons.pin_rounded),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, textAlign: TextAlign.center, style: t.textTheme.bodySmall),
                ],
                if (_hotspot?.isFast == true && h.peers.isEmpty) ...[
                  const SizedBox(height: 6),
                  TextButton(
                    key: const Key('compat-mode'),
                    onPressed: () {
                      setState(() => _fast = false);
                      _start();
                    },
                    child: const Text(
                      'L’autre téléphone n’arrive pas à se connecter ? Mode compatible',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                if (Native.supported) ...[
                  const SizedBox(height: 8),
                  SwitchListTile(
                    value: _wantHotspot,
                    onChanged: (v) {
                      setState(() => _wantHotspot = v);
                      _start();
                    },
                    title: const Text('Créer un réseau Share it'),
                    subtitle: const Text(
                      'Pas besoin de Wi-Fi ni d’internet. Désactive pour passer par le Wi-Fi où tu es connecté.',
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                SectionTitle('${h.files.length} élément${h.files.length > 1 ? 's' : ''} · ${formatBytes(h.totalSize)}'),
                if (h.peers.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'En attente d’un appareil… Jusqu’à $kMaxPeers personnes peuvent scanner le même code.',
                            style: t.textTheme.bodySmall?.copyWith(fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (h.peers.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      h.activePeers >= kMaxPeers
                          ? '$kMaxPeers téléphones reçoivent : c’est le maximum.'
                          : '${h.activePeers}/$kMaxPeers téléphones en train de recevoir · d’autres peuvent encore scanner le code.',
                      key: const Key('peer-count'),
                      style: t.textTheme.bodySmall?.copyWith(fontSize: 14),
                    ),
                  ),
                for (final (i, p) in h.peers.values.indexed)
                  _PeerCard(
                    peer: p,
                    name: _peerName(p, i + 1),
                    total: h.totalSize,
                    onCancel: () => _cancelPeer(p, _peerName(p, i + 1)),
                  ),
                const SizedBox(height: 8),
                for (final f in h.files)
                  FileRow(
                    title: displayName(f.name, isApp: f.isApp),
                    subtitle: formatBytes(f.size),
                    kind: f.isApp ? FileKind.app : kindOf(f.name),
                  ),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: _mode == _Mode.starting || _mode == _Mode.failed
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(h != null && h.peers.values.any((p) => p.finished) ? 'Terminer' : 'Arrêter le partage'),
                ),
              ),
            ),
    );
  }
}

class _PeerCard extends StatelessWidget {
  const _PeerCard({required this.peer, required this.name, required this.total, required this.onCancel});
  final PeerProgress peer;
  final String name;
  final int total;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final ratio = total == 0 ? 0.0 : (peer.sent / total).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    peer.finished
                        ? Icons.check_circle_rounded
                        : peer.stopped
                        ? Icons.block_rounded
                        : Icons.phone_android_rounded,
                    color: peer.finished ? Brand.success : t.colorScheme.onSurface,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(name, style: t.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  Text(
                    peer.finished
                        ? 'Reçu'
                        : peer.cancelledByPeer
                        ? 'Annulé par $name'
                        : peer.cancelled
                        ? 'Annulé'
                        : '${(ratio * 100).round()} %',
                    style: t.textTheme.labelLarge,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: peer.finished ? 1 : ratio, minHeight: 6),
              ),
              if (!peer.stopped)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('cancel-peer'),
                    onPressed: onCancel,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    label: const Text('Annuler l’envoi'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Raccourci : partager l'application elle-même à un proche (hors ligne).
Future<void> shareThisApp(BuildContext context) async {
  final path = await Native.ownApk().catchError((_) => null);
  if (path == null || !File(path).existsSync()) {
    if (context.mounted) showInfo(context, 'Disponible sur Android uniquement.');
    return;
  }
  if (!context.mounted) return;
  Navigator.of(context)
      .push(HostScreen.route([SendItem(name: 'Share it.apk', path: path, size: File(path).lengthSync(), isApp: true)]));
}
