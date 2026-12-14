/// A song in the music player's library: a file on the device and what its tags say.
class MusicTrack {
  MusicTrack({
    required this.path,
    required this.title,
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.genre = '',
    this.trackNo = 0,
    this.discNo = 0,
    this.year = 0,
    this.durationMs = 0,
    this.hasArt = false,
    this.size = 0,
    this.modifiedMs = 0,
    int? addedMs,
  }) : addedMs = addedMs ?? DateTime.now().millisecondsSinceEpoch;

  /// The file, which is also the track's id.
  final String path;
  String title;
  String artist;
  String album;
  String albumArtist;
  String genre;
  int trackNo;
  int discNo;
  int year;
  int durationMs;

  /// The file has a cover picture in its tags.
  bool hasArt;

  /// File size and change time when the tags were read: a rescan reads a file again only if
  /// these changed.
  int size;
  int modifiedMs;
  final int addedMs;

  String get id => path;

  String get artistOrUnknown => artist.isEmpty ? 'Unknown artist' : artist;
  String get albumOrUnknown => album.isEmpty ? 'Unknown album' : album;

  /// The artist an album is filed under.
  String get albumArtistOrArtist => albumArtist.isNotEmpty ? albumArtist : artistOrUnknown;

  /// Albums are told apart by their name and artist.
  String get albumKey => '${albumOrUnknown.toLowerCase()}\u0000${albumArtistOrArtist.toLowerCase()}';

  Duration get duration => Duration(milliseconds: durationMs);

  String get extension => path.contains('.') ? path.substring(path.lastIndexOf('.') + 1).toLowerCase() : '';

  /// Whether [q] (lower case) is in the title, artist or album.
  bool matches(String q) => q.isEmpty || title.toLowerCase().contains(q) || artist.toLowerCase().contains(q) || album.toLowerCase().contains(q);

  Map<String, dynamic> toJson() => {
        'path': path,
        'title': title,
        if (artist.isNotEmpty) 'artist': artist,
        if (album.isNotEmpty) 'album': album,
        if (albumArtist.isNotEmpty) 'albumArtist': albumArtist,
        if (genre.isNotEmpty) 'genre': genre,
        if (trackNo > 0) 'track': trackNo,
        if (discNo > 0) 'disc': discNo,
        if (year > 0) 'year': year,
        'ms': durationMs,
        if (hasArt) 'art': true,
        'size': size,
        'mod': modifiedMs,
        'added': addedMs,
      };

  factory MusicTrack.fromJson(Map<String, dynamic> j) => MusicTrack(
        path: '${j['path']}',
        title: j['title'] as String? ?? '',
        artist: j['artist'] as String? ?? '',
        album: j['album'] as String? ?? '',
        albumArtist: j['albumArtist'] as String? ?? '',
        genre: j['genre'] as String? ?? '',
        trackNo: (j['track'] as num?)?.toInt() ?? 0,
        discNo: (j['disc'] as num?)?.toInt() ?? 0,
        year: (j['year'] as num?)?.toInt() ?? 0,
        durationMs: (j['ms'] as num?)?.toInt() ?? 0,
        hasArt: j['art'] == true,
        size: (j['size'] as num?)?.toInt() ?? 0,
        modifiedMs: (j['mod'] as num?)?.toInt() ?? 0,
        addedMs: (j['added'] as num?)?.toInt(),
      );
}

/// A list of songs the user put together, in their order.
class MusicPlaylist {
  MusicPlaylist({required this.id, required this.name, List<String>? paths, int? createdMs})
      : paths = paths ?? [],
        createdMs = createdMs ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  String name;

  /// The songs, by file.
  final List<String> paths;
  final int createdMs;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'paths': paths, 'created': createdMs};

  factory MusicPlaylist.fromJson(Map<String, dynamic> j) => MusicPlaylist(
        id: '${j['id']}',
        name: j['name'] as String? ?? 'Playlist',
        paths: [for (final p in (j['paths'] as List? ?? const [])) '$p'],
        createdMs: (j['created'] as num?)?.toInt(),
      );
}

/// An album in the library, made from the songs that share its name and artist.
class MusicAlbum {
  MusicAlbum(this.name, this.artist, this.tracks);

  final String name;
  final String artist;
  final List<MusicTrack> tracks;

  int get year => tracks.map((t) => t.year).fold(0, (a, b) => b > a ? b : a);

  /// A song whose file has the cover.
  MusicTrack? get artTrack {
    for (final t in tracks) {
      if (t.hasArt) return t;
    }
    return null;
  }
}
