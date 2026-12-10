import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Server address, stored on the device.
class Settings extends ChangeNotifier {
  Settings._(this._prefs);

  static const _keyServer = 'server_url';
  final SharedPreferences _prefs;

  static Future<Settings> load() async =>
      Settings._(await SharedPreferences.getInstance());

  String get serverUrl => _prefs.getString(_keyServer) ?? '';
  bool get hasServer => serverUrl.isNotEmpty;

  Future<void> setServerUrl(String value) async {
    var url = value.trim();
    if (url.isNotEmpty && !url.contains('://')) url = 'http://$url';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    await _prefs.setString(_keyServer, url);
    notifyListeners();
  }

  /// Turns a server path such as `/api/albums/1/cover` into a full URL.
  String resolve(String path) =>
      path.startsWith('http') ? path : '$serverUrl$path';
}
