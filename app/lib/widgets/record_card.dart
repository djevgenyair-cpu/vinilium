import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/models.dart';
import 'cover_image.dart';
import 'turntable.dart';

/// A record in its sleeve, with the vinyl peeking out on the right.
class RecordCard extends StatelessWidget {
  const RecordCard({super.key, required this.album, required this.onTap});

  final Album album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final downloaded = scope.downloads.isDownloaded(album.id);
    final progress = scope.downloads.progress(album.id);
    final theme = Theme.of(context);

    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: LayoutBuilder(
              builder: (context, c) {
                final size = c.maxWidth;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // The disc sticking out of the sleeve.
                    Positioned(
                      left: size * 0.16,
                      top: size * 0.04,
                      width: size * 0.92,
                      height: size * 0.92,
                      child: const CustomPaint(painter: MiniRecordPainter()),
                    ),
                    Positioned.fill(
                      right: size * 0.08,
                      child: Hero(
                        tag: 'cover-${album.id}',
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(2, 4))],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: CoverImage(album: album),
                        ),
                      ),
                    ),
                    if (downloaded || progress != null)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                          child: progress != null
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, value: progress),
                                )
                              : Icon(Icons.download_done, size: 16, color: theme.colorScheme.primary),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Text(album.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(
            [album.artist, if (album.year != null) '${album.year}'].where((s) => s.isNotEmpty).join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: theme.hintColor, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
