import 'package:material_ui/material_ui.dart';

import 'app_scope.dart';
import 'data/downloads.dart';
import 'data/library.dart';
import 'data/settings.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await Settings.load();
  final downloads = await Downloads.load(settings);
  final library = Library(settings, downloads);
  await library.loadCache();
  runApp(
    AppScope(
      settings: settings,
      downloads: downloads,
      library: library,
      child: const ViniliumApp(),
    ),
  );
}

class ViniliumApp extends StatelessWidget {
  const ViniliumApp({super.key});

  static const accent = Color(0xFFE0A458);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VINILIUM',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.dark,
          surface: const Color(0xFF141210),
        ),
        scaffoldBackgroundColor: const Color(0xFF141210),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}
