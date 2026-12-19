import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../util/format.dart';
import 'viewer_common.dart';

/// Lecteur hexadécimal : ouvre n'importe quel fichier, quelle que soit sa
/// taille (lecture par blocs, à la demande).
class HexView extends StatefulWidget {
  const HexView({super.key, required this.file, this.note});
  final File file;
  final String? note;

  @override
  State<HexView> createState() => _HexViewState();
}

class _HexViewState extends State<HexView> {
  static const _block = 16 * 1024, _perRow = 16, _rowH = 22.0;
  RandomAccessFile? _raf;
  int _len = 0;
  final _blocks = <int, Uint8List>{};
  final _loading = <int>{};
  final _scroll = ScrollController();
  String? _error;
  Future<void> _queue = Future.value();

  @override
  void initState() {
    super.initState();
    _openFile();
  }

  Future<void> _openFile() async {
    try {
      final raf = await widget.file.open();
      final len = await raf.length();
      if (!mounted) {
        await raf.close();
        return;
      }
      setState(() {
        _raf = raf;
        _len = len;
      });
    } catch (e) {
      if (mounted) setState(() => _error = viewerErrorText(e));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    final raf = _raf;
    _raf = null;
    _queue.whenComplete(() => raf?.close());
    super.dispose();
  }

  void _load(int b) {
    if (_loading.contains(b) || _blocks.containsKey(b)) return;
    _loading.add(b);
    // Les lectures sont mises en file : un RandomAccessFile n'accepte qu'une opération à la fois.
    _queue = _queue
        .then((_) async {
          final raf = _raf;
          if (raf == null) return;
          await raf.setPosition(b * _block);
          final data = await raf.read(_block);
          if (!mounted) return;
          setState(() {
            _blocks[b] = data;
            if (_blocks.length > 64) _blocks.remove(_blocks.keys.first);
          });
        })
        .catchError((Object _) {})
        .whenComplete(() => _loading.remove(b));
  }

  String _hex(int v) => v.toRadixString(16).padLeft(2, '0');

  Future<void> _goTo() async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aller à la position'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Ex. 1F40 (hexadécimal) ou 8000'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(c.text), child: const Text('Aller')),
        ],
      ),
    );
    if (v == null || v.trim().isEmpty || !_scroll.hasClients) return;
    final s = v.trim().toLowerCase().replaceFirst('0x', '');
    final off = RegExp(r'[a-f]').hasMatch(s) ? int.tryParse(s, radix: 16) : int.tryParse(s);
    if (off == null) return;
    _scroll.jumpTo(((off ~/ _perRow) * _rowH).clamp(0, _scroll.position.maxScrollExtent).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return FileCard(file: widget.file, note: _error);
    if (_raf == null) return const Center(child: CircularProgressIndicator());
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final rows = (_len + _perRow - 1) ~/ _perRow;
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: cs.onSurface, height: 1.2);
    final dim = mono.copyWith(color: cs.onSurfaceVariant);
    return Column(
      children: [
        if (widget.note != null) ViewerNote(widget.note!),
        Material(
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                Expanded(child: Text('Contenu brut · ${formatBytes(_len)}', style: t.textTheme.titleSmall)),
                TextButton.icon(
                  onPressed: _goTo,
                  icon: const Icon(Icons.my_location_rounded, size: 18),
                  label: const Text('Position'),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _len == 0
              ? const Center(child: Text('Fichier vide.'))
              : SelectionArea(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: 620,
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemExtent: _rowH,
                        itemCount: rows,
                        itemBuilder: (c, r) {
                          final off = r * _perRow;
                          final b = off ~/ _block;
                          final data = _blocks[b];
                          if (data == null) {
                            _load(b);
                            return Text(off.toRadixString(16).padLeft(8, '0'), style: dim);
                          }
                          final start = off - b * _block;
                          final end = (start + _perRow).clamp(0, data.length);
                          final bytes = start < data.length ? data.sublist(start, end) : Uint8List(0);
                          final hex = StringBuffer();
                          final ascii = StringBuffer();
                          for (var i = 0; i < _perRow; i++) {
                            if (i < bytes.length) {
                              hex.write('${_hex(bytes[i])} ');
                              final ch = bytes[i];
                              ascii.write(ch >= 32 && ch < 127 ? String.fromCharCode(ch) : '·');
                            } else {
                              hex.write('   ');
                            }
                            if (i == 7) hex.write(' ');
                          }
                          return Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: '${off.toRadixString(16).padLeft(8, '0')}  ', style: dim),
                                TextSpan(text: hex.toString(), style: mono),
                                TextSpan(text: ' $ascii', style: dim),
                              ],
                            ),
                            maxLines: 1,
                            softWrap: false,
                          );
                        },
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}
