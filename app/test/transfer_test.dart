// Tests réseau réels (dart:io) : un expéditeur et un destinataire sur 127.0.0.1.
// Pas de testWidgets dans ce fichier, pour garder le vrai HttpClient.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:share_it/core/discovery.dart';
import 'package:share_it/core/file_types.dart';
import 'package:share_it/core/host.dart';
import 'package:share_it/core/peer_client.dart';
import 'package:share_it/core/protocol.dart';
import 'package:share_it/core/updater.dart';

void main() {
  late Directory tmp;
  late Directory src;
  late Directory dst;
  late List<HostFile> files;
  final rnd = Random(42);
  final big = List<int>.generate(3 * 1024 * 1024 + 17, (_) => rnd.nextInt(256));

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('shareit');
    src = Directory('${tmp.path}/src')..createSync();
    dst = Directory('${tmp.path}/dst')..createSync();
    File('${src.path}/vidéo vacances.mp4').writeAsBytesSync(big);
    File('${src.path}/notes.txt').writeAsStringSync('Bonjour à tous 👋');
    files = [
      HostFile(id: 'f0', name: 'vidéo vacances.mp4', path: '${src.path}/vidéo vacances.mp4', size: big.length),
      HostFile(
        id: 'f1',
        name: '../../notes.txt',
        path: '${src.path}/notes.txt',
        size: File('${src.path}/notes.txt').lengthSync(),
      ),
    ];
  });

  tearDown(() => tmp.delete(recursive: true));

  Future<TransferHost> startHost({String? apk}) async {
    final h = TransferHost(
      deviceName: 'Lynx 123',
      files: files,
      appVersion: '1.2.0',
      appBuild: 5,
      ownApkPath: apk,
      enableBeacon: false,
    );
    await h.start();
    return h;
  }

  ConnectTicket ticketFor(TransferHost h) =>
      ConnectTicket(hosts: ['10.255.255.1', '127.0.0.1'], port: h.boundPort, token: h.token, deviceName: h.deviceName);

  test('le QR code transporte tout ce qu’il faut', () {
    const t = ConnectTicket(
      hosts: ['192.168.49.1', '10.0.0.4'],
      port: 41234,
      token: 'abcdefghijklmnopqrstuvwxyz123456',
      deviceName: 'Panda 7',
      ssid: 'DIRECT-ab-Share',
      passphrase: 'p@ss w0rd',
      security: 'WPA3',
      band: '5',
    );
    final back = ConnectTicket.tryParse(t.encode())!;
    expect(back.band, '5');
    expect(back.hosts, t.hosts);
    expect(back.port, 41234);
    expect(back.token, t.token);
    expect(back.deviceName, 'Panda 7');
    expect(back.ssid, 'DIRECT-ab-Share');
    expect(back.passphrase, 'p@ss w0rd');
    expect(back.security, 'WPA3');
    expect(ConnectTicket.tryParse('https://exemple.com'), isNull);
    expect(ConnectTicket.tryParse('shareit://c?h=1.2.3.4&p=80&t=court'), isNull);
  });

  test('transfert complet, octet pour octet, sans internet', () async {
    final host = await startHost();
    addTearDown(host.stop);
    final s = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(s.close);
    expect(s.offer.deviceName, 'Lynx 123');
    expect(s.offer.files, hasLength(2));
    expect(s.offer.totalSize, big.length + files[1].size);

    final progress = <int>[];
    final p0 = await s.download(s.offer.files[0], dst, onProgress: (r, _) => progress.add(r));
    final p1 = await s.download(s.offer.files[1], dst);
    expect(File(p0).readAsBytesSync(), big);
    expect(progress.last, big.length);
    // Nom piégé « ../../notes.txt » : rangé dans le dossier de réception, jamais au-dessus.
    expect(p1, '${dst.path}${Platform.pathSeparator}notes.txt');
    expect(File(p1).readAsStringSync(), 'Bonjour à tous 👋');

    // Deuxième réception du même fichier : pas d'écrasement.
    final again = await s.download(s.offer.files[1], dst);
    expect(again.endsWith('notes (1).txt'), isTrue);

    await s.markDone();
    expect(host.peers.values.single.finished, isTrue);
    expect(host.peers.values.single.sent, greaterThanOrEqualTo(big.length));
  });

  test('reprise après coupure (en-tête Range)', () async {
    final host = await startHost();
    addTearDown(host.stop);
    final s = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(s.close);
    final f = s.offer.files[0];
    File('${dst.path}/.${sanitizeFileName(f.name)}.${f.id}.part').writeAsBytesSync(big.sublist(0, 1000000));
    var first = -1;
    final path = await s.download(f, dst, onProgress: (r, _) => first = first < 0 ? r : first);
    expect(first, greaterThan(1000000), reason: 'la suite reprend après les octets déjà reçus');
    expect(File(path).readAsBytesSync(), big);
  });

  test('gros fichier : plusieurs connexions en parallèle, reprise d’un transfert coupé', () async {
    final huge = List<int>.generate(21 * 1024 * 1024 + 123, (i) => (i * 31 + (i >> 11)) & 0xFF);
    final hp = '${src.path}/film.mkv';
    File(hp).writeAsBytesSync(huge);
    files = [HostFile(id: 'h', name: 'film.mkv', path: hp, size: huge.length)];
    final host = await startHost();
    addTearDown(host.stop);

    // 1er essai interrompu en cours de route.
    final s1 = await PeerSession.connect(ticketFor(host), attempts: 1);
    final f = s1.offer.files.single;
    var cut = false;
    await expectLater(
      s1.download(
        f,
        dst,
        onProgress: (r, _) {
          if (r > 0 && !cut) {
            cut = true;
            s1.cancel();
          }
        },
      ),
      throwsA(isA<TransferException>()),
    );
    final part = '${dst.path}/.film.mkv.h.part';
    expect(File('$part.plan').existsSync(), isTrue, reason: 'le plan des morceaux est gardé pour reprendre');
    // Les morceaux avancent en parallèle : plusieurs connexions ont servi.
    expect(host.peers.values.single.sentByFile['h'], isNotNull);

    // 2e essai : reprend chaque morceau là où il s'était arrêté.
    final s2 = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(s2.close);
    var first = -1;
    final path = await s2.download(f, dst, onProgress: (r, _) => first = first < 0 ? r : first);
    expect(first, greaterThanOrEqualTo(1024 * 1024), reason: 'ce qui était reçu n’est pas retéléchargé');
    expect(File(path).lengthSync(), huge.length);
    expect(File(path).readAsBytesSync(), huge);
    expect(File('$part.plan').existsSync(), isFalse);
    expect(File(part).existsSync(), isFalse);
  });

  test('l’expéditeur annule : le destinataire est prévenu, le nom est connu', () async {
    final host = await startHost();
    addTearDown(host.stop);
    PeerSession.clientName = 'Panda 456';
    addTearDown(() => PeerSession.clientName = '');
    final s = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(s.close);
    final peer = host.peers.values.single;
    expect(peer.name, 'Panda 456');
    host.cancelPeer(peer.address);
    expect(peer.cancelled, isTrue);
    await expectLater(
      s.download(s.offer.files[0], dst),
      throwsA(isA<TransferException>().having((e) => e.message, 'message', kCancelledBySender)),
    );
  });

  test('l’expéditeur annule pendant l’envoi : le téléchargement s’arrête', () async {
    final huge = List<int>.generate(24 * 1024 * 1024, (i) => i & 0xFF);
    final hp = '${src.path}/gros.bin';
    File(hp).writeAsBytesSync(huge);
    files = [HostFile(id: 'g', name: 'gros.bin', path: hp, size: huge.length)];
    final host = await startHost();
    addTearDown(host.stop);
    final s = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(s.close);
    var stopped = false;
    await expectLater(
      s.download(
        s.offer.files.single,
        dst,
        onProgress: (r, _) {
          if (!stopped) {
            stopped = true;
            host.cancelPeer(host.peers.values.single.address);
          }
        },
      ),
      throwsA(isA<TransferException>().having((e) => e.message, 'message', kCancelledBySender)),
    );
    PeerSession.discardPartial(s.offer.files.single, dst);
    expect(dst.listSync(), isEmpty, reason: 'rien de partiel ne reste');
  });

  test('le destinataire annule : l’expéditeur le voit', () async {
    final host = await startHost();
    addTearDown(host.stop);
    final s = await PeerSession.connect(ticketFor(host), attempts: 1);
    await s.cancelTransfer();
    expect(s.isCancelled, isTrue);
    final peer = host.peers.values.single;
    expect(peer.cancelledByPeer, isTrue);
    expect(peer.stopped, isTrue);

    // Il revient plus tard : c'est un nouveau transfert.
    final again = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(again.close);
    expect(host.peers.values.single.cancelledByPeer, isFalse);
  });

  test('jusqu’à 10 téléphones : au-delà, refus clair ; connexions réparties', () async {
    final host = await startHost();
    addTearDown(host.stop);
    var s = await PeerSession.connect(ticketFor(host), attempts: 1);
    expect(s.connections, 4, reason: 'un seul téléphone : toutes les connexions');
    expect(s.parallelFiles, 3);
    s.close();

    // 5 autres téléphones reçoivent déjà : chacun en ouvre moins.
    for (var i = 0; i < 5; i++) {
      host.peers['10.0.0.$i'] = PeerProgress('10.0.0.$i');
    }
    s = await PeerSession.connect(ticketFor(host), attempts: 1);
    expect(s.connections, 1);
    expect(s.parallelFiles, 2);
    // Ça marche toujours, octet pour octet.
    expect(File(await s.download(s.offer.files[0], dst)).readAsBytesSync(), big);
    final me = host.peers['127.0.0.1']!;
    expect(me.current, 'vidéo vacances.mp4');
    expect(me.filesDone(host.files), 1);
    s.close();

    // 10 téléphones : le onzième est refusé.
    host.peers.remove('127.0.0.1');
    for (var i = 5; i < kMaxPeers; i++) {
      host.peers['10.0.0.$i'] = PeerProgress('10.0.0.$i');
    }
    expect(host.activePeers, kMaxPeers);
    await expectLater(
      PeerSession.connect(ticketFor(host), attempts: 1),
      throwsA(isA<TransferException>().having((e) => e.message, 'message', kTooManyPeers)),
    );
    // Un téléphone a fini : une place se libère.
    host.peers['10.0.0.0']!.finished = true;
    final ok = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(ok.close);
    expect(host.activePeers, kMaxPeers);
  });

  test('sans le bon jeton : refusé', () async {
    final host = await startHost();
    addTearDown(host.stop);
    final bad = ConnectTicket(hosts: ['127.0.0.1'], port: host.boundPort, token: 'x' * 32, deviceName: 'x');
    expect(() => PeerSession.connect(bad, attempts: 1), throwsA(isA<TransferException>()));
    final res = await http.get(Uri.parse('http://127.0.0.1:${host.boundPort}/file/f0'));
    expect(res.statusCode, 401);
  });

  test('connexion par code PIN, limitée à 5 essais', () async {
    final host = await startHost();
    addTearDown(host.stop);
    final pin = host.pin;
    final wrong = pin == '1111' ? '2222' : '1111';
    await expectLater(PeerSession.pair('127.0.0.1', host.boundPort, wrong), throwsA(isA<TransferException>()));
    final s = await PeerSession.pair('127.0.0.1', host.boundPort, pin);
    expect(s.offer.files, hasLength(2));
    s.close();
    for (var i = 0; i < 5; i++) {
      try {
        await PeerSession.pair('127.0.0.1', host.boundPort, pin == '0000' ? '9999' : '0000');
      } catch (_) {}
    }
    expect(host.pin, isNot(pin), reason: 'le code change après 5 erreurs');
  });

  test('mise à jour hors ligne : l’app passe d’un appareil à l’autre', () async {
    final apk = File('${src.path}/base.apk')..writeAsBytesSync(List.filled(5000, 7));
    final host = await startHost(apk: apk.path);
    addTearDown(host.stop);
    final s = await PeerSession.connect(ticketFor(host), attempts: 1);
    addTearDown(s.close);
    expect(s.offer.canShareApp, isTrue);
    expect(s.offer.appSize, 5000);
    expect(isNewer(s.offer.appVersion, s.offer.appBuild, '1.1.0', 4), isTrue);
    final p = await s.download(const OfferedFile(id: '_app', name: 'Share it.apk', size: 5000), dst, appUpdate: true);
    expect(File(p).lengthSync(), 5000);
  });

  test('appareils à proximité : annonce UDP reçue', () async {
    final scanner = NearbyScanner();
    final ok = await scanner.start();
    if (!ok) return markTestSkipped('UDP indisponible ici');
    addTearDown(scanner.stop);
    final found = scanner.devices.first.timeout(const Duration(seconds: 5));
    final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    const beacon = Beacon(deviceName: 'Koala 1', port: 40000, sessionId: 'abc', fileCount: 3);
    for (var i = 0; i < 3; i++) {
      sock.send(beacon.encode(), InternetAddress.loopbackIPv4, kDiscoveryPort);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final list = await found;
    sock.close();
    expect(list.single.beacon.deviceName, 'Koala 1');
    expect(list.single.beacon.fileCount, 3);
    expect(list.single.address, '127.0.0.1');
  });

  group('OTA en ligne', () {
    final apkBytes = utf8.encode('faux apk');
    final sha = sha256.convert(apkBytes).toString();
    http.Client client({String version = '1.3.0', int build = 9, String? hash}) => MockClient((r) async {
      if (r.url.path.endsWith('version.json')) {
        return http.Response(
          jsonEncode({
            'version': version,
            'build': build,
            'apk': 'https://x.test/share-it.apk',
            'sha256': hash ?? sha,
            'notes': 'Nouveautés',
          }),
          200,
        );
      }
      return http.Response.bytes(apkBytes, 200);
    });

    test('détecte une version plus récente', () async {
      final u = Updater(currentVersion: '1.2.0', currentBuild: 5, client: client(), url: 'https://x.test/version.json');
      final info = await u.check();
      expect(info?.version, '1.3.0');
      expect(info?.notes, 'Nouveautés');
    });

    test('déjà à jour ou hors ligne : rien', () async {
      final same = Updater(currentVersion: '1.3.0', currentBuild: 9, client: client(), url: 'https://x.test/version.json');
      expect(await same.check(), isNull);
      final offline = Updater(
        currentVersion: '1.0.0',
        currentBuild: 1,
        client: MockClient((_) async => throw const SocketException('hors ligne')),
        url: 'https://x.test/version.json',
      );
      expect(await offline.check(), isNull);
      final none = Updater(currentVersion: '1.0.0', currentBuild: 1, url: '');
      expect(await none.check(), isNull);
    });

    test('APK vérifié par empreinte SHA-256', () async {
      final u = Updater(currentVersion: '1.2.0', currentBuild: 5, client: client(), url: 'https://x.test/version.json');
      final info = (await u.check())!;
      final path = await u.download(info, into: dst);
      expect(File(path).readAsBytesSync(), apkBytes);

      final bad = Updater(
        currentVersion: '1.2.0',
        currentBuild: 5,
        client: client(hash: 'a' * 64),
        url: 'https://x.test/version.json',
      );
      final badInfo = (await bad.check())!;
      await expectLater(bad.download(badInfo, into: dst), throwsA(isA<Exception>()));
      expect(File('${dst.path}/share-it-9.apk').existsSync(), isFalse, reason: 'fichier corrompu supprimé');
    });
  });

  group('outils', () {
    test('noms de fichiers nettoyés', () {
      expect(sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(sanitizeFileName(r'C:\x\photo.jpg'), 'photo.jpg');
      expect(sanitizeFileName('.cache'), 'cache');
      expect(sanitizeFileName('a<b>?.txt'), 'a_b__.txt');
    });

    test('comparaison de versions', () {
      expect(isNewer('1.2.0', 0, '1.1.9', 0), isTrue);
      expect(isNewer('1.0.0', 3, '1.0.0', 2), isTrue);
      expect(isNewer('1.0.0', 2, '1.0.0', 2), isFalse);
      expect(isNewer('0.9.0', 0, '1.0.0', 0), isFalse);
    });

    test('comportement selon l’extension', () {
      expect(kindOf('IMG_0001.HEIC'), FileKind.image);
      expect(kindOf('film.mkv'), FileKind.video);
      expect(kindOf('son.opus'), FileKind.audio);
      expect(kindOf('data.json'), FileKind.data);
      expect(kindOf('compta.csv'), FileKind.table);
      expect(kindOf('main.dart'), FileKind.code);
      expect(kindOf('contacts.vcf'), FileKind.contact);
      expect(kindOf('jeu.apk'), FileKind.app);
      expect(kindOf('rapport.pdf'), FileKind.pdf);
      expect(kindOf('archive.tar.gz'), FileKind.archive);
      expect(kindOf('sans_extension'), FileKind.other);
      expect(kindOf('.bashrc'), FileKind.other);
      expect(isInstallableApk('Jeu.APK'), isTrue);
      expect(isBrowsableArchive('a.zip'), isTrue);
      expect(kindOf('rapport.docx'), FileKind.document);
      expect(kindOf('cours.pptx'), FileKind.presentation);
    });
  });
}
