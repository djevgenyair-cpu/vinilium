import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/models.dart';

/// Download for offline / progress / delete, depending on the record's state.
class DownloadButton extends StatelessWidget {
  const DownloadButton({super.key, required this.album});

  final Album album;

  @override
  Widget build(BuildContext context) {
    final downloads = AppScope.of(context).downloads;
    final progress = downloads.progress(album.id);
    final messenger = ScaffoldMessenger.of(context);

    if (progress != null) {
      return IconButton(
        tooltip: 'Отменить загрузку',
        onPressed: () => downloads.cancel(album.id),
        icon: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(value: progress, strokeWidth: 2.5)),
      );
    }
    if (downloads.isDownloaded(album.id)) {
      return PopupMenuButton<String>(
        icon: Icon(Icons.download_done, color: Theme.of(context).colorScheme.primary),
        itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Удалить с телефона'))],
        onSelected: (_) => downloads.delete(album.id),
      );
    }
    return IconButton(
      tooltip: 'Скачать для офлайна',
      icon: const Icon(Icons.download_rounded),
      onPressed: () async {
        try {
          await downloads.download(album);
          if (downloads.isDownloaded(album.id)) {
            messenger.showSnackBar(SnackBar(content: Text('«${album.title}» доступна без интернета')));
          }
        } catch (_) {
          messenger.showSnackBar(const SnackBar(content: Text('Не удалось скачать пластинку')));
        }
      },
    );
  }
}
