import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/models.dart';
import '../widgets/record_card.dart';
import 'player_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  /// While the app is open the list refreshes on this interval.
  static const refreshEvery = Duration(minutes: 5);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final scope = AppScope.read(context);
      if (!scope.settings.hasServer) {
        await _openSettings();
      } else {
        unawaited(scope.library.refresh());
      }
      _startTimer();
    });
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(refreshEvery, (_) => AppScope.read(context).library.refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Opening the app again counts as "opening": refresh now, then every 5 min.
      AppScope.read(context).library.refresh();
      _startTimer();
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    if (mounted) unawaited(AppScope.read(context).library.refresh());
  }

  void _open(Album album) {
    Navigator.of(context).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 650),
        reverseTransitionDuration: const Duration(milliseconds: 550),
        pageBuilder: (_, _, _) => PlayerScreen(album: album),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('VINILIUM', style: TextStyle(letterSpacing: 6, fontWeight: FontWeight.w700)),
          actions: [
            IconButton(icon: const Icon(Icons.settings_outlined), onPressed: _openSettings),
          ],
          bottom: const TabBar(tabs: [Tab(text: 'Новые'), Tab(text: 'Мои пластинки')]),
        ),
        body: TabBarView(
          children: [
            _Grid(
              albums: scope.library.albums,
              onOpen: _open,
              onRefresh: scope.library.refresh,
              banner: scope.library.error,
              empty: scope.library.loading
                  ? 'Загружаю…'
                  : scope.settings.hasServer
                  ? 'На сервере пока нет пластинок'
                  : 'Укажите адрес сервера в настройках',
            ),
            _Grid(
              albums: scope.downloads.albums,
              onOpen: _open,
              empty: 'Скачанных пластинок нет.\nОткройте пластинку и нажмите «Скачать».',
            ),
          ],
        ),
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.albums, required this.onOpen, required this.empty, this.onRefresh, this.banner});

  final List<Album> albums;
  final ValueChanged<Album> onOpen;
  final String empty;
  final Future<void> Function()? onRefresh;
  final String? banner;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget content = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (banner != null)
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('$banner. Показаны сохранённые данные.'),
            ),
          ),
        if (albums.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(empty, textAlign: TextAlign.center, style: TextStyle(color: theme.hintColor)),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.all(16),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 240,
                mainAxisSpacing: 20,
                crossAxisSpacing: 16,
                childAspectRatio: 0.74,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) => RecordCard(album: albums[i], onTap: () => onOpen(albums[i])),
                childCount: albums.length,
              ),
            ),
          ),
      ],
    );
    if (onRefresh != null) {
      content = RefreshIndicator(onRefresh: onRefresh!, child: content);
    }
    return content;
  }
}
