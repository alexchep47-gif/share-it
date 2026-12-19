import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'formats.dart';
import 'viewer_common.dart';

/// Aperçu d'une police TrueType / OpenType, chargée à la volée.
class FontView extends StatefulWidget {
  const FontView({super.key, required this.file, required this.fallbackActions});
  final File file;
  final List<Widget> fallbackActions;

  @override
  State<FontView> createState() => _FontViewState();
}

class _FontViewState extends State<FontView> {
  String? _family;
  String? _name;
  String? _error;
  final _sample = TextEditingController(text: 'Portez ce vieux whisky au juge blond qui fume.');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _sample.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final Uint8List bytes = await widget.file.readAsBytes();
      final family = 'shareit_preview_${widget.file.path.hashCode}_${bytes.length}';
      final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      if (mounted) {
        setState(() {
          _family = family;
          _name = fontFullName(bytes);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Cette police ne peut pas être affichée (WOFF ou fichier abîmé).');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return FileCard(file: widget.file, note: _error, actions: widget.fallbackActions);
    if (_family == null) return const Center(child: CircularProgressIndicator());
    final t = Theme.of(context);
    TextStyle f(double size, {FontWeight? w}) =>
        TextStyle(fontFamily: _family, fontSize: size, fontWeight: w, color: t.colorScheme.onSurface, height: 1.3);
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Text(_name ?? widget.file.uri.pathSegments.last, style: f(30)),
        const SizedBox(height: 4),
        Text('Aperçu de la police', style: t.textTheme.bodySmall),
        const SizedBox(height: 20),
        TextField(
          controller: _sample,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Texte d’essai'),
        ),
        const SizedBox(height: 24),
        for (final s in const [14.0, 18.0, 24.0, 32.0, 44.0]) ...[
          Text('${s.toInt()} pt', style: t.textTheme.labelSmall),
          Text(_sample.text, style: f(s)),
          const SizedBox(height: 16),
        ],
        const Divider(height: 32),
        Text(
          'ABCDEFGHIJKLMNOPQRSTUVWXYZ\nabcdefghijklmnopqrstuvwxyz\n0123456789 àâçéèêëîïôùûüœ\n!?.,;:«»()[]{}@#€\$%&*+-=/',
          style: f(20),
        ),
      ],
    );
  }
}
