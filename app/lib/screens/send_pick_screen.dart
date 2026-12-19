import 'dart:typed_data';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/file_types.dart';
import '../core/native.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'host_screen.dart';

/// Élément choisi pour l'envoi : un fichier ou une application installée.
class SendItem {
  SendItem({required this.name, required this.path, required this.size, this.isApp = false, this.icon});
  final String name;
  final String path;
  final int size;
  final bool isApp;
  final Uint8List? icon;
}

/// Choix de ce qu'on envoie : fichiers, photos/vidéos, musique, applications.
class SendPickScreen extends StatefulWidget {
  const SendPickScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const SendPickScreen());

  @override
  State<SendPickScreen> createState() => _SendPickScreenState();
}

class _SendPickScreenState extends State<SendPickScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: Native.supported ? 2 : 1, vsync: this);
  final _selected = <String, SendItem>{};
  Future<List<InstalledApp>>? _apps;
  String _query = '';
  bool _picking = false;

  int get _total => _selected.values.fold(0, (a, s) => a + s.size);

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (_tabs.index == 1 && _apps == null) setState(() => _apps = Native.installedApps());
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _pick(FileType type) async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final files = await FilePicker.pickFiles(type: type);
      for (final f in files) {
        final p = f.path;
        if (p == null) continue;
        final size = await f.length() ?? File(p).lengthSync();
        _selected[p] = SendItem(name: f.name, path: p, size: size);
      }
    } catch (_) {
      if (mounted) showInfo(context, 'Impossible d’ouvrir le sélecteur de fichiers.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _toggleApp(InstalledApp a) {
    setState(() {
      if (_selected.containsKey(a.path)) {
        _selected.remove(a.path);
      } else {
        final safe = a.label.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        _selected[a.path] = SendItem(
          name: '$safe${a.version != null ? ' ${a.version}' : ''}.apk',
          path: a.path,
          size: a.size,
          isApp: true,
          icon: a.icon,
        );
      }
    });
  }

  void _send() {
    if (_selected.isEmpty) return;
    Navigator.of(context).push(HostScreen.route(_selected.values.toList()));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Envoyer'),
        bottom: Native.supported
            ? TabBar(
                controller: _tabs,
                indicatorColor: t.colorScheme.primary,
                labelColor: t.colorScheme.onSurface,
                unselectedLabelColor: t.colorScheme.onSurfaceVariant,
                tabs: const [
                  Tab(text: 'Fichiers'),
                  Tab(text: 'Applications'),
                ],
              )
            : null,
      ),
      body: SafeArea(
        child: Constrained(
          child: Column(
            children: [
              Expanded(
                child: TabBarView(controller: _tabs, children: [_filesTab(t), if (Native.supported) _appsTab(t)]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: FilledButton.icon(
                  key: const Key('send-button'),
                  onPressed: _selected.isEmpty ? null : _send,
                  icon: const Icon(Icons.north_east_rounded),
                  label: Text(
                    _selected.isEmpty
                        ? 'Choisis ce que tu veux envoyer'
                        : 'Envoyer ${_selected.length} élément${_selected.length > 1 ? 's' : ''} · ${formatBytes(_total)}',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filesTab(ThemeData t) {
    final files = _selected.values.where((s) => !s.isApp).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      children: [
        Row(
          children: [
            Expanded(
              child: _Source(icon: Icons.photo_library_rounded, label: 'Photos & vidéos', onTap: () => _pick(FileType.media)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Source(icon: Icons.library_music_rounded, label: 'Musique', onTap: () => _pick(FileType.audio)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Source(icon: Icons.folder_open_rounded, label: 'Tous fichiers', onTap: () => _pick(FileType.any)),
            ),
          ],
        ),
        if (_picking) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
        const SizedBox(height: 18),
        if (_selected.isNotEmpty) SectionTitle('Sélection · ${formatBytes(_total)}'),
        for (final s in _selected.values)
          FileRow(
            title: displayName(s.name, isApp: s.isApp),
            subtitle: '${s.isApp ? 'Application' : kindOf(s.name).label} · ${formatBytes(s.size)}',
            kind: kindOf(s.name),
            leading: s.icon != null
                ? ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(s.icon!, width: 46, height: 46))
                : null,
            trailing: IconButton(
              tooltip: 'Retirer',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => setState(() => _selected.remove(s.path)),
            ),
          ),
        if (files.isEmpty && _selected.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              'Tout type de fichier : photos, vidéos, musique, documents, fichiers compressés, applications…\nPas de limite de taille, pas besoin d’internet.',
              textAlign: TextAlign.center,
              style: t.textTheme.bodySmall?.copyWith(fontSize: 14),
            ),
          ),
      ],
    );
  }

  Widget _appsTab(ThemeData t) => FutureBuilder<List<InstalledApp>>(
    future: _apps,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snap.hasError || !snap.hasData) {
        return const EmptyState(
          icon: Icons.apps_rounded,
          title: 'Applications indisponibles',
          text: 'Impossible de lister les applications.',
        );
      }
      final apps = snap.data!
          .where((a) => !a.split && (_query.isEmpty || a.label.toLowerCase().contains(_query.toLowerCase())))
          .toList();
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(hintText: 'Rechercher une application', prefixIcon: Icon(Icons.search_rounded)),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              itemCount: apps.length,
              itemBuilder: (c, i) {
                final a = apps[i];
                final on = _selected.containsKey(a.path);
                return FileRow(
                  title: a.label,
                  subtitle: '${a.version ?? ''}${a.version != null ? ' · ' : ''}${formatBytes(a.size)}',
                  leading: a.icon != null
                      ? ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(a.icon!, width: 46, height: 46))
                      : const KindBadge(FileKind.app),
                  onTap: () => _toggleApp(a),
                  trailing: Checkbox(value: on, onChanged: (_) => _toggleApp(a)),
                );
              },
            ),
          ),
        ],
      );
    },
  );
}

class _Source extends StatelessWidget {
  const _Source({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Material(
      color: t.colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, size: 30, color: t.colorScheme.onSurface),
              const SizedBox(height: 8),
              Text(label, textAlign: TextAlign.center, style: t.textTheme.labelLarge),
            ],
          ),
        ),
      ),
    );
  }
}
