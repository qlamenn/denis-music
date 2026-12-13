import 'dart:io';

import 'package:denis_music/exported_library.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln('Укажите путь к экспортированной папке Denis Music.');
    exitCode = 64;
    return;
  }
  try {
    final library = await ExportedLibrary.open(Directory(arguments.single));
    final formats = <String, int>{};
    var covers = 0;
    for (final track in library.tracks) {
      await library.audioFile(track);
      if (await library.coverFile(track) != null) covers++;
      formats.update(track.format, (count) => count + 1, ifAbsent: () => 1);
    }

    stdout.writeln('Аудиофайлы: ${library.tracks.length}');
    for (final entry in formats.entries) {
      stdout.writeln('${entry.key}: ${entry.value}');
    }
    stdout.writeln('Треки с обложками: $covers');
    for (final playlist in library.playlists) {
      stdout.writeln('${playlist.name}: ${playlist.tracks.length} треков');
    }
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}
