import 'dart:convert';

/// A library selection is valid for one installed build of the player.
class LibrarySelection {
  const LibrarySelection({
    required this.build,
    required this.read,
    required this.write,
  });

  final Future<String> Function() build;
  final Future<String?> Function() read;
  final Future<void> Function(String) write;

  Future<String?> restore() async {
    final saved = await read();
    if (saved == null) return null;
    try {
      final data = jsonDecode(saved);
      if (data case {
        'build': final String version,
        'path': final String path,
      }) {
        if (path.isNotEmpty && version == await build()) return path;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  Future<void> remember(String path) async {
    await write(jsonEncode({'build': await build(), 'path': path}));
  }
}
