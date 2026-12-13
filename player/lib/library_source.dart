import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'exported_library.dart';
import 'library_selection.dart';

class PlayerLibrary {
  const PlayerLibrary({
    required this.index,
    required this.audio,
    required this.cover,
    this.artworkUri,
    this.thumbnail,
  });

  final LibraryIndex index;
  final Future<Uri> Function(LibraryTrack) audio;
  final Future<Uint8List?> Function(LibraryTrack) cover;
  final Future<Uri?> Function(LibraryTrack)? artworkUri;
  final Future<Uint8List?> Function(LibraryTrack)? thumbnail;
}

const _documents = MethodChannel('app.denismusic/documents');
final _preferences = SharedPreferencesAsync();
const _selectionKey = 'library.selectedFolder';
final _selection = LibrarySelection(
  build: () async {
    final package = await PackageInfo.fromPlatform();
    return '${package.version}+${package.buildNumber}';
  },
  read: () => _preferences.getString(_selectionKey),
  write: (value) => _preferences.setString(_selectionKey, value),
);

Future<PlayerLibrary?> selectLibrary() async {
  final path = Platform.isAndroid
      ? await _documents.invokeMethod<String>('selectFolder')
      : await getDirectoryPath(confirmButtonText: 'Открыть медиатеку');
  if (path == null) return null;
  final library = await _openLibraryPath(path);
  try {
    await _selection.remember(path);
  } on Exception catch (error) {
    debugPrint('Не удалось сохранить выбор медиатеки: $error');
  }
  return library;
}

Future<PlayerLibrary?> restoreLibrary() async {
  final path = await _selection.restore();
  return path == null ? null : await _openLibraryPath(path);
}

Future<PlayerLibrary> _openLibraryPath(String path) async {
  if (Platform.isAndroid) {
    final tree = path;
    Map<String, String> arguments(String path) => {'tree': tree, 'path': path};
    Future<Uri?> resolve(String path) async {
      final uri = await _documents.invokeMethod<String>(
        'resolveFile',
        arguments(path),
      );
      return uri == null ? null : Uri.parse(uri);
    }

    Future<Uint8List> read(String path, int maxBytes) async =>
        (await _documents.invokeMethod<Uint8List>('readFile', {
          ...arguments(path),
          'maxBytes': maxBytes,
        }))!;

    final manifest = await read('Metadata/library.json', 32 * 1024 * 1024);
    return PlayerLibrary(
      index: LibraryIndex.parse(utf8.decode(manifest)),
      audio: (track) async =>
          await resolve(track.path) ??
          (throw FileSystemException('Аудиофайл не найден.', track.path)),
      cover: (track) async {
        final path = track.coverPath;
        return path == null ? null : await read(path, 8 * 1024 * 1024);
      },
      artworkUri: (track) async {
        final path = track.coverPath;
        return path == null ? null : await resolve(path);
      },
      thumbnail: (track) async {
        final path = track.coverPath;
        return path == null
            ? null
            : await _documents.invokeMethod<Uint8List>(
                'readThumbnail',
                arguments(path),
              );
      },
    );
  }

  final library = await ExportedLibrary.open(Directory(path));
  return PlayerLibrary(
    index: library.index,
    audio: (track) async => (await library.audioFile(track)).uri,
    cover: (track) async =>
        await (await library.coverFile(track))?.readAsBytes(),
  );
}
