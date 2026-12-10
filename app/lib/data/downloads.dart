import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'settings.dart';

/// Keeps records on the phone for offline listening.
///
/// Layout: `<app documents>/records/<album id>/album.json`, `cover`,
/// `A01.mp3`, `B01.mp3`, ... A record counts as downloaded only once its
/// album.json is written, which happens after every file has arrived.
class Downloads extends ChangeNotifier {
  Downloads._(this._root, this._settings);

  final Directory _root;
  final Settings _settings;
  final Map<int, Album> _albums = {};
  final Map<int, double> _progress = {};
  final Set<int> _cancelled = {};

  static Future<Downloads> load(Settings settings) async {
    final docs = await getApplicationDocumentsDirectory();
    final root = Directory('${docs.path}/records');
    await root.create(recursive: true);
    final d = Downloads._(root, settings);
    await d._scan();
    return d;
  }

  Future<void> _scan() async {
    await for (final entry in _root.list()) {
      if (entry is! Directory) continue;
      final meta = File('${entry.path}/album.json');
      if (!await meta.exists()) {
        // Unfinished download from an earlier run.
        await entry.delete(recursive: true);
        continue;
      }
      try {
        final album = Album.fromJson(
          jsonDecode(await meta.readAsString()) as Map<String, dynamic>,
        );
        _albums[album.id] = album;
      } catch (_) {
        await entry.delete(recursive: true);
      }
    }
  }

  /// Downloaded records, newest first.
  List<Album> get albums =>
      _albums.values.toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  bool isDownloaded(int albumId) => _albums.containsKey(albumId);
  Album? album(int albumId) => _albums[albumId];

  /// 0..1 while downloading, null otherwise.
  double? progress(int albumId) => _progress[albumId];

  Directory _dir(int albumId) => Directory('${_root.path}/$albumId');

  // iOS picks the decoder by file extension, so keep the original one.
  String _trackFileName(RecordSide side, Track t) =>
      '${side.label}${t.position.toString().padLeft(2, '0')}'
      '.${t.ext.isEmpty ? 'mp3' : t.ext}';

  File? localTrack(int albumId, RecordSide side, Track t) {
    if (!isDownloaded(albumId)) return null;
    return File('${_dir(albumId).path}/${_trackFileName(side, t)}');
  }

  File? localCover(int albumId) {
    if (!isDownloaded(albumId)) return null;
    final f = File('${_dir(albumId).path}/cover');
    return f.existsSync() ? f : null;
  }

  Future<void> download(Album album) async {
    if (_progress.containsKey(album.id) || isDownloaded(album.id)) return;
    _cancelled.remove(album.id);
    _progress[album.id] = 0;
    notifyListeners();

    final dir = _dir(album.id);
    final client = http.Client();
    try {
      await dir.create(recursive: true);
      final total = album.totalBytes == 0 ? 1 : album.totalBytes;
      var done = 0;

      if (album.coverUrl != null) {
        final res = await client.get(Uri.parse(_settings.resolve(album.coverUrl!)));
        if (res.statusCode == 200) {
          await File('${dir.path}/cover').writeAsBytes(res.bodyBytes);
        }
      }

      for (final side in RecordSide.values) {
        for (final track in album.tracks(side)) {
          final req = http.Request('GET', Uri.parse(_settings.resolve(track.audioUrl)));
          final res = await client.send(req);
          if (res.statusCode != 200) {
            throw HttpException('HTTP ${res.statusCode} for ${track.title}');
          }
          final sink = File('${dir.path}/${_trackFileName(side, track)}').openWrite();
          try {
            await for (final chunk in res.stream) {
              if (_cancelled.contains(album.id)) throw const _Cancelled();
              sink.add(chunk);
              done += chunk.length;
              _progress[album.id] = (done / total).clamp(0.0, 0.99);
              notifyListeners();
            }
          } finally {
            await sink.close();
          }
        }
      }

      await File('${dir.path}/album.json').writeAsString(jsonEncode(album.toJson()));
      _albums[album.id] = album;
    } catch (e) {
      if (await dir.exists()) await dir.delete(recursive: true);
      if (e is! _Cancelled) rethrow;
    } finally {
      client.close();
      _progress.remove(album.id);
      notifyListeners();
    }
  }

  void cancel(int albumId) => _cancelled.add(albumId);

  Future<void> delete(int albumId) async {
    _albums.remove(albumId);
    final dir = _dir(albumId);
    if (await dir.exists()) await dir.delete(recursive: true);
    notifyListeners();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}
