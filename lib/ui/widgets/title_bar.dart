import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../services.dart';
import '../theme.dart';
import 'common.dart';

/// Власний заголовок вікна: «назад», пошук, кнопки вікна. Перетягує вікно.
class TitleBar extends StatefulWidget {
  const TitleBar({super.key, required this.searchFocus, required this.searchController});
  final FocusNode searchFocus;
  final TextEditingController searchController;

  @override
  State<TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<TitleBar> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((v) => mounted ? setState(() => _maximized = v) : null);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);
  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return SizedBox(
      height: 44,
      child: Stack(
        children: [
          const Positioned.fill(child: DragToMoveArea(child: SizedBox.expand())),
          Row(
            children: [
              const SizedBox(width: 16),
              ListenableBuilder(
                listenable: app.nav,
                builder: (context, _) => IconBtn(
                  Icons.arrow_back_rounded,
                  size: 18,
                  box: 30,
                  tooltip: 'Назад',
                  onTap: app.nav.canGoBack ? app.nav.back : null,
                ),
              ),
              const SizedBox(width: 12),
              if (!app.nav.nowPlayingOpen)
                SizedBox(
                  width: 320,
                  height: 32,
                  child: TextField(
                    focusNode: widget.searchFocus,
                    controller: widget.searchController,
                    onChanged: app.nav.setQuery,
                    style: TextStyle(fontSize: 13, color: c.text),
                    decoration: InputDecoration(
                      hintText: 'Пошук треків, альбомів, виконавців  (Ctrl+F)',
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      prefixIcon: Icon(Icons.search_rounded, size: 18, color: c.text3),
                      prefixIconConstraints: const BoxConstraints(minWidth: 36),
                      suffixIcon: ListenableBuilder(
                        listenable: widget.searchController,
                        builder: (context, _) => widget.searchController.text.isEmpty
                            ? const SizedBox.shrink()
                            : IconBtn(
                                Icons.close_rounded,
                                size: 15,
                                box: 26,
                                onTap: () {
                                  widget.searchController.clear();
                                  app.nav.setQuery('');
                                },
                              ),
                      ),
                      suffixIconConstraints: const BoxConstraints(minWidth: 30),
                      fillColor: c.surface2.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              const Spacer(),
              _WinButton(Icons.remove_rounded, () => windowManager.minimize()),
              _WinButton(
                _maximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
                () async => _maximized ? windowManager.unmaximize() : windowManager.maximize(),
                iconSize: _maximized ? 13 : 15,
              ),
              _WinButton(Icons.close_rounded, () => windowManager.close(), close: true),
            ],
          ),
        ],
      ),
    );
  }
}

class _WinButton extends StatefulWidget {
  const _WinButton(this.icon, this.onTap, {this.close = false, this.iconSize = 16});
  final IconData icon;
  final VoidCallback onTap;
  final bool close;
  final double iconSize;

  @override
  State<_WinButton> createState() => _WinButtonState();
}

class _WinButtonState extends State<_WinButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 46,
          height: 44,
          color: _hover ? (widget.close ? const Color(0xFFE81123) : c.hover) : Colors.transparent,
          child: Icon(
            widget.icon,
            size: widget.iconSize,
            color: _hover && widget.close ? Colors.white : c.text2,
          ),
        ),
      ),
    );
  }
}
