import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/models.dart';

/// Album cover: the downloaded file, then the server image, then a generated
/// placeholder so a record without a cover still looks like a record.
class CoverImage extends StatelessWidget {
  const CoverImage({super.key, required this.album, this.fit = BoxFit.cover});

  final Album album;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final local = scope.downloads.localCover(album.id);
    if (local != null) {
      return Image.file(local, fit: fit, errorBuilder: (_, _, _) => _Placeholder(album));
    }
    final url = album.coverUrl;
    if (url == null || !scope.settings.hasServer) return _Placeholder(album);
    return CachedNetworkImage(
      imageUrl: scope.settings.resolve(url),
      fit: fit,
      fadeInDuration: const Duration(milliseconds: 200),
      placeholder: (_, _) => _Placeholder(album, showText: false),
      errorWidget: (_, _, _) => _Placeholder(album),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder(this.album, {this.showText = true});

  final Album album;
  final bool showText;

  @override
  Widget build(BuildContext context) {
    final hue = (album.title.hashCode % 360).abs().toDouble();
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            HSLColor.fromAHSL(1, hue, 0.45, 0.35).toColor(),
            HSLColor.fromAHSL(1, (hue + 40) % 360, 0.5, 0.18).toColor(),
          ],
        ),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(12),
      child: showText
          ? Text(
              album.title,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
            )
          : null,
    );
  }
}
