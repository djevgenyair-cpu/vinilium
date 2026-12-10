import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'downloads.dart';
import 'models.dart';
import 'settings.dart';

/// The list of latest records from the server.
///
/// The last good list is cached on disk, so the home screen shows something
/// right away and also works without a network.
class Library extends ChangeNotifier {
  Library(this.settings, this.downloads);

  final Settings settings;
  final Downloads downloads;

  static const timeout = Duration(seconds: 10);

  List<Album> _albums = [];
  bool _loading = false;
  String? _error;
  DateTime? _updatedAt;

  List<Album> get albums => _albums;
  bool get loading => _loading;

  /// Set when the last refresh failed; the cached list is still shown.
  String? get error => _error;
  DateTime? get updatedAt => _updatedAt;

  Future<File> _cacheFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/albums_cache.json');
  }

  Future<void> loadCache() async {
    try {
      final f = await _cacheFile();
      if (!await f.exists()) return;
      final list = jsonDecode(await f.readAsString()) as List<dynamic>;
      _albums = list.map((e) => Album.fromJson(e as Map<String, dynamic>)).toList();
      notifyListeners();
    } catch (_) {
      // A broken cache is not worth bothering the user about.
    }
  }

  Future<void> refresh() async {
    if (_loading) return;
    if (!settings.hasServer) {
      _error = 'Укажите адрес сервера в настройках';
      notifyListeners();
      return;
    }
    _loading = true;
    notifyListeners();
    try {
      final res = await http
          .get(Uri.parse(settings.resolve('/api/albums?limit=100')))
          .timeout(timeout);
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      _albums = (data['albums'] as List<dynamic>)
          .map((e) => Album.fromJson(e as Map<String, dynamic>))
          .toList();
      _error = null;
      _updatedAt = DateTime.now();
      final f = await _cacheFile();
      await f.writeAsString(jsonEncode(_albums.map((a) => a.toJson()).toList()));
    } catch (e, st) {
      debugPrint('Library refresh failed: $e\n$st');
      _error = 'Нет связи с сервером (${describeError(e)})';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Full record with both sides. Downloaded records open without a network.
  Future<Album> album(int id) async {
    final local = downloads.album(id);
    if (local != null) return local;
    final res = await http.get(Uri.parse(settings.resolve('/api/albums/$id'))).timeout(timeout);
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    return Album.fromJson(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
  }
}

/// Short, human-readable reason for a failed request, shown in the app so a
/// connection problem can be told apart from a bad server answer.
String describeError(Object e) {
  if (e is TimeoutException) return 'сервер не ответил за ${Library.timeout.inSeconds} с';
  if (e is SocketException) {
    final os = e.osError;
    return os == null ? e.message : '${e.message}: ${os.message} (${os.errorCode})';
  }
  if (e is HttpException) return e.message;
  if (e is FormatException) return 'непонятный ответ сервера: ${e.message}';
  final text = e.toString();
  return text.length > 200 ? '${text.substring(0, 200)}…' : text;
}
