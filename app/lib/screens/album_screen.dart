import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/models.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_button.dart';
import 'player_screen.dart';

/// Record page: the cover in the middle, a button that puts the record on the
/// turntable, and the track list of both sides below.
class AlbumScreen extends StatefulWidget {
  const AlbumScreen({super.key, required this.album});

  final Album album;

  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  Album? _full;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.album.hasSides) {
      _full = widget.album;
      return;
    }
    setState(() => _error = null);
    try {
      final album = await AppScope.read(context).library.album(widget.album.id);
      if (mounted) setState(() => _full = album);
    } catch (_) {
      if (mounted) setState(() => _error = 'Не удалось загрузить список песен');
    }
  }

  void _openPlayer({RecordSide side = RecordSide.a, int? track}) {
    Navigator.of(context).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 650),
        reverseTransitionDuration: const Duration(milliseconds: 550),
        pageBuilder: (_, _, _) => PlayerScreen(album: _full ?? widget.album, startSide: side, startTrack: track),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final album = _full ?? widget.album;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final coverSize = (size.shortestSide * 0.68).clamp(180.0, 380.0);
    final info = [
      if (album.artist.isNotEmpty) album.artist,
      if (album.year != null) '${album.year}',
    ].join(' · ');
    final stats = '${album.trackCount} ${_tracksWord(album.trackCount)} · ${formatDuration(album.duration)}';

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        actions: [if (_full != null) DownloadButton(album: _full!)],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: 0.3,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 50, sigmaY: 50),
                child: CoverImage(album: album),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black.withValues(alpha: 0.2), const Color(0xFF141210)],
                  stops: const [0.0, 0.55],
                ),
              ),
            ),
          ),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Center(
                  child: Hero(
                    tag: 'cover-${album.id}',
                    child: Container(
                      width: coverSize,
                      height: coverSize,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 28, offset: Offset(0, 12))],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: GestureDetector(onTap: _openPlayer, child: CoverImage(album: album)),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  album.title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                if (info.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(info, textAlign: TextAlign.center, style: TextStyle(color: theme.hintColor, fontSize: 15)),
                ],
                if (album.trackCount > 0) ...[
                  const SizedBox(height: 2),
                  Text(stats, textAlign: TextAlign.center, style: TextStyle(color: theme.hintColor, fontSize: 13)),
                ],
                const SizedBox(height: 20),
                Center(
                  child: FilledButton.icon(
                    onPressed: _openPlayer,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    icon: const Icon(Icons.album),
                    label: const Text('Поставить на проигрыватель'),
                  ),
                ),
                const SizedBox(height: 24),
                if (_full == null && _error == null)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null)
                  Center(child: TextButton(onPressed: _load, child: Text('$_error. Повторить')))
                else
                  for (final side in RecordSide.values)
                    if (album.tracks(side).isNotEmpty) ..._side(album, side, theme),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _side(Album album, RecordSide side, ThemeData theme) {
    final tracks = album.tracks(side);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: Row(
          children: [
            Text(
              'Сторона ${side.label}',
              style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700, letterSpacing: 1),
            ),
            const SizedBox(width: 8),
            Expanded(child: Divider(color: theme.colorScheme.primary.withValues(alpha: 0.3))),
            const SizedBox(width: 8),
            Text(formatDuration(album.sideDuration(side)), style: TextStyle(color: theme.hintColor, fontSize: 13)),
          ],
        ),
      ),
      for (var i = 0; i < tracks.length; i++)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: SizedBox(
            width: 32,
            child: Text('${side.label}${i + 1}', style: TextStyle(color: theme.hintColor, fontSize: 14)),
          ),
          title: Text(tracks[i].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
          subtitle: album.trackArtist(tracks[i]).isEmpty
              ? null
              : Text(
                  album.trackArtist(tracks[i]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: theme.hintColor, fontSize: 13),
                ),
          trailing: Text(formatDuration(tracks[i].duration), style: TextStyle(color: theme.hintColor)),
          onTap: () => _openPlayer(side: side, track: i),
        ),
    ];
  }

  static String _tracksWord(int n) {
    final m10 = n % 10, m100 = n % 100;
    if (m10 == 1 && m100 != 11) return 'песня';
    if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return 'песни';
    return 'песен';
  }
}
