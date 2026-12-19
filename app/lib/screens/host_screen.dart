import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/file_types.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _sub?.cancel();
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
    await Native.keepScreenOn(true);
    _sub = host.changes.listen((_) {
      if (mounted) setState(() {});
    });
    if (!mounted) return;
    setState(() {
      _mode = _ips.isEmpty && _hotspot == null ? _Mode.failed : (_hotspot != null ? _Mode.hotspot : _Mode.localNetwork);
      if (_mode == _Mode.failed) {
        _error = 'Aucun réseau : active le Wi-Fi ou ton point d’accès, puis réessaie.';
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
                              _mode == _Mode.hotspot ? 'Point d’accès Share it' : 'Même Wi-Fi',
                              icon: _mode == _Mode.hotspot ? Icons.wifi_tethering_rounded : Icons.wifi_rounded,
                              positive: true,
                            ),
                            if (_hotspot?.isFast == true)
                              const Pill('Wi-Fi 5 GHz · rapide', icon: Icons.bolt_rounded, positive: true),
                            Pill('Code PIN ${h.pin}', icon: Icons.pin_rounded),
                          ],
                        ),
                        if (_hotspot != null) ...[
                          const SizedBox(height: 12),
                          Text('Réseau « ${_hotspot!.ssid} »', style: t.textTheme.bodySmall),
                        ],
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
                      'L’autre téléphone ne trouve pas le réseau ? Mode compatible (2,4 GHz)',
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
                    title: const Text('Créer un point d’accès'),
                    subtitle: const Text('Aucun Wi-Fi ni internet nécessaire. Désactive pour utiliser le Wi-Fi actuel.'),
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
                        Text('En attente d’un appareil…', style: t.textTheme.bodySmall?.copyWith(fontSize: 14)),
                      ],
                    ),
                  ),
                for (final p in h.peers.values) _PeerCard(peer: p, total: h.totalSize),
                const SizedBox(height: 8),
                for (final f in h.files)
                  FileRow(title: f.name, subtitle: formatBytes(f.size), kind: f.isApp ? FileKind.app : kindOf(f.name)),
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
  const _PeerCard({required this.peer, required this.total});
  final PeerProgress peer;
  final int total;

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
                    peer.finished ? Icons.check_circle_rounded : Icons.phone_android_rounded,
                    color: peer.finished ? Brand.success : t.colorScheme.onSurface,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Appareil ${peer.address}', style: t.textTheme.titleMedium)),
                  Text(peer.finished ? 'Reçu' : '${(ratio * 100).round()} %', style: t.textTheme.labelLarge),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: peer.finished ? 1 : ratio, minHeight: 6),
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
