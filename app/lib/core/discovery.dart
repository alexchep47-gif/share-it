import 'dart:async';
import 'dart:io';

import 'protocol.dart';

class NearbyDevice {
  NearbyDevice(this.beacon, this.address, this.lastSeen);
  final Beacon beacon;
  final String address;
  DateTime lastSeen;
}

/// Écoute les annonces des appareils qui envoient, sur le réseau local.
class NearbyScanner {
  RawDatagramSocket? _socket;
  Timer? _prune;
  final _devices = <String, NearbyDevice>{};
  final _controller = StreamController<List<NearbyDevice>>.broadcast();

  Stream<List<NearbyDevice>> get devices => _controller.stream;
  List<NearbyDevice> get current => _devices.values.toList();

  Future<bool> start() async {
    try {
      final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, kDiscoveryPort, reuseAddress: true);
      s.broadcastEnabled = true;
      _socket = s;
      s.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = s.receive();
        if (dg == null) return;
        final b = Beacon.tryDecode(dg.data);
        if (b == null) return;
        final key = b.sessionId;
        final existing = _devices[key];
        if (existing != null) {
          existing.lastSeen = DateTime.now();
        } else {
          _devices[key] = NearbyDevice(b, dg.address.address, DateTime.now());
          _emit();
        }
      });
      _prune = Timer.periodic(const Duration(seconds: 2), (_) {
        final before = _devices.length;
        _devices.removeWhere((_, d) => DateTime.now().difference(d.lastSeen) > const Duration(seconds: 5));
        if (_devices.length != before) _emit();
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  void _emit() {
    if (!_controller.isClosed) _controller.add(current);
  }

  Future<void> stop() async {
    _prune?.cancel();
    _socket?.close();
    await _controller.close();
  }
}
