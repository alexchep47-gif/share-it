import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/file_types.dart';
import '../core/native.dart';
import '../core/storage.dart';
import '../state/app_state.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'host_screen.dart';
import 'open_file.dart';
import 'receive_screen.dart';
import 'send_pick_screen.dart';
import 'history_tab.dart';
import 'settings_tab.dart';
import 'viewer_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Vérification OTA silencieuse : sans internet, rien ne se passe.
      AppScope.read(context).checkForUpdate();
      // Share it lancé avec « Ouvrir avec » depuis une autre application.
      openFileFromOtherApp(context);
    });
    _opened = Native.onFileOpened.listen((_) {
      if (mounted) openFileFromOtherApp(context);
    });
  }

  StreamSubscription<void>? _opened;

  @override
  void dispose() {
    _opened?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Share it', 'Fichiers reçus', 'Historique', 'Réglages'];
    return Scaffold(
      appBar: AppBar(
        title: _tab == 0 ? const Row(children: [AppLogo(size: 30), SizedBox(width: 10), Text('Share it')]) : Text(titles[_tab]),
      ),
      body: SafeArea(
        child: IndexedStack(
          index: _tab,
          children: [
            HomeTab(onOpenTab: (i) => setState(() => _tab = i)),
            const FilesTab(),
            const HistoryTab(),
            const SettingsTab(),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Accueil'),
          NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder_rounded), label: 'Fichiers'),
          NavigationDestination(icon: Icon(Icons.history_rounded), label: 'Historique'),
          NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune_rounded), label: 'Réglages'),
        ],
      ),
    );
  }
}

class HomeTab extends StatelessWidget {
  const HomeTab({super.key, required this.onOpenTab});
  final void Function(int) onOpenTab;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = AppScope.of(context);
    return Constrained(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          if (s.update != null) ...[
            Card(
              child: ListTile(
                leading: Icon(Icons.system_update_rounded, color: t.colorScheme.primary),
                title: Text('Version ${s.update!.version} disponible'),
                subtitle: const Text('Touche pour mettre à jour'),
                onTap: () => onOpenTab(3),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Text('Tu es « ${s.deviceName} »', style: t.textTheme.bodySmall?.copyWith(fontSize: 15)),
          const SizedBox(height: 4),
          Text('Partage tout,\nsans internet.', style: t.textTheme.displaySmall),
          const SizedBox(height: 24),
          _ActionCard(
            key: const Key('send-card'),
            primary: true,
            icon: Icons.north_east_rounded,
            title: 'Envoyer',
            text: 'Photos, vidéos, musique, documents, applications…',
            onTap: () => Navigator.of(context).push(SendPickScreen.route()),
          ),
          const SizedBox(height: 12),
          _ActionCard(
            key: const Key('receive-card'),
            icon: Icons.south_west_rounded,
            title: 'Recevoir',
            text: 'Scanne le code affiché sur l’autre téléphone.',
            onTap: () => Navigator.of(context).push(ReceiveScreen.route()),
          ),
          const SizedBox(height: 12),
          _ActionCard(
            key: const Key('open-card'),
            icon: Icons.folder_open_rounded,
            title: 'Ouvrir un fichier',
            text: 'Lis n’importe quel fichier du téléphone : documents, vidéos, livres, musique…',
            onTap: () => pickAndOpenFile(context),
          ),
          const SizedBox(height: 28),
          const SectionTitle('Comment ça marche'),
          const _Step(n: 1, title: 'Choisis quoi envoyer', text: 'Fichiers de tout type ou applications installées.'),
          const _Step(
            n: 2,
            title: 'Un code apparaît',
            text: 'Ton téléphone crée son propre réseau : pas besoin de Wi-Fi ni de forfait.',
          ),
          const _Step(
            n: 3,
            title: 'Les autres le scannent',
            text: 'Jusqu’à 10 personnes reçoivent en même temps, rapidement. Aucun compte.',
          ),
          const _Step(
            n: 4,
            title: 'Tu peux quitter l’app',
            text: 'Le transfert continue. Baisse la barre de notifications pour suivre l’avancement.',
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () => shareThisApp(context),
            icon: const Icon(Icons.share_rounded),
            label: const Text('Donner Share it à un ami'),
          ),
        ],
      ),
    );
  }
}

/// Fichiers reçus, filtrables par type, ouverts dans le lecteur intégré.
class FilesTab extends StatefulWidget {
  const FilesTab({super.key});

  @override
  State<FilesTab> createState() => _FilesTabState();
}

class _FilesTabState extends State<FilesTab> {
  Future<List<ReceivedFile>>? _future;
  int _version = -1;
  FileKind? _filter;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = AppScope.of(context).filesVersion;
    if (v != _version) {
      _version = v;
      _future = Storage.listReceived();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ReceivedFile>>(
    future: _future,
    builder: (context, snap) {
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final all = snap.data!;
      if (all.isEmpty) {
        return EmptyState(
          icon: Icons.folder_open_rounded,
          title: 'Aucun fichier reçu',
          text: 'Ce que tu reçois apparaît ici, prêt à être ouvert.',
          action: OutlinedButton.icon(
            onPressed: () => pickAndOpenFile(context),
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('Ouvrir un fichier du téléphone'),
          ),
        );
      }
      final kinds = {for (final f in all) f.kind}.toList()..sort((a, b) => a.index.compareTo(b.index));
      final shown = _filter == null ? all : all.where((f) => f.kind == _filter).toList();
      return Constrained(
        child: RefreshIndicator(
          onRefresh: () async {
            setState(() => _future = Storage.listReceived());
            await _future;
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            children: [
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _chip('Tout (${all.length})', _filter == null, () => setState(() => _filter = null)),
                    for (final k in kinds) _chip(k.label, _filter == k, () => setState(() => _filter = k)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => pickAndOpenFile(context),
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('Ouvrir un autre fichier du téléphone'),
              ),
              const SizedBox(height: 10),
              for (final f in shown)
                FileRow(
                  title: f.name,
                  kind: f.kind,
                  subtitle: '${f.kind.label} · ${formatBytes(f.size)} · ${relativeDate(f.modified)}',
                  onTap: () => Navigator.of(context).push(ViewerScreen.route(f.file)),
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _chip(String label, bool on, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(label: Text(label), selected: on, onSelected: (_) => onTap(), showCheckmark: false),
  );
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.onTap,
    this.primary = false,
  });
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final fg = primary ? cs.onPrimary : cs.onSurface;
    return Material(
      color: primary ? cs.primary : cs.surfaceContainer,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: t.textTheme.headlineSmall?.copyWith(color: fg)),
                    const SizedBox(height: 6),
                    Text(text, style: t.textTheme.bodyMedium?.copyWith(color: fg.withValues(alpha: 0.78))),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: primary ? cs.onPrimary.withValues(alpha: 0.12) : cs.surfaceContainerHigh,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: fg, size: 26),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.title, required this.text});
  final int n;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHigh, shape: BoxShape.circle),
            child: Text('$n', style: t.textTheme.labelLarge),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(text, style: t.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
