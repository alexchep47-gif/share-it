import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/native.dart';
import 'viewer_common.dart';

/// Lecteur PDF intégré : rendu par le moteur PDF d'Android, page par page,
/// à la demande (mémoire constante, même pour un gros document).
class PdfView extends StatefulWidget {
  const PdfView({super.key, required this.file, required this.fallbackActions});
  final File file;
  final List<Widget> fallbackActions;

  @override
  State<PdfView> createState() => _PdfViewState();
}

class _PdfViewState extends State<PdfView> {
  PdfDoc? _doc;
  String? _error;
  final _cache = <int, Uint8List>{};
  final _order = <int>[];
  final _pending = <int>{};
  final _scroll = ScrollController();
  int _current = 0;
  double _renderWidth = 0;
  final _heights = <double>[];
  static const _gap = 12.0, _maxCached = 10;

  @override
  void initState() {
    super.initState();
    _open();
    _scroll.addListener(_onScroll);
  }

  Future<void> _open() async {
    try {
      final d = await Native.pdfOpen(widget.file.path);
      if (!mounted) {
        if (d != null) Native.pdfClose(d.id);
        return;
      }
      setState(() {
        _doc = d;
        if (d == null) _error = 'Le lecteur PDF n’est disponible que sur Android.';
        if (d != null && d.pageCount == 0) _error = 'Ce PDF ne contient aucune page.';
      });
    } on NativeException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.message == 'protected'
              ? 'Ce PDF est protégé par un mot de passe.'
              : 'Ce PDF est abîmé ou ne peut pas être lu.',
        );
      }
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    final d = _doc;
    if (d != null) Native.pdfClose(d.id);
    super.dispose();
  }

  void _onScroll() {
    if (_heights.isEmpty) return;
    final y = _scroll.offset + 1;
    var acc = 0.0;
    for (var i = 0; i < _heights.length; i++) {
      acc += _heights[i] + _gap;
      if (acc > y) {
        if (i != _current) setState(() => _current = i);
        return;
      }
    }
  }

  Future<void> _render(int page, int width) async {
    final d = _doc;
    if (d == null || _pending.contains(page)) return;
    _pending.add(page);
    try {
      final img = await Native.pdfRender(d.id, page, width);
      if (!mounted || img == null) return;
      setState(() {
        _cache[page] = img;
        _order
          ..remove(page)
          ..add(page);
        while (_order.length > _maxCached) {
          _cache.remove(_order.removeAt(0));
        }
      });
    } catch (_) {
      // Page illisible : elle reste en gris.
    } finally {
      _pending.remove(page);
    }
  }

  Future<void> _goTo() async {
    final d = _doc!;
    final c = TextEditingController();
    final n = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aller à la page'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: '1 – ${d.pageCount}'),
          onSubmitted: (v) => Navigator.of(ctx).pop(int.tryParse(v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(int.tryParse(c.text)), child: const Text('Aller')),
        ],
      ),
    );
    if (n == null || n < 1 || n > d.pageCount || !_scroll.hasClients) return;
    var y = 0.0;
    for (var i = 0; i < n - 1; i++) {
      y += _heights[i] + _gap;
    }
    _scroll.jumpTo(y.clamp(0, _scroll.position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return FileCard(file: widget.file, note: _error, actions: widget.fallbackActions);
    final d = _doc;
    if (d == null) return const Center(child: CircularProgressIndicator());
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final w = (box.maxWidth - 24).clamp(100.0, 900.0);
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final px = (w * dpr).round().clamp(320, 2000);
        if (px != _renderWidth) {
          _renderWidth = px.toDouble();
          _cache.clear();
          _order.clear();
        }
        _heights
          ..clear()
          ..addAll(d.aspectRatios.map((r) => w / (r <= 0 ? 0.707 : r)));
        return Stack(
          children: [
            ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(vertical: 12),
              itemCount: d.pageCount,
              itemBuilder: (c, i) {
                final img = _cache[i];
                if (img == null) _render(i, px);
                return Padding(
                  padding: const EdgeInsets.only(bottom: _gap),
                  child: Center(
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => _PdfPageZoom(doc: d, page: i, width: (px * 2).clamp(800, 3000)),
                        ),
                      ),
                      child: Container(
                        width: w,
                        height: _heights[i],
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                          boxShadow: [
                            BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 8, offset: const Offset(0, 2)),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: img == null
                            ? const Center(
                                child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            : Image.memory(img, fit: BoxFit.fill, gaplessPlayback: true),
                      ),
                    ),
                  ),
                );
              },
            ),
            Positioned(
              right: 16,
              bottom: 16,
              child: Material(
                color: cs.inverseSurface,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _goTo,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Text(
                      '${_current + 1} / ${d.pageCount}',
                      style: TextStyle(color: cs.onInverseSurface, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PdfPageZoom extends StatefulWidget {
  const _PdfPageZoom({required this.doc, required this.page, required this.width});
  final PdfDoc doc;
  final int page;
  final int width;

  @override
  State<_PdfPageZoom> createState() => _PdfPageZoomState();
}

class _PdfPageZoomState extends State<_PdfPageZoom> {
  Uint8List? _img;

  @override
  void initState() {
    super.initState();
    Native.pdfRender(widget.doc.id, widget.page, widget.width)
        .then((b) {
          if (mounted) setState(() => _img = b);
        })
        .catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF2A2D33),
    appBar: AppBar(title: Text('Page ${widget.page + 1} / ${widget.doc.pageCount}')),
    body: _img == null
        ? const Center(child: CircularProgressIndicator())
        : InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(_img!))),
  );
}
