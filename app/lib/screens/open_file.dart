import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/native.dart';
import '../widgets/common.dart';
import 'viewer_screen.dart';

/// Ouvre n'importe quel fichier du téléphone dans les lecteurs de Share it,
/// sans avoir à l'envoyer ni à le recevoir.
Future<void> pickAndOpenFile(BuildContext context) async {
  try {
    final files = await FilePicker.pickFiles(type: FileType.any);
    final path = files.isEmpty ? null : files.first.path;
    if (path == null || !context.mounted) return;
    await Navigator.of(context).push(ViewerScreen.route(File(path), temporary: true));
  } catch (_) {
    if (context.mounted) showInfo(context, 'Impossible d’ouvrir le sélecteur de fichiers.');
  }
}

/// Fichier choisi dans une autre application avec « Ouvrir avec → Share it ».
Future<void> openFileFromOtherApp(BuildContext context) async {
  final name = await Native.openedFileName().catchError((_) => null);
  if (name == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _OpeningScreen(name: name)));
}

/// Le temps de copier le fichier (une longue vidéo peut prendre quelques secondes).
class _OpeningScreen extends StatefulWidget {
  const _OpeningScreen({required this.name});
  final String name;

  @override
  State<_OpeningScreen> createState() => _OpeningScreenState();
}

class _OpeningScreenState extends State<_OpeningScreen> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final path = await Native.takeOpenedFile();
      if (!mounted) return;
      if (path == null) {
        Navigator.of(context).pop();
        return;
      }
      await Navigator.of(context).pushReplacement(ViewerScreen.route(File(path), temporary: true));
    } on NativeException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.name, overflow: TextOverflow.ellipsis)),
    body: _error != null
        ? EmptyState(icon: Icons.error_outline_rounded, title: 'Ouverture impossible', text: _error!)
        : const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [CircularProgressIndicator(), SizedBox(height: 16), Text('Ouverture…')],
            ),
          ),
  );
}
