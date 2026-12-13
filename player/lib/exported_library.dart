import 'dart:convert';
import 'dart:io';

class LibraryTrack {
  const LibraryTrack._({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.path,
    required this.format,
    required this.duration,
    required this.coverPath,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String path;
  final String format;
  final Duration duration;
  final String? coverPath;

  factory LibraryTrack._fromJson(Object? value) {
    final row = _object(value, 'трек');
    final cover = row['cover_path'];
    return LibraryTrack._(
      id: _text(row['id'], 'id'),
      title: _text(row['title'], 'title'),
      artist: _text(row['artist'], 'artist'),
      album: _text(row['album'], 'album', allowEmpty: true),
      path: _relativePath(row['path'], 'Artists'),
      format: _text(row['format'], 'format'),
      duration: Duration(milliseconds: _positiveInt(row['duration_ms'])),
      coverPath: cover == null ? null : _relativePath(cover, 'Artwork'),
    );
  }
}

class LibraryPlaylist {
  LibraryPlaylist._(this.name, Iterable<LibraryTrack> tracks)
    : tracks = List.unmodifiable(tracks);

  final String name;
  final List<LibraryTrack> tracks;
}

class LibraryIndex {
  LibraryIndex._(
    Iterable<LibraryTrack> tracks,
    Iterable<LibraryPlaylist> playlists,
  ) : tracks = List.unmodifiable(tracks),
      playlists = List.unmodifiable(playlists);

  final List<LibraryTrack> tracks;
  final List<LibraryPlaylist> playlists;

  factory LibraryIndex.parse(String contents) {
    final json = _object(jsonDecode(contents), 'медиатека');
    if (json['schema_version'] != 1) {
      throw const FormatException('Эта версия медиатеки не поддерживается.');
    }

    final tracks = <String, LibraryTrack>{};
    for (final entry in _list(json['tracks'], 'tracks')) {
      final track = LibraryTrack._fromJson(entry);
      if (tracks.containsKey(track.id)) {
        throw FormatException('Повторяющийся ID трека: ${track.id}');
      }
      tracks[track.id] = track;
    }

    final playlists = _list(json['playlists'], 'playlists').map((entry) {
      final row = _object(entry, 'плейлист');
      final list = _list(row['track_ids'], 'track_ids').map((value) {
        final id = _text(value, 'track_ids');
        final track = tracks[id];
        if (track == null) {
          throw FormatException('В плейлисте указан неизвестный трек: $id');
        }
        return track;
      });
      return LibraryPlaylist._(_text(row['name'], 'name'), list);
    });

    return LibraryIndex._(tracks.values, playlists);
  }
}

class ExportedLibrary {
  ExportedLibrary._(this.root, this.index);

  final Directory root;
  final LibraryIndex index;

  List<LibraryTrack> get tracks => index.tracks;
  List<LibraryPlaylist> get playlists => index.playlists;

  static Future<ExportedLibrary> open(Directory folder) async {
    final root = Directory(await folder.resolveSymbolicLinks());
    final manifest = await _libraryFile(root, 'Metadata/library.json');
    return ExportedLibrary._(
      root,
      LibraryIndex.parse(await manifest.readAsString()),
    );
  }

  Future<File> audioFile(LibraryTrack track) => _libraryFile(root, track.path);

  Future<File?> coverFile(LibraryTrack track) async {
    final path = track.coverPath;
    return path == null ? null : _libraryFile(root, path);
  }
}

final _invalidPathCharacters = RegExp(r'[\x00-\x1f\x7f<>:"\\|?*]');
final _reservedWindowsName = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])$',
  caseSensitive: false,
);

String _relativePath(Object? value, String area) {
  final path = _text(value, 'path');
  final parts = path.split('/');
  if (parts.length < 2 ||
      parts.first != area ||
      parts.any(
        (part) =>
            part.isEmpty ||
            part.endsWith('.') ||
            part.endsWith(' ') ||
            _invalidPathCharacters.hasMatch(part) ||
            _reservedWindowsName.hasMatch(part.split('.').first.trimRight()),
      )) {
    throw FormatException('Недопустимый путь в медиатеке: $path');
  }
  return path;
}

Future<File> _libraryFile(Directory root, String relative) async {
  final separator = Platform.pathSeparator;
  final area = relative.split('/').first;
  final base = root.path.endsWith(separator)
      ? root.path
      : '${root.path}$separator';
  final path = '$base${relative.replaceAll('/', separator)}';
  final canonical = await File(path).resolveSymbolicLinks();
  final prefix = '$base$area$separator';
  String comparable(String value) =>
      Platform.isWindows ? value.toLowerCase() : value;
  if (!comparable(canonical).startsWith(comparable(prefix))) {
    throw FileSystemException(
      'Файл находится за пределами медиатеки.',
      relative,
    );
  }
  final file = File(canonical);
  if (!await file.exists()) {
    throw FileSystemException('Файл медиатеки не найден.', relative);
  }
  return file;
}

Map<String, Object?> _object(Object? value, String label) {
  if (value is Map<String, Object?>) return value;
  throw FormatException('Ожидался объект: $label');
}

List<Object?> _list(Object? value, String label) {
  if (value is List<Object?>) return value;
  throw FormatException('Ожидался список: $label');
}

String _text(Object? value, String label, {bool allowEmpty = false}) {
  if (value is String && (allowEmpty || value.trim().isNotEmpty)) return value;
  throw FormatException('Ожидался текст: $label');
}

int _positiveInt(Object? value) {
  if (value is int && value > 0) return value;
  throw const FormatException('Недопустимая длительность трека.');
}
