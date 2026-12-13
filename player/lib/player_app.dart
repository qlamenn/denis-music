import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'player_theme.dart';
import 'exported_library.dart';
import 'library_source.dart';
import 'mobile_player.dart';
import 'playback.dart';
import 'player_controls.dart';

class DenisMusicApp extends StatelessWidget {
  const DenisMusicApp({
    super.key,
    required this.openLibrary,
    required this.createEngine,
    this.restoreLibrary,
    this.androidPlayer = false,
    this.sharedPlayback,
  });

  final Future<PlayerLibrary?> Function() openLibrary;
  final Future<PlayerLibrary?> Function()? restoreLibrary;
  final PlaybackEngine Function() createEngine;
  final bool androidPlayer;
  final Playback? sharedPlayback;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Denis Music',
      theme: playerTheme(mobile: androidPlayer),
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: _LibraryPage(
        openLibrary: openLibrary,
        restoreLibrary: restoreLibrary,
        createEngine: createEngine,
        androidPlayer: androidPlayer,
        sharedPlayback: sharedPlayback,
      ),
    );
  }
}

class _LibraryPage extends StatefulWidget {
  const _LibraryPage({
    required this.openLibrary,
    required this.restoreLibrary,
    required this.createEngine,
    required this.androidPlayer,
    required this.sharedPlayback,
  });
  final Future<PlayerLibrary?> Function() openLibrary;
  final Future<PlayerLibrary?> Function()? restoreLibrary;
  final PlaybackEngine Function() createEngine;
  final bool androidPlayer;
  final Playback? sharedPlayback;

