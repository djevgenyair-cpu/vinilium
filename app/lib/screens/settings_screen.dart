import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/library.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _url;
  String? _status;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: AppScope.read(context).settings.serverUrl);
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final settings = AppScope.read(context).settings;
    setState(() {
      _checking = true;
      _status = null;
    });
    await settings.setServerUrl(_url.text);
    _url.text = settings.serverUrl;
    String status;
    try {
      final res = await http
          .get(Uri.parse(settings.resolve('/api/health')))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        status = 'Сервер ответил ошибкой ${res.statusCode}';
      } else {
        // Also load the record list, so a problem there shows up here too.
        if (!mounted) return;
        final library = AppScope.read(context).library;
        await library.refresh();
        status = library.error ?? 'Сервер на связи, пластинок: ${library.albums.length}';
      }
    } catch (e) {
      status = 'Не удаётся подключиться к ${settings.serverUrl}: ${describeError(e)}';
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _status = status;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Адрес сервера',
              hintText: 'http://192.168.1.10:8000',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _checking ? null : _save,
            child: Text(_checking ? 'Проверяю…' : 'Сохранить и проверить'),
          ),
          if (_status != null) ...[const SizedBox(height: 16), Text(_status!)],
        ],
      ),
    );
  }
}
