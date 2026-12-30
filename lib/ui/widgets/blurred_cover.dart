import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/paths.dart';

/// Розмитий фон з обкладинки. Розмиваємо один раз маленьку копію й далі лише розтягуємо її:
/// повноекранний ImageFilter.blur перераховувався б щокадру і «клав» телефони.
class BlurredCover extends StatefulWidget {
  const BlurredCover(this.coverFile, {super.key, this.opacity = 0.5});
  final String? coverFile;
  final double opacity;

  static Future<ui.Image?> render(String path) async {
    try {
      final codec = await ui.instantiateImageCodec(await File(path).readAsBytes(), targetWidth: 64);
      final src = (await codec.getNextFrame()).image;
      codec.dispose();
      final w = src.width.toDouble(), h = src.height.toDouble();
      final rec = ui.PictureRecorder();
      final rect = Rect.fromLTWH(0, 0, w, h);
      Canvas(rec, rect).drawImage(
        src,
        Offset.zero,
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7, tileMode: TileMode.clamp),
      );
      final pic = rec.endRecording();
      final out = await pic.toImage(src.width, src.height);
      pic.dispose();
      src.dispose();
      return out;
    } catch (_) {
      return null;
    }
  }

  @override
  State<BlurredCover> createState() => _BlurredCoverState();
}

class _BlurredCoverState extends State<BlurredCover> {
  ui.Image? _image;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(BlurredCover old) {
    super.didUpdateWidget(old);
    if (old.coverFile != widget.coverFile) _load();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final g = ++_generation;
    final path = AppPaths.cover(widget.coverFile);
    final img = path == null ? null : await BlurredCover.render(path);
    if (!mounted || g != _generation) {
      img?.dispose();
      return;
    }
    final old = _image;
    setState(() => _image = img);
    old?.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedSwitcher(
      duration: const Duration(milliseconds: 400),
      layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: _image == null
          ? const SizedBox.expand()
          // RawImage тримає власний клон, тож зображення, що згасає, лишається живим.
          : _OwnedImage(key: ValueKey(_generation), image: _image!, opacity: widget.opacity),
    ),
  );
}

class _OwnedImage extends StatefulWidget {
  const _OwnedImage({super.key, required this.image, required this.opacity});
  final ui.Image image;
  final double opacity;

  @override
  State<_OwnedImage> createState() => _OwnedImageState();
}

class _OwnedImageState extends State<_OwnedImage> {
  late final ui.Image _own = widget.image.clone();

  @override
  void initState() {
    super.initState();
    _own;
  }

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawImage(
    image: _own,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.medium,
    opacity: AlwaysStoppedAnimation(widget.opacity),
  );
}
