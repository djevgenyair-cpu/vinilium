/// Data returned by the VINILIUM server.
class Track {
  Track({
    required this.id,
    required this.position,
    required this.title,
    this.artist = '',
    required this.duration,
    required this.sizeBytes,
    required this.audioUrl,
    this.ext = '',
  });

  final int id;
  final int position;
  final String title;

  /// Performer of this track; the album artist when the tags have no other.
  final String artist;
  final Duration duration;
  final int sizeBytes;
  final String audioUrl;

  /// File extension on the server, such as `mp3` or `flac`.
  final String ext;

  factory Track.fromJson(Map<String, dynamic> j) => Track(
    id: j['id'] as int,
    position: j['position'] as int,
    title: j['title'] as String,
    artist: j['artist'] as String? ?? '',
    duration: Duration(milliseconds: (j['duration_ms'] as num?)?.toInt() ?? 0),
    sizeBytes: (j['size_bytes'] as num?)?.toInt() ?? 0,
    audioUrl: j['audio_url'] as String,
    ext: j['ext'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'position': position,
    'title': title,
    'artist': artist,
    'duration_ms': duration.inMilliseconds,
    'size_bytes': sizeBytes,
    'audio_url': audioUrl,
    'ext': ext,
  };
}

enum RecordSide {
  a('A'),
  b('B');

  const RecordSide(this.label);
  final String label;

  RecordSide get other => this == a ? b : a;
}

class Album {
  Album({
    required this.id,
    required this.title,
    required this.artist,
    required this.year,
    required this.createdAt,
    required this.coverUrl,
    required this.trackCount,
    required this.duration,
    this.sideA = const [],
    this.sideB = const [],
  });

  final int id;
  final String title;
  final String artist;
  final int? year;
  final String createdAt;
  final String? coverUrl;
  final int trackCount;
  final Duration duration;
  final List<Track> sideA;
  final List<Track> sideB;

  /// Who performs [t]: the track's own artist, or the album artist.
  String trackArtist(Track t) => t.artist.isNotEmpty ? t.artist : artist;

  bool get hasSides => sideA.isNotEmpty || sideB.isNotEmpty;

  List<Track> tracks(RecordSide side) => side == RecordSide.a ? sideA : sideB;

  Duration sideDuration(RecordSide side) =>
      tracks(side).fold(Duration.zero, (sum, t) => sum + t.duration);

  int get totalBytes =>
      [...sideA, ...sideB].fold(0, (sum, t) => sum + t.sizeBytes);

  factory Album.fromJson(Map<String, dynamic> j) {
    List<Track> side(String key) {
      final sides = j['sides'] as Map<String, dynamic>?;
      final s = sides?[key] as Map<String, dynamic>?;
      final list = s?['tracks'] as List<dynamic>? ?? const [];
      return list
          .map((e) => Track.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    return Album(
      id: j['id'] as int,
      title: j['title'] as String? ?? '',
      artist: j['artist'] as String? ?? '',
      year: (j['year'] as num?)?.toInt(),
      createdAt: j['created_at'] as String? ?? '',
      coverUrl: j['cover_url'] as String?,
      trackCount: (j['track_count'] as num?)?.toInt() ?? 0,
      duration: Duration(milliseconds: (j['duration_ms'] as num?)?.toInt() ?? 0),
      sideA: side('A'),
      sideB: side('B'),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'year': year,
    'created_at': createdAt,
    'cover_url': coverUrl,
    'track_count': trackCount,
    'duration_ms': duration.inMilliseconds,
    'sides': {
      'A': {'tracks': sideA.map((t) => t.toJson()).toList()},
      'B': {'tracks': sideB.map((t) => t.toJson()).toList()},
    },
  };
}

String formatDuration(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$m:$s';
}
