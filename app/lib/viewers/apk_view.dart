import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/file_types.dart';
import '../core/native.dart';
import '../widgets/common.dart';
import 'viewer_common.dart';

const _androidNames = {
  21: '5.0',
  22: '5.1',
  23: '6',
  24: '7',
  25: '7.1',
  26: '8',
  27: '8.1',
  28: '9',
  29: '10',
  30: '11',
  31: '12',
  32: '12L',
  33: '13',
  34: '14',
  35: '15',
  36: '16',
  37: '17',
};

String androidVersionName(int sdk) => 'Android ${_androidNames[sdk] ?? '$sdk'}';

/// Permissions sensibles, expliquées simplement.
const _sensitive = {
  'CAMERA': 'Caméra',
  'RECORD_AUDIO': 'Micro',
  'ACCESS_FINE_LOCATION': 'Position précise',
  'ACCESS_COARSE_LOCATION': 'Position approximative',
  'ACCESS_BACKGROUND_LOCATION': 'Position en arrière-plan',
  'READ_CONTACTS': 'Lire les contacts',
  'WRITE_CONTACTS': 'Modifier les contacts',
  'READ_SMS': 'Lire les SMS',
  'SEND_SMS': 'Envoyer des SMS',
  'RECEIVE_SMS': 'Recevoir des SMS',
  'CALL_PHONE': 'Passer des appels',
  'READ_CALL_LOG': 'Journal d’appels',
  'READ_PHONE_STATE': 'État du téléphone',
  'READ_EXTERNAL_STORAGE': 'Lire les fichiers',
  'WRITE_EXTERNAL_STORAGE': 'Modifier les fichiers',
  'MANAGE_EXTERNAL_STORAGE': 'Accès à tous les fichiers',
  'READ_MEDIA_IMAGES': 'Photos',
  'READ_MEDIA_VIDEO': 'Vidéos',
  'READ_MEDIA_AUDIO': 'Musique',
  'BODY_SENSORS': 'Capteurs corporels',
  'SYSTEM_ALERT_WINDOW': 'Afficher par-dessus les autres apps',
  'REQUEST_INSTALL_PACKAGES': 'Installer des applications',
  'BIND_ACCESSIBILITY_SERVICE': 'Service d’accessibilité',
  'BIND_DEVICE_ADMIN': 'Administration de l’appareil',
  'READ_CALENDAR': 'Lire l’agenda',
  'WRITE_CALENDAR': 'Modifier l’agenda',
  'POST_NOTIFICATIONS': 'Notifications',
};

/// Fiche d'une application Android reçue, avec installation.
class ApkView extends StatefulWidget {
  const ApkView({super.key, required this.file, required this.onInstall, required this.fallbackActions});
  final File file;
  final VoidCallback onInstall;
  final List<Widget> fallbackActions;

  @override
  State<ApkView> createState() => _ApkViewState();
}

class _ApkViewState extends State<ApkView> {
  late final Future<ApkInfo?> _info = Native.apkInfo(widget.file.path);

  @override
  Widget build(BuildContext context) => FutureBuilder<ApkInfo?>(
    future: _info,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      final info = snap.data;
      final install = FilledButton.icon(
        onPressed: widget.onInstall,
        icon: const Icon(Icons.install_mobile_rounded),
        label: Text(info?.installedVersion != null ? 'Mettre à jour l’application' : 'Installer l’application'),
      );
      if (info == null) {
        return FileCard(
          file: widget.file,
          kind: FileKind.app,
          note: snap.hasError
              ? 'Cette application semble abîmée.'
              : 'Android te demandera de confirmer l’installation. N’installe que des applications de confiance.',
          actions: [install, ...widget.fallbackActions],
        );
      }
      final t = Theme.of(context);
      final sensitive = [
        for (final p in info.permissions)
          if (_sensitive[p.split('.').last] != null) _sensitive[p.split('.').last]!,
      ];
      final tooOld = info.minSdk != null && info.minSdk! > 0;
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Center(
            child: info.icon != null
                ? ClipRRect(borderRadius: BorderRadius.circular(22), child: Image.memory(info.icon!, width: 88, height: 88))
                : const KindBadge(FileKind.app, size: 88),
          ),
          const SizedBox(height: 16),
          Text(info.label ?? widget.file.uri.pathSegments.last, textAlign: TextAlign.center, style: t.textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(info.package, textAlign: TextAlign.center, style: t.textTheme.bodySmall),
          const SizedBox(height: 20),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.tag_rounded),
                  title: const Text('Version'),
                  trailing: Text(info.version ?? '—'),
                ),
                if (info.installedVersion != null)
                  ListTile(
                    leading: const Icon(Icons.phone_android_rounded),
                    title: const Text('Déjà installée'),
                    trailing: Text(info.installedVersion!.isEmpty ? 'oui' : info.installedVersion!),
                  ),
                if (tooOld)
                  ListTile(
                    leading: const Icon(Icons.android_rounded),
                    title: const Text('Nécessite'),
                    trailing: Text('${androidVersionName(info.minSdk!)} ou plus'),
                  ),
                ListTile(
                  leading: const Icon(Icons.verified_user_rounded),
                  title: const Text('Autorisations demandées'),
                  trailing: Text('${info.permissions.length}'),
                ),
              ],
            ),
          ),
          if (sensitive.isNotEmpty) ...[
            const SizedBox(height: 16),
            const SectionTitle('Accès sensibles'),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final s in sensitive) Chip(label: Text(s))]),
          ],
          const SizedBox(height: 24),
          install,
          const SizedBox(height: 10),
          Text(
            'Android te demandera de confirmer. N’installe que des applications dont tu connais la provenance.',
            textAlign: TextAlign.center,
            style: t.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          for (final a in widget.fallbackActions) Padding(padding: const EdgeInsets.only(bottom: 8), child: a),
        ],
      );
    },
  );
}
