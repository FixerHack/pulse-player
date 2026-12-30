import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../services.dart';
import '../../video/video_service.dart';
import 'common.dart';
import 'video_picker.dart';

/// Обкладинка в плеєрі, яку замінює відео, якщо воно є й не вимкнене.
class VideoStage extends StatefulWidget {
  const VideoStage({super.key, required this.size, required this.maxWidth, required this.child});

  /// Сторона обкладинки.
  final double size;

  /// Відео ширше за обкладинку, але не ширше за це.
  final double maxWidth;
  final Widget child;

  @override
  State<VideoStage> createState() => _VideoStageState();
}

class _VideoStageState extends State<VideoStage> {
  @override
  void initState() {
    super.initState();
    app.video.attach();
  }

  @override
  void dispose() {
    app.video.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.video,
    builder: (context, _) {
      final v = app.video;
      final ctl = v.controller;
      final show = v.status == VideoStatus.ready && ctl != null;
      final w = (widget.size * 16 / 9).clamp(0.0, widget.maxWidth);
      return SizedBox(
        // Висота незмінна, щоб кнопки під відео не стрибали.
        height: widget.size,
        width: show ? w : widget.size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (show)
              Center(
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Video(
                      controller: ctl,
                      controls: NoVideoControls,
                      wakelock: false,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              )
            else
              widget.child,
            if (v.reason != null && (v.status == VideoStatus.none || v.status == VideoStatus.failed))
              Positioned(left: 10, right: 10, bottom: 10, child: Center(child: _Reason(v.reason!))),
            if (v.status == VideoStatus.loading)
              Positioned(
                right: 10,
                bottom: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      ),
                      SizedBox(width: 8),
                      Text('Відео…', style: TextStyle(fontSize: 11.5, color: Colors.white)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// Чому замість відео обкладинка. Дотик відкриває вибір.
class _Reason extends StatelessWidget {
  const _Reason(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black.withValues(alpha: 0.65),
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => showVideoPicker(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off_outlined, size: 15, color: Colors.white70),
            const SizedBox(width: 8),
            Flexible(
              child: Text(text, style: const TextStyle(fontSize: 11.5, height: 1.3, color: Colors.white)),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Перемикач «відео / обкладинка».
class VideoToggle extends StatelessWidget {
  const VideoToggle({super.key, this.size = 20, this.box = 40});
  final double size;
  final double box;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.video,
    builder: (context, _) {
      final v = app.video;
      final (icon, tip) = switch (v.status) {
        _ when !v.enabled => (Icons.videocam_off_outlined, 'Показувати відео'),
        VideoStatus.none || VideoStatus.failed => (
          Icons.videocam_outlined,
          '${v.reason ?? 'Відео немає'}. Натисніть, щоб вибрати',
        ),
        _ => (Icons.videocam_rounded, 'Сховати відео, лишити обкладинку'),
      };
      final missing = v.status == VideoStatus.none || v.status == VideoStatus.failed;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconBtn(
            icon,
            size: size,
            box: box,
            tooltip: tip,
            active: v.enabled && !missing,
            onTap: () async {
              if (v.enabled) return missing ? showVideoPicker(context) : v.toggle();
              v.toggle();
              // Офіційного кліпу немає — одразу пропонуємо вибрати з того, що є.
              if (await v.settled() == VideoStatus.none && context.mounted) showVideoPicker(context);
            },
          ),
          if (v.enabled && v.status == VideoStatus.ready)
            IconBtn(
              Icons.video_library_outlined,
              size: size,
              box: box,
              tooltip: 'Вибрати інше відео',
              onTap: () => showVideoPicker(context),
            ),
        ],
      );
    },
  );
}
