import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/discovery.dart';
import '../core/native.dart';
import '../core/peer_client.dart';
import '../core/permissions.dart';
import '../core/protocol.dart';
import '../widgets/common.dart';
import 'transfer_screen.dart';

/// Recevoir : scanner le QR code de l'expéditeur, ou choisir un appareil à proximité.
class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const ReceiveScreen());

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  final _scanner = NearbyScanner();
  StreamSubscription<List<NearbyDevice>>? _sub;
  List<NearbyDevice> _nearby = const [];
  bool? _camera;
  String? _status;
  bool _busy = false;
  bool _joined = false;

  @override
  void initState() {
    super.initState();
    Native.multicast(true);
    _scanner.start();
    _sub = _scanner.devices.listen((d) {
      if (mounted) setState(() => _nearby = d);
    });
    Perms.camera().then((ok) {
      if (mounted) setState(() => _camera = ok);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scanner.stop();
    Native.multicast(false);
    super.dispose();
  }

  Future<void> _open(Future<PeerSession> Function() connect) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final session = await connect();
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(TransferScreen.route(session, joinedHotspot: _joined));
    } catch (e) {
      if (_joined) {
        await Native.leaveWifi();
        _joined = false;
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
        showInfo(context, e.toString());
      }
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_busy) return;
    for (final b in capture.barcodes) {
      final ticket = ConnectTicket.tryParse(b.rawValue ?? '');
      if (ticket == null) continue;
      _open(() async {
        setState(() => _status = 'Connexion à ${ticket.deviceName}…');
        try {
          // Déjà sur le même réseau ? On tente directement.
          return await PeerSession.connect(ticket, attempts: 1);
        } catch (_) {
          if (!ticket.hasHotspot || !Native.supported) rethrow;
        }
        const compat = 'Sur l’autre téléphone, touche « Mode compatible (2,4 GHz) » puis scanne à nouveau.';
        if (ticket.band == '5' && !await Native.supports5GHz()) {
          throw TransferException('Ton téléphone ne capte pas le Wi-Fi 5 GHz. $compat');
        }
        setState(() => _status = 'Connexion au point d’accès « ${ticket.ssid} »…');
        try {
          _joined = await Native.joinWifi(ticket.ssid!, ticket.passphrase ?? '', ticket.security);
        } on NativeException catch (e) {
          throw TransferException(ticket.band == '5' ? '${e.message}. $compat' : e.message);
        }
        setState(() => _status = 'Ouverture de la session…');
        return PeerSession.connect(ticket, attempts: 5);
      });
      return;
    }
  }

  Future<void> _pinDialog({String? host, int? port, String? title}) async {
    final addr = TextEditingController(text: host == null ? '' : '$host:$port');
    final pin = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title ?? 'Connexion manuelle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (host == null) ...[
              TextField(
                controller: addr,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Adresse (ex. 192.168.1.20:41000)'),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: pin,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: const InputDecoration(labelText: 'Code PIN affiché sur l’autre appareil'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Se connecter')),
        ],
      ),
    );
    if (ok != true) return;
    final parts = addr.text.trim().split(':');
    final p = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (parts.length != 2 || p == null) {
      if (mounted) showInfo(context, 'Adresse invalide');
      return;
    }
    setState(() => _status = 'Connexion…');
    await _open(() => PeerSession.pair(parts[0], p, pin.text));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Recevoir')),
      body: SafeArea(
        child: Constrained(
          maxWidth: 560,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            children: [
              Text('Scanne le QR code affiché sur l’appareil qui envoie.', style: t.textTheme.bodySmall?.copyWith(fontSize: 15)),
              const SizedBox(height: 14),
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: t.colorScheme.surfaceContainer),
                      if (_camera == true && !_busy) MobileScanner(onDetect: _onDetect),
                      if (_camera == false)
                        EmptyState(
                          icon: Icons.no_photography_rounded,
                          title: 'Caméra non autorisée',
                          text: 'Elle sert uniquement à lire le QR code.',
                          action: OutlinedButton(onPressed: Perms.openSettings, child: const Text('Ouvrir les réglages')),
                        ),
                      if (_busy)
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(),
                              const SizedBox(height: 16),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 24),
                                child: Text(_status ?? 'Connexion…', textAlign: TextAlign.center, style: t.textTheme.titleMedium),
                              ),
                            ],
                          ),
                        ),
                      if (_camera == true && !_busy) const _Frame(),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              SectionTitle(
                'À proximité',
                trailing: _nearby.isEmpty
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
              ),
              if (_nearby.isEmpty)
                Text('Les appareils qui envoient sur le même Wi-Fi apparaissent ici.', style: t.textTheme.bodySmall),
              for (final d in _nearby)
                FileRow(
                  title: d.beacon.deviceName,
                  subtitle: '${d.beacon.fileCount} élément${d.beacon.fileCount > 1 ? 's' : ''} · touche pour te connecter',
                  leading: CircleAvatar(
                    radius: 23,
                    backgroundColor: t.colorScheme.surfaceContainerHigh,
                    child: Text(d.beacon.deviceName.characters.first.toUpperCase(), style: t.textTheme.titleMedium),
                  ),
                  onTap: _busy ? null : () => _pinDialog(host: d.address, port: d.beacon.port, title: d.beacon.deviceName),
                ),
              const SizedBox(height: 18),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _pinDialog(),
                icon: const Icon(Icons.keyboard_rounded),
                label: const Text('Saisir l’adresse et le code'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame();
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: FractionallySizedBox(
        widthFactor: 0.62,
        heightFactor: 0.62,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 3),
            borderRadius: BorderRadius.circular(22),
          ),
        ),
      ),
    ),
  );
}