  @override
  State<_LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<_LibraryPage> {
  late final Playback _playback;
  final _search = TextEditingController();
  PlayerLibrary? _library;
  LibraryTrack? _artworkTrack;
  Future<Uint8List?>? _artwork;
  final _coverCache = <String, Future<Uint8List?>>{};
  final _thumbnailCache = <String, Future<Uint8List?>>{};
  String _playingCollection = 'Все треки';
  int _playlist = -1;
  bool _opening = false;
  String? _importError;
  List<int> _visible = [];

  bool get _windowsStyle => !widget.androidPlayer;

  List<LibraryTrack> get _tracks {
    final index = _library?.index;
    if (index == null) return [];
    return _playlist < 0 ? index.tracks : index.playlists[_playlist].tracks;
  }

  @override
  void initState() {
    super.initState();
    _playback = widget.sharedPlayback ?? Playback(widget.createEngine());
    _playback.addListener(_updateArtwork);
    final restore = widget.restoreLibrary;
    if (restore != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadLibrary(restore, replacePlayback: false));
      });
    }
  }

  void _updateArtwork() {
    final track = _playback.current;
    if (track == _artworkTrack) return;
    _artworkTrack = track;
    final library = _library;
    _artwork = track == null || track.coverPath == null || library == null
        ? null
        : _cover(library, track);
  }

  Future<Uint8List?>? _cover(
    PlayerLibrary library,
    LibraryTrack track, {
    bool thumbnail = false,
  }) {
    final path = track.coverPath;
    if (path == null) return null;
    final loadThumbnail = thumbnail ? library.thumbnail : null;
    final cache = loadThumbnail == null ? _coverCache : _thumbnailCache;
    final capacity = loadThumbnail != null ? 96 : (_windowsStyle ? 48 : 12);
    final cached = cache.remove(path);
    final image = cached ?? (loadThumbnail ?? library.cover)(track);
    cache[path] = image;
    if (cache.length > capacity) cache.remove(cache.keys.first);
    return image;
  }

  @override
  void dispose() {
    _playback.removeListener(_updateArtwork);
    if (widget.sharedPlayback == null) _playback.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _open() =>
      _loadLibrary(widget.openLibrary, replacePlayback: true);

  Future<void> _loadLibrary(
    Future<PlayerLibrary?> Function() load, {
    required bool replacePlayback,
  }) async {
    if (_opening || _playback.busy) return;
    setState(() {
      _opening = true;
      _importError = null;
    });
    try {
      final library = await load();
      if (library == null || !mounted) return;
      if (replacePlayback) await _playback.clear();
      if (!mounted) return;
      setState(() {
        _coverCache.clear();
        _thumbnailCache.clear();
        _library = library;
        _playlist = -1;
        _search.clear();
        _filter();
        _artworkTrack = null;
        _artwork = null;
        _updateArtwork();
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _importError = error is FormatException ? error.message : 'Не удалось открыть медиатеку. Выбери папку, экспортированную из Collector.';
        });
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _filter() {
    final words = _search.text.toLowerCase().trim().split(RegExp(r'\s+'));
    final tracks = _tracks;
    _visible = [
      for (var index = 0; index < tracks.length; index++)
        if (words.every(_searchableText(tracks[index]).contains)) index,
    ];
  }

  String _searchableText(LibraryTrack track) =>
      '${track.title} ${track.artist} ${track.album}'.toLowerCase();

  void _selectPlaylist(int index) {
    setState(() {
      _playlist = index;
      _filter();
    });
  }

  void _selectTrack(
    PlayerLibrary library,
    List<LibraryTrack> tracks,
    int index,
  ) {
    _playingCollection = _playlist < 0
        ? 'Все треки'
        : library.index.playlists[_playlist].name;
    unawaited(_playback.select(library, tracks, index));
    if (widget.androidPlayer) _openMobilePlayer();
  }

  void _openMobilePlayer() {
    if (_playback.current == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MobileNowPlaying(
            playback: _playback,
            artwork: () => _artwork,
            collection: _playingCollection,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _playback,
      builder: (context, _) {
        final library = _library;
        final disabled = _opening || _playback.busy;
        final error = _importError ?? _playback.error;
        return Scaffold(
          body: SpaceBackdrop(
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final desktop = bounds.maxWidth >= 760;
                  final showQueue = bounds.maxWidth >= 1130;
                  final padding = _windowsStyle && desktop ? 18.0 : 8.0;
                  return Column(
                    children: [
                      _header(library != null, disabled, desktop),
                      if (_opening) const LinearProgressIndicator(),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      Expanded(
                        child: library == null
                            ? _empty(disabled)
                            : Padding(
                                padding: EdgeInsets.fromLTRB(
                                  padding,
                                  4,
                                  padding,
                                  10,
                                ),
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (desktop) ...[
                                      SizedBox(
                                        width: _windowsStyle
                                            ? (bounds.maxWidth < 970
                                                  ? 184
                                                  : 240)
                                            : 204,
                                        child: _libraryPanel(library),
                                      ),
                                      SizedBox(width: _windowsStyle ? 14 : 10),
                                    ],
                                    Expanded(
                                      child: _tracksPanel(
                                        library,
                                        disabled,
                                        desktop,
                                      ),
                                    ),
                                    if (showQueue) ...[
                                      SizedBox(width: _windowsStyle ? 14 : 10),
                                      SizedBox(
                                        width: _windowsStyle ? 264 : 252,
                                        child: _queuePanel(disabled),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                      ),
                      if (library != null && widget.androidPlayer)
                        MobileMiniPlayer(
                          playback: _playback,
                          artwork: _artwork,
                          open: _openMobilePlayer,
                        )
                      else if (library != null)
                        TransportBar(
                          playback: _playback,
                          disabled: disabled,
                          artwork: _artwork,
                          desktopStyle: _windowsStyle,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(bool loaded, bool disabled, bool desktop) {
    final search = TextField(
      controller: _search,
      decoration: InputDecoration(
        hintText: 'Трек, исполнитель или альбом',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Очистить поиск',
                onPressed: () => setState(() {
                  _search.clear();
                  _filter();
                }),
                icon: const Icon(Icons.close_rounded),
              ),
        isDense: true,
        filled: true,
        fillColor: playerSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(_windowsStyle ? 13 : 14),
          borderSide: _windowsStyle
              ? const BorderSide(color: playerBorder)
              : BorderSide.none,
        ),
        enabledBorder: _windowsStyle
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: const BorderSide(color: playerBorder),
              )
            : null,
      ),
      onChanged: (_) => setState(_filter),
    );
    if (_windowsStyle && desktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Image.asset(
                'assets/denis-music.png',
                width: 42,
                height: 42,
              ),
            ),
            const SizedBox(width: 11),
            const Text(
              'Denis Music',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 23,
                letterSpacing: -.8,
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Align(
                alignment: Alignment.center,
                child: loaded
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: search,
                      )
                    : null,
              ),
            ),
            if (loaded) ...[
              const SizedBox(width: 24),
              OutlinedButton.icon(
                onPressed: disabled ? null : _open,
                style: OutlinedButton.styleFrom(
                  foregroundColor: playerText,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 13,
                  ),
                ),
                icon: const Icon(
                  Icons.folder_open_rounded,
                  size: 19,
                  color: playerAccent,
                ),
                label: const Text('Открыть папку'),
              ),
            ],
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
      child: Column(
        children: [
          Row(
            children: [
              Image.asset('assets/denis-music.png', width: 42, height: 42),
              const SizedBox(width: 10),
              const Text(
                'Denis Music',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
              ),
              if (loaded && desktop) ...[
                const SizedBox(width: 30),
                Expanded(
                  child: Align(
                    alignment: Alignment.center,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: search,
                    ),
                  ),
                ),
                const SizedBox(width: 20),
              ] else
                const Spacer(),
              if (loaded)
                IconButton(
                  icon: const Icon(Icons.folder_open_rounded),
                  tooltip: 'Открыть медиатеку',
                  onPressed: disabled ? null : _open,
                ),
            ],
          ),
          if (loaded && !desktop) ...[const SizedBox(height: 8), search],
        ],
      ),
    );
  }

  Widget _empty(bool disabled) => Center(
    child: Padding(
      padding: const EdgeInsets.all(22),
      child: _windowsStyle
          ? SingleChildScrollView(
              child: _panel(
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 38,
                    vertical: 30,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.asset(
                          'assets/denis-music.png',
                          width: 84,
                          height: 84,
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Твоя медиатека',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.8,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Выбери папку с музыкой, экспортированную из Collector',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: playerMuted),
                      ),
                      const SizedBox(height: 22),
                      FilledButton.icon(
                        onPressed: disabled ? null : _open,
                        icon: const Icon(Icons.folder_open_rounded),
                        label: const Text('Открыть медиатеку'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const TrackArtwork(size: 112),
                const SizedBox(height: 20),
                FilledButton.icon(
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('Открыть медиатеку'),
                  onPressed: disabled ? null : _open,
                ),
              ],
            ),
    ),
  );

  Widget _libraryPanel(PlayerLibrary library) => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PanelTitle('Медиатека', desktopStyle: _windowsStyle),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            itemCount: library.index.playlists.length + 1,
            itemBuilder: (context, index) {
              final item = index == 0
                  ? null
                  : library.index.playlists[index - 1];
              final count = item?.tracks.length ?? library.index.tracks.length;
              final name = item?.name ?? 'Все треки';
              final selected = _playlist == index - 1;
              final icon = item == null
                  ? Icons.library_music_outlined
                  : Icons.queue_music_rounded;
              return ListTile(
                dense: true,
                selected: selected,
                selectedTileColor: playerSelected,
                minLeadingWidth: _windowsStyle ? 30 : null,
                horizontalTitleGap: _windowsStyle ? 9 : null,
                contentPadding: _windowsStyle
                    ? const EdgeInsets.symmetric(horizontal: 9)
                    : null,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
                leading: _windowsStyle
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: selected ? playerAccent : playerRaised,
                        ),
                        child: SizedBox.square(
                          dimension: 30,
                          child: Icon(
                            icon,
                            size: 17,
                            color: selected ? playerOnAccent : playerAccent,
                          ),
                        ),
                      )
                    : Icon(icon, size: 21),
                title: Tooltip(
                  message: name,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _windowsStyle
                        ? const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          )
                        : null,
                  ),
                ),
                trailing: Text(
                  '$count',
                  style: const TextStyle(color: playerMuted, fontSize: 12),
                ),
                onTap: () => _selectPlaylist(index - 1),
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _tracksPanel(PlayerLibrary library, bool disabled, bool desktop) {
    return _panel(
      LayoutBuilder(
        builder: (context, bounds) {
          final compact = bounds.maxHeight < 300;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!desktop && library.index.playlists.isNotEmpty)
                _playlistChips(library),
              _hero(desktop && !compact, compact: compact),
              Expanded(
                child: _trackList(
                  library,
                  disabled,
                  desktop,
                  showAlbum: _windowsStyle && bounds.maxWidth >= 540,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _playlistChips(PlayerLibrary library) => SizedBox(
    height: 52,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: library.index.playlists.length + 1,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (_, index) => ChoiceChip(
        label: Text(
          index == 0 ? 'Все треки' : library.index.playlists[index - 1].name,
        ),
        selected: _playlist == index - 1,
        showCheckmark: false,
        selectedColor: playerSelected,
        side: BorderSide(
          color: _playlist == index - 1 ? playerAccent : playerBorder,
        ),
        labelStyle: TextStyle(
          color: _playlist == index - 1 ? playerAccent : playerMuted,
          fontWeight: FontWeight.w700,
        ),
        onSelected: (_) => _selectPlaylist(index - 1),
      ),
    ),
  );

  Widget _trackList(
    PlayerLibrary library,
    bool disabled,
    bool desktop, {
    required bool showAlbum,
  }) {
    final tracks = _tracks;
    final activeId = _playback.current?.id;
    return CustomScrollView(
      key: const ValueKey('track-list'),
      slivers: [
        SliverToBoxAdapter(
          child: Row(
            children: [
              _PanelTitle('Треки', desktopStyle: _windowsStyle),
              Text(
                '${_visible.length}',
                style: const TextStyle(color: playerMuted, fontSize: 12),
              ),
            ],
          ),
        ),
        if (_visible.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: Text('Треки не найдены')),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            sliver: SliverList.builder(
              itemCount: _visible.length,
              itemBuilder: (context, index) {
                final trackIndex = _visible[index];
                final track = tracks[trackIndex];
                final selected = activeId == track.id;
                return ListTile(
                  dense: _windowsStyle || !desktop,
                  minTileHeight: _windowsStyle ? 56 : null,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  selected: selected,
                  selectedTileColor: playerSelected,
                  minLeadingWidth: _windowsStyle ? 36 : null,
                  horizontalTitleGap: _windowsStyle ? 12 : null,
                  leading: TrackArtwork(
                    size: 36,
                    image: _cover(library, track, thumbnail: true),
                  ),
                  title: showAlbum
                      ? Row(
                          children: [
                            Expanded(flex: 3, child: _trackTitle(track)),
                            const SizedBox(width: 16),
                            Expanded(
                              flex: 2,
                              child: Text(
                                track.album,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: playerMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        )
                      : _trackTitle(track),
                  subtitle: Text(
                    showAlbum
                        ? track.artist
                        : [
                            track.artist,
                            track.album,
                          ].where((value) => value.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _windowsStyle
                        ? const TextStyle(color: playerMuted, fontSize: 12)
                        : null,
                  ),
                  trailing: SizedBox(
                    width: _windowsStyle
                        ? 24 + MediaQuery.textScalerOf(context).scale(50)
                        : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (selected && _playback.playing) ...[
                          const Icon(
                            Icons.graphic_eq_rounded,
                            color: playerAccent,
                            size: 15,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            trackTime(track.duration),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: playerMuted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  enabled: !disabled,
                  onTap: disabled
                      ? null
                      : () => _selectTrack(library, tracks, trackIndex),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _trackTitle(LibraryTrack track) => Text(
    track.title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: _windowsStyle ? const TextStyle(fontWeight: FontWeight.w700) : null,
  );

  Widget _hero(bool desktop, {required bool compact}) {
    final track = _playback.current;
    return SpaceBackdrop(
      featured: true,
      child: Padding(
        padding: EdgeInsets.all(
          compact
              ? 8
              : desktop
              ? 24
              : 14,
        ),
        child: Row(
          children: [
            TrackArtwork(
              key: const ValueKey('current-artwork'),
              size: compact
                  ? 48
                  : desktop
                  ? 156
                  : 78,
              image: _artwork,
            ),
            SizedBox(width: desktop ? 22 : 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (track != null && !compact) ...[
                    Row(
                      children: [
                        if (_windowsStyle) ...[
                          Icon(
                            _playback.playing
                                ? Icons.graphic_eq_rounded
                                : Icons.music_note_rounded,
                            color: playerAccent,
                            size: 15,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            _playback.playing
                                ? 'Сейчас играет'
                                : _playback.busy
                                ? 'Открываю трек'
                                : 'Текущий трек',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: playerAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_windowsStyle) const SizedBox(height: 8),
                  ],
                  Text(
                    track?.title ?? 'Выбери трек',
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      height: 1.06,
                      fontSize: compact
                          ? 18
                          : desktop
                          ? (_windowsStyle ? 44 : 42)
                          : 23,
                      fontWeight: FontWeight.w800,
                      letterSpacing: desktop ? -1.3 : -.45,
                    ),
                  ),
                  if (track != null) ...[
                    SizedBox(height: compact ? 4 : 8),
                    Text(
                      [
                        track.artist,
                        track.album,
                      ].where((value) => value.isNotEmpty).join(' · '),
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: playerMuted,
                        fontSize: desktop ? 15 : 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _queuePanel(bool disabled) {
    final next = _playback.queuePosition;
    final queue = _playback.queue;
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelTitle('Дальше в очереди', desktopStyle: _windowsStyle),
          if (next >= queue.length)
            Padding(
              padding: EdgeInsets.fromLTRB(14, 4, 14, 12),
              child: const Text(
                'Очередь пуста',
                style: TextStyle(color: playerMuted),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                itemCount: queue.length - next,
                itemBuilder: (context, index) {
                  final track = queue[next + index];
                  return ListTile(
                    dense: true,
                    minLeadingWidth: _windowsStyle ? 20 : null,
                    horizontalTitleGap: _windowsStyle ? 10 : null,
                    contentPadding: _windowsStyle
                        ? const EdgeInsets.symmetric(horizontal: 10)
                        : null,
                    leading: Icon(
                      Icons.music_note_rounded,
                      color: playerMuted,
                      size: 17,
                    ),
                    title: _trackTitle(track),
                    subtitle: Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _windowsStyle
                          ? const TextStyle(color: playerMuted, fontSize: 12)
                          : null,
                    ),
                    trailing: Text(
                      trackTime(track.duration),
                      style: const TextStyle(color: playerMuted, fontSize: 11),
                    ),
                    onTap: disabled ? null : () => _playback.move(index + 1),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _panel(Widget child) => Material(
    clipBehavior: Clip.antiAlias,
    color: playerSurface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: playerBorder),
    ),
    child: child,
  );
}

class _PanelTitle extends StatelessWidget {
  const _PanelTitle(this.label, {required this.desktopStyle});
  final String label;
  final bool desktopStyle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(14, desktopStyle ? 16 : 14, 14, 14),
    child: Text(
      label,
      style: TextStyle(
        fontSize: desktopStyle ? 16 : 15,
        fontWeight: FontWeight.w800,
        letterSpacing: desktopStyle ? -.25 : null,
      ),
    ),
  );
}
