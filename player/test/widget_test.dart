import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:denis_music/android_playback.dart';
import 'package:denis_music/exported_library.dart';
import 'package:denis_music/library_source.dart';
import 'package:denis_music/library_selection.dart';
import 'package:denis_music/mobile_player.dart';
import 'package:denis_music/playback.dart';
import 'package:denis_music/player_app.dart';
import 'package:denis_music/player_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'remembers a folder across launches and clears the choice on update',
    () async {
      String? saved;
      String version = '0.5.2+9';
      LibrarySelection openSettings() => LibrarySelection(
        build: () async => version,
        read: () async => saved,
        write: (value) async {
          saved = value;
        },
      );
      const path = 'Music/Denis Music Library';
      expect(await openSettings().restore(), isNull);
      await openSettings().remember(path);
      expect(await openSettings().restore(), path);
      version = '0.5.3+10';
      expect(await openSettings().restore(), isNull);
      await openSettings().remember(path);
      expect(await openSettings().restore(), path);
      saved = '{';
      expect(await openSettings().restore(), isNull);
    },
  );

  testWidgets('restores Android library and reuses an album thumbnail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIW2NgYGD4DwABBAEAHnOcQAAAAABJRU5ErkJggg==',
    );
    var pickerCalls = 0;
    var thumbnailReads = 0;
    var fullReads = 0;
    final engine = _TestEngine();
    final index = LibraryIndex.parse(
      jsonEncode({
        'schema_version': 1,
        'tracks': [
          {..._song('one', 'Первый', 'MP3'), 'cover_path': 'Artwork/album.png'},
          {..._song('two', 'Второй', 'MP3'), 'cover_path': 'Artwork/album.png'},
        ],
        'playlists': [],
      }),
    );
    await tester.pumpWidget(
      DenisMusicApp(
        androidPlayer: true,
        createEngine: () => engine,
        openLibrary: () async {
          pickerCalls++;
          return null;
        },
        restoreLibrary: () async => PlayerLibrary(
          index: index,
          audio: (track) async => Uri(scheme: 'file', path: track.path),
          cover: (_) async {
            fullReads++;
            return png;
          },
          thumbnail: (_) async {
            thumbnailReads++;
            return png;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rows = find.byWidgetPredicate(
      (widget) => widget is TrackArtwork && widget.size == 36,
    );
    expect(rows, findsNWidgets(2));
    final images = tester
        .widgetList<TrackArtwork>(rows)
        .map((widget) => widget.image)
        .toList();
    expect(identical(images[0], images[1]), isTrue);
    expect(await images.first, isA<Uint8List>());
    expect(thumbnailReads, 1);
    expect(fullReads, 0);
    expect(pickerCalls, 0);
  });

  test('Android media session controls the active playback queue', () async {
    final engine = _TestEngine();
    final player = Playback(engine);
    addTearDown(player.dispose);
    final index = LibraryIndex.parse(
      jsonEncode({
        'schema_version': 1,
        'tracks': [
          {..._song('one', 'Первый', 'AAC'), 'cover_path': 'Artwork/first.jpg'},
          _song('two', 'Второй', 'MP3'),
        ],
        'playlists': [],
      }),
    );
    final art = Uri.parse('content://denis.music/cover');
    final library = PlayerLibrary(
      index: index,
      audio: (track) async => Uri(scheme: 'file', path: track.path),
      cover: (_) async => null,
      artworkUri: (_) async => art,
    );
    await player.select(library, index.tracks, 0);
    final session = AndroidPlayback(player);
    await Future<void>.delayed(Duration.zero);
    expect(session.mediaItem.value?.artUri, art);
    expect(session.playbackState.value.playing, isTrue);
    var stateChanges = 0;
    player.addListener(() => stateChanges++);
    engine.reportPosition(const Duration(seconds: 9));
    expect(player.positionChanges.value, const Duration(seconds: 9));
    expect(stateChanges, 0);
    expect(session.playbackState.value.controls.take(2), [
      MediaControl.pause,
      MediaControl.skipToNext,
    ]);
    final shuffle = session.playbackState.value.controls.last;
    expect(shuffle.customAction?.name, AndroidPlayback.shuffleAction);
    expect(shuffle.androidIcon, 'drawable/ic_shuffle_off');
    await session.customAction(AndroidPlayback.shuffleAction);
    expect(player.shuffled, isTrue);
    expect(
      session.playbackState.value.shuffleMode,
      AudioServiceShuffleMode.all,
    );
    expect(
      session.playbackState.value.controls.last.androidIcon,
      'drawable/ic_shuffle_on',
    );
    expect(session.playbackState.value.androidCompactActionIndices, [0, 1]);
    expect(player.current?.id, 'one');
    expect(engine.loaded, hasLength(1));
    await session.customAction(AndroidPlayback.shuffleAction);
    expect(player.shuffled, isFalse);

    await session.pause();
    await session.pause();
    expect(player.playing, isFalse);
    await session.play();
    expect(player.playing, isTrue);
    await session.seek(const Duration(seconds: 21));
    expect(engine.seeked, const Duration(seconds: 21));
    await session.onTaskRemoved();
    expect(player.playing, isTrue);
    await session.skipToNext();
    expect(session.mediaItem.value?.title, 'Второй');
    expect(session.mediaItem.value?.artUri, isNull);
    expect(session.playbackState.value.controls.take(2), [
      MediaControl.skipToPrevious,
      MediaControl.pause,
    ]);
    await session.skipToPrevious();
    expect(session.mediaItem.value?.title, 'Первый');
    await session.stop();
    expect(session.mediaItem.value, isNull);
    expect(
      session.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
  });

  testWidgets('Android player opens and collapses without volume controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _TestEngine();
    final index = LibraryIndex.parse(
      jsonEncode({
        'schema_version': 1,
        'tracks': [
          _song('one', 'Первый', 'AAC'),
          _song('two', 'Второй', 'MP3'),
        ],
        'playlists': [],
      }),
    );
    await tester.pumpWidget(
      DenisMusicApp(
        androidPlayer: true,
        openLibrary: () async => PlayerLibrary(
          index: index,
          audio: (track) async => Uri(scheme: 'file', path: track.path),
          cover: (_) async => null,
        ),
        createEngine: () => engine,
      ),
    );
    await tester.tap(find.text('Открыть медиатеку'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Первый'));
    await tester.pumpAndSettle();
    expect(find.byType(MobileNowPlaying), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-position')), findsOneWidget);
    expect(find.byKey(const ValueKey('volume')), findsNothing);
    await tester.tap(find.byTooltip('Очередь'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Второй'));
    await tester.pumpAndSettle();
    expect(engine.loaded.last.path, endsWith('two.mp3'));
    expect(find.text('Второй'), findsOneWidget);
    await tester.tap(find.byTooltip('Свернуть плеер'));
    await tester.pumpAndSettle();
    expect(find.byType(MobileNowPlaying), findsNothing);
    expect(find.byType(MobileMiniPlayer), findsOneWidget);
    expect(find.byKey(const ValueKey('volume')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('open-mobile-player')));
    await tester.pumpAndSettle();
    expect(find.byType(MobileNowPlaying), findsOneWidget);
    expect(engine.loaded, hasLength(2));
  });

  test(
    'shuffles each track once and leaves the current track playing',
    () async {
      final engine = _TestEngine();
      final playback = Playback(engine);
      addTearDown(playback.dispose);
      final index = LibraryIndex.parse(
        jsonEncode({
          'schema_version': 1,
          'tracks': List.generate(
            8,
            (index) => _song('$index', 'Трек $index', 'MP3'),
          ),
          'playlists': [],
        }),
      );
      final library = PlayerLibrary(
        index: index,
        audio: (track) async => Uri(scheme: 'file', path: track.path),
        cover: (_) async => null,
      );

      await playback.select(library, index.tracks, 2);
      playback.toggleShuffle();
      expect(playback.current?.id, '2');
      expect(engine.loaded, hasLength(1));
      expect(playback.queue.take(3).map((track) => track.id), ['0', '1', '2']);

      final visited = [playback.current!.id];
      while (playback.canNext) {
        await playback.move(1);
        visited.add(playback.current!.id);
      }
      expect(visited, unorderedEquals(['2', '3', '4', '5', '6', '7']));
      final lastId = playback.current?.id;
      playback.toggleShuffle();
      expect(playback.current?.id, lastId);
      expect(
        playback.queue.map((track) => track.id),
        index.tracks.map((track) => track.id),
      );

      playback.toggleShuffle();
      await playback.select(library, index.tracks, 4);
      expect(playback.queue.first.id, '4');
      expect(
        playback.queue.map((track) => track.id),
        unorderedEquals(index.tracks.map((track) => track.id)),
      );
    },
  );

  testWidgets(
    'lays out the current track, library, queue and volume on desktop',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = _TestEngine();
      final library = PlayerLibrary(
        index: LibraryIndex.parse(
          jsonEncode({
            'schema_version': 1,
            'tracks': [
              _song('first', 'Текущая песня', 'MP3'),
              _song('second', 'Следующая песня', 'AAC'),
            ],
            'playlists': [],
          }),
        ),
        audio: (track) async => Uri(scheme: 'file', path: track.path),
        cover: (_) async => null,
      );
      await tester.pumpWidget(
        DenisMusicApp(
          openLibrary: () async => library,
          createEngine: () => engine,
        ),
      );
      await tester.tap(find.text('Открыть медиатеку'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Текущая песня'));
      await tester.pumpAndSettle();

      final cover = find.byWidgetPredicate(
        (widget) => widget is TrackArtwork && widget.size == 156,
      );
      final left = tester.getCenter(find.text('Медиатека'));
      final center = tester.getCenter(cover);
      final right = tester.getCenter(find.text('Дальше в очереди'));
      expect(left.dx, lessThan(center.dx));
      expect(center.dx, lessThan(right.dx));
      expect(find.text('Текущая песня'), findsNWidgets(3));
      expect(find.text('Следующая песня'), findsNWidgets(2));
      expect(find.byKey(const ValueKey('volume')), findsOneWidget);
      await tester.tap(find.byTooltip('Перемешать треки'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Выключить перемешивание'), findsOneWidget);
      expect(engine.loaded, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'imports the library, filters tracks and preserves playback order',
    (tester) async {
      tester.view.physicalSize = const Size(412, 870);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = _TestEngine();
      final index = LibraryIndex.parse(
        jsonEncode({
          'schema_version': 1,
          'tracks': [
            _song('first', 'Первый', 'MP3'),
            _song('second', 'Второй', 'AAC'),
          ],
          'playlists': [
            {
              'name': 'Избранное',
              'track_ids': ['second', 'first'],
            },
          ],
        }),
      );
      final library = PlayerLibrary(
        index: index,
        audio: (track) async => Uri(scheme: 'file', path: track.path),
        cover: (_) async => null,
      );
      await tester.pumpWidget(
        DenisMusicApp(
          openLibrary: () async => library,
          createEngine: () => engine,
        ),
      );
      await tester.tap(find.text('Открыть медиатеку'));
      await tester.pumpAndSettle();
      expect(find.text('Первый'), findsOneWidget);
      expect(find.text('Второй'), findsOneWidget);

      await tester.tap(find.text('Избранное'));
      final search = find.byType(TextField);
      await tester.enterText(search, 'ВТОРОЙ');
      await tester.pumpAndSettle();
      expect(find.text('Первый'), findsNothing);
      expect(find.text('Второй'), findsOneWidget);
      await tester.tap(find.text('Второй'));
      await tester.pumpAndSettle();
      expect(engine.loaded.single.path, endsWith('second.aac'));
      expect(find.byTooltip('Пауза'), findsOneWidget);

      await tester.tap(find.byTooltip('Пауза'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Воспроизвести'), findsOneWidget);
      await tester.tap(find.byTooltip('Воспроизвести'));
      await tester.pumpAndSettle();
      engine.finish();
      await tester.pumpAndSettle();
      expect(engine.loaded.last.path, endsWith('first.mp3'));
      expect(engine.loaded, hasLength(2));

      await tester.tap(find.byTooltip('Предыдущий трек'));
      await tester.pumpAndSettle();
      expect(engine.loaded.last.path, endsWith('second.aac'));
      expect(engine.loaded, hasLength(3));

      final slider = find.byKey(const ValueKey('position'));
      await tester.drag(slider, const Offset(95, 0));
      await tester.pumpAndSettle();
      expect(engine.seeked, greaterThan(Duration.zero));

      final volume = find.byKey(const ValueKey('volume'));
      await tester.tapAt(tester.getCenter(volume));
      await tester.pumpAndSettle();
      final audibleLevel = engine.level;
      expect(audibleLevel, inExclusiveRange(0.35, 0.65));
      await tester.tap(find.byTooltip('Выключить звук'));
      await tester.pumpAndSettle();
      expect(engine.level, 0);
      await tester.tap(find.byTooltip('Включить звук'));
      await tester.pumpAndSettle();
      expect(engine.level, audibleLevel);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(engine.disposed, isTrue);
    },
  );

  for (final size in [const Size(1280, 800), const Size(412, 870)]) {
    testWidgets('keeps current artwork fixed while scrolling at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final index = LibraryIndex.parse(
        jsonEncode({
          'schema_version': 1,
          'tracks': List.generate(40, (i) => _song('$i', 'Трек $i', 'MP3')),
          'playlists': [
            {
              'name': 'Избранное',
              'track_ids': ['0', '1'],
            },
          ],
        }),
      );
      await tester.pumpWidget(
        DenisMusicApp(
          openLibrary: () async => PlayerLibrary(
            index: index,
            audio: (track) async => Uri(scheme: 'file', path: track.path),
            cover: (_) async => null,
          ),
          createEngine: _TestEngine.new,
        ),
      );
      await tester.tap(find.text('Открыть медиатеку'));
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('track-list'));
      final firstTrack = find.descendant(
        of: list,
        matching: find.text('Трек 0'),
      );
      await tester.tap(firstTrack);
      await tester.pumpAndSettle();

      final artwork = find.byKey(const ValueKey('current-artwork'));
      final initialRect = tester.getRect(artwork);
      await tester.drag(list, const Offset(0, -350));
      await tester.pumpAndSettle();

      expect(tester.getRect(artwork), initialRect);
      expect(firstTrack.hitTestable(), findsNothing);
      expect(find.text('Сейчас играет').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('shows an import error and can retry', (tester) async {
    final engine = _TestEngine();
    await tester.pumpWidget(
      DenisMusicApp(
        openLibrary: () async =>
            throw const FormatException('Неизвестный формат.'),
        createEngine: () => engine,
      ),
    );
    await tester.tap(find.text('Открыть медиатеку'));
    await tester.pumpAndSettle();
    expect(find.text('Неизвестный формат.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });
}

Map<String, Object> _song(String id, String title, String codec) => {
  'id': id,
  'title': title,
  'artist': 'Исполнитель',
  'album': 'Альбом',
  'format': codec,
  'path': 'Artists/test/$id.${codec.toLowerCase()}',
  'duration_ms': 123456,
};

class _TestEngine implements PlaybackEngine {
  final _playing = StreamController<bool>.broadcast(sync: true);
  final _positions = StreamController<Duration>.broadcast(sync: true);
  final _ended = StreamController<void>.broadcast(sync: true);
  final _errors = StreamController<Object>.broadcast(sync: true);
  final List<Uri> loaded = [];
  Duration seeked = Duration.zero;
  double level = 1;
  bool disposed = false;

  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<Duration> get positions => _positions.stream;
  @override
  Stream<void> get ended => _ended.stream;
  @override
  Stream<Object> get errors => _errors.stream;
  @override
  Future<Duration?> load(Uri uri) async {
    loaded.add(uri);
    return const Duration(minutes: 2);
  }

  @override
  Future<void> play() async => _playing.add(true);
  @override
  Future<void> pause() async => _playing.add(false);
  @override
  Future<void> setVolume(double value) async => level = value;
  @override
  Future<void> seek(Duration position) async {
    seeked = position;
    _positions.add(position);
  }

  @override
  Future<void> stop() async => _playing.add(false);

  void finish() => _ended.add(null);
  void reportPosition(Duration position) => _positions.add(position);

  @override
  Future<void> dispose() async {
    disposed = true;
    await Future.wait([
      _playing.close(),
      _positions.close(),
      _ended.close(),
      _errors.close(),
    ]);
  }
}
