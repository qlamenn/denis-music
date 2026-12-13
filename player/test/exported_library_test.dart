import 'dart:convert';
import 'dart:io';

import 'package:denis_music/exported_library.dart';
import 'package:test/test.dart';

void main() {
  late Directory folder;
  late File manifest;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('denis-library-');
    manifest = File('${folder.path}/Metadata/library.json');
    await manifest.parent.create();
  });

  tearDown(() => folder.delete(recursive: true));

  Future<void> put(
    List<Map<String, Object?>> tracks,
    List<String> order, {
    int version = 1,
  }) async {
    await manifest.writeAsString(
      jsonEncode({
        'schema_version': version,
        'tracks': tracks,
        'playlists': [
          {'name': 'Избранное', 'track_ids': order},
        ],
      }),
    );
  }

  test(
    'keeps stable IDs and original playlist order with UTF-8 paths',
    () async {
      const audio = 'Artists/Исполнитель/Альбом/Песня #4.mp3';
      const artwork = 'Artwork/обложка.png';
      final song = File('${folder.path}/$audio');
      await song.parent.create(recursive: true);
      await song.writeAsBytes([1, 2]);
      final image = File('${folder.path}/$artwork');
      await image.parent.create();
      await image.writeAsBytes([3, 4]);
      await put(
        [
          _track('one', path: audio, cover: artwork),
          _track('two', path: 'Artists/Another/track.aac', format: 'AAC'),
        ],
        ['two', 'one', 'two'],
      );

      final library = await ExportedLibrary.open(folder);
      expect(library.tracks.map((track) => track.id), ['one', 'two']);
      expect(library.playlists.single.tracks.map((track) => track.id), [
        'two',
        'one',
        'two',
      ]);
      expect(library.tracks.last.format, 'AAC');
      final resolved = await library.audioFile(library.tracks.first);
      expect(await resolved.readAsBytes(), [1, 2]);
      final cover = await library.coverFile(library.tracks.first);
      expect(await cover?.readAsBytes(), [3, 4]);
      expect(await library.coverFile(library.tracks.last), isNull);
      await expectLater(
        library.audioFile(library.tracks.last),
        throwsA(isA<FileSystemException>()),
      );
    },
  );

  test(
    'rejects duplicate IDs, missing playlist entries and future formats',
    () async {
      for (final (tracks, order, version) in [
        ([_track('one'), _track('one')], ['one'], 1),
        ([_track('one')], ['missing'], 1),
        ([_track('one')], ['one'], 2),
      ]) {
        await put(tracks, order, version: version);
        await expectLater(ExportedLibrary.open(folder), throwsFormatException);
      }
    },
  );

  test('rejects paths outside the audio and cover directories', () async {
    for (final path in [
      '../secret.mp3',
      'Artists/../private.mp3',
      r'Artists/..\private.mp3',
      'Artists/C:/absolute.mp3',
      'Artists/CON.mp3',
      'Backups/unrelated.mp3',
    ]) {
      await put([_track('one', path: path)], ['one']);
      await expectLater(ExportedLibrary.open(folder), throwsFormatException);
    }
    await put(
      [_track('one', cover: 'Artwork/../Metadata/library.json')],
      ['one'],
    );
    await expectLater(ExportedLibrary.open(folder), throwsFormatException);
  });
}

Map<String, Object?> _track(
  String id, {
  String path = 'Artists/artist/track.mp3',
  String format = 'MP3',
  String? cover,
}) => {
  'id': id,
  'title': 'Песня',
  'artist': 'Исполнитель',
  'album': 'Альбом',
  'path': path,
  'format': format,
  'duration_ms': 123456,
  'cover_path': cover,
};
