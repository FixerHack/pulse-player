import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/paths.dart';
import '../../core/platform.dart';
import '../theme.dart';

/// Обкладинка з кешуванням зменшеної версії; без файлу — м'який градієнт з нотою.
class Cover extends StatelessWidget {
  const Cover(this.coverFile, {super.key, required this.size, this.radius = 6, this.seed});
  final String? coverFile;
  final double size;
  final double radius;

  /// Для заглушки: щоб різні треки мали різні відтінки.
  final Object? seed;

  @override
  Widget build(BuildContext context) {
    final path = AppPaths.cover(coverFile);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Widget child;
    if (path != null) {
      child = Image.file(
        File(path),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * dpr).round(),
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _placeholder(context),
      );
    } else {
      child = _placeholder(context);
    }
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: child);
  }

  Widget _placeholder(BuildContext context) {
    final c = context.c;
    final hue = ((seed?.hashCode ?? 0) % 360).toDouble();
    final a = HSLColor.fromAHSL(1, hue, 0.25, 0.22).toColor();
    final b = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.3, 0.14).toColor();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: Theme.of(context).brightness == Brightness.dark
              ? [a, b]
              : [c.surface2, c.surface2.withValues(alpha: 0.6)],
        ),
      ),
      child: Icon(Icons.music_note_rounded, size: size * 0.38, color: c.text3),
    );
  }
}

/// Кругла/квадратна іконка-кнопка з м'яким hover.
class IconBtn extends StatefulWidget {
  const IconBtn(
    this.icon, {
    super.key,
    required this.onTap,
    this.tooltip,
    this.size = 20,
    this.active = false,
    this.color,
    this.box = 34,
  });
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  final double box;
  final bool active;
  final Color? color;

  @override
  State<IconBtn> createState() => _IconBtnState();
}

class _IconBtnState extends State<IconBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final enabled = widget.onTap != null;
    final color =
        widget.color ??
        (!enabled
            ? c.text3.withValues(alpha: 0.5)
            : widget.active
            ? c.accent
            : _hover
            ? c.text
            : c.text2);
    Widget w = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: widget.box,
          height: widget.box,
          decoration: BoxDecoration(
            color: _hover && enabled ? c.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(widget.box / 2),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(widget.icon, size: widget.size, color: color),
              if (widget.active)
                Positioned(
                  bottom: 3,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (widget.tooltip != null) {
      w = OwnNode(
        child: Tooltip(message: widget.tooltip!, child: w),
      );
    }
    return w;
  }
}

/// Окремий вузол доступності для [Slider], [Tooltip] та інших віджетів зі спливним шаром.
/// Без нього Flutter зливає вузли сусідів, шар губить свого «батька», і щойно якась програма
/// звернеться до вікна через спеціальні можливості Windows, рушій падає (flutter_windows.dll).
class OwnNode extends StatelessWidget {
  const OwnNode({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(container: true, child: child);
}

/// Основна кнопка (заливка акцентом) або другорядна (контур).
class PillButton extends StatefulWidget {
  const PillButton({super.key, required this.label, required this.onTap, this.icon, this.primary = false});
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;

  @override
  State<PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<PillButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final enabled = widget.onTap != null;
    final bg = widget.primary ? (enabled ? c.accent : c.surface2) : (_hover ? c.hover : Colors.transparent);
    final fg = widget.primary ? (enabled ? c.onAccent : c.text3) : (enabled ? c.text : c.text3);
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hover && enabled && widget.primary ? 1.03 : 1,
          duration: const Duration(milliseconds: 120),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(18),
              border: widget.primary ? null : Border.all(color: c.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[
                  Icon(widget.icon, size: 18, color: fg),
                  const SizedBox(width: 6),
                ],
                Text(
                  widget.label,
                  style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Рядок, що підсвічується при наведенні.
class HoverBox extends StatefulWidget {
  const HoverBox({
    super.key,
    required this.builder,
    this.onTap,
    this.onDoubleTap,
    this.onSecondaryTapDown,
    this.onLongPress,
    this.radius = 8,
    this.selected = false,
  });
  final Widget Function(BuildContext context, bool hover) builder;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final void Function(TapDownDetails d)? onSecondaryTapDown;
  final VoidCallback? onLongPress;
  final double radius;
  final bool selected;

  @override
  State<HoverBox> createState() => _HoverBoxState();
}

class _HoverBoxState extends State<HoverBox> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        onLongPress: widget.onLongPress,
        child: Container(
          decoration: BoxDecoration(
            color: widget.selected
                ? c.accent.withValues(alpha: 0.14)
                : _hover
                ? c.hover
                : Colors.transparent,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
          child: widget.builder(context, _hover),
        ),
      ),
    );
  }
}

/// Заголовок сторінки.
class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: EdgeInsets.fromLTRB(hpad(context), 24, hpad(context), 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                    color: c.text,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!, style: TextStyle(fontSize: 13, color: c.text2)),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.text, this.action});
  final IconData icon;
  final String title;
  final String? text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: c.text3),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: c.text),
            ),
            if (text != null) ...[
              const SizedBox(height: 6),
              Text(
                text!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: c.text2, height: 1.4),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

void toast(BuildContext context, String text) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
}
