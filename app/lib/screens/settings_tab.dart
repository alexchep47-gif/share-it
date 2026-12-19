import 'package:material_ui/material_ui.dart';

import '../core/updater.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import 'host_screen.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  bool _checking = false;
  double? _progress;

  Future<void> _check() async {
    setState(() => _checking = true);
    final s = AppScope.read(context);
    final u = await s.checkForUpdate();
    if (!mounted) return;
    setState(() => _checking = false);
    if (u == null) {
      showInfo(
        context,
        kUpdateUrl.isEmpty
            ? 'Les mises à jour par internet ne sont pas disponibles pour cette version.'
            : 'Share it est à jour (ou pas de connexion).',
      );
    }
  }

  Future<void> _install(UpdateInfo u) async {
    final s = AppScope.read(context);
    setState(() => _progress = 0);
    try {
      final path = await Updater(
        currentVersion: s.version,
        currentBuild: s.build,
      ).download(u, onProgress: (p) => mounted ? setState(() => _progress = p) : null);
      final err = await Updater.install(path);
      if (err != null && mounted) showInfo(context, 'Installation impossible : $err');
    } catch (e) {
      if (mounted) showInfo(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _rename() async {
    final s = AppScope.read(context);
    final c = TextEditingController(text: s.deviceName);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Nom de l’appareil'),
        content: TextField(controller: c, autofocus: true, maxLength: 40),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok == true) await s.setDeviceName(c.text);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = AppScope.of(context);
    final u = s.update;
    return Constrained(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        children: [
          const SectionTitle('Cet appareil'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.smartphone_rounded),
              title: Text(s.deviceName),
              subtitle: const Text('Nom visible par les autres appareils'),
              trailing: const Icon(Icons.edit_rounded),
              onTap: _rename,
            ),
          ),
          const SizedBox(height: 20),
          const SectionTitle('Apparence'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: ThemeMode.dark, label: Text('Sombre'), icon: Icon(Icons.dark_mode_rounded)),
                    ButtonSegment(value: ThemeMode.light, label: Text('Clair'), icon: Icon(Icons.light_mode_rounded)),
                    ButtonSegment(value: ThemeMode.system, label: Text('Auto'), icon: Icon(Icons.contrast_rounded)),
                  ],
                  selected: {s.themeMode},
                  onSelectionChanged: (v) => s.setTheme(v.first),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const SectionTitle('Mises à jour'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Version ${s.version}', style: t.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  if (u != null) ...[
                    Text('Nouvelle version ${u.version} disponible.', style: t.textTheme.bodyMedium),
                    if (u.notes.isNotEmpty) ...[const SizedBox(height: 6), Text(u.notes, style: t.textTheme.bodySmall)],
                    const SizedBox(height: 14),
                    if (_progress != null)
                      LinearProgressIndicator(value: _progress)
                    else
                      FilledButton.icon(
                        onPressed: () => _install(u),
                        icon: const Icon(Icons.system_update_rounded),
                        label: const Text('Télécharger et installer'),
                      ),
                  ] else ...[
                    Text(
                      'Avec internet : la mise à jour est vérifiée avant d’être installée. Sans internet : un ami qui a une version plus récente te la transmet pendant un échange.',
                      style: t.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _checking ? null : _check,
                      icon: _checking
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.refresh_rounded),
                      label: const Text('Rechercher une mise à jour'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () => shareThisApp(context),
            icon: const Icon(Icons.share_rounded),
            label: const Text('Donner Share it à un ami (hors ligne)'),
          ),
          const SizedBox(height: 28),
          Center(child: Text('Aucun compte · Aucune donnée envoyée sur internet', style: t.textTheme.bodySmall)),
        ],
      ),
    );
  }
}
