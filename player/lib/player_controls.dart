import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'player_theme.dart';
import 'exported_library.dart';
import 'playback.dart';

class TrackArtwork extends StatelessWidget {
  const TrackArtwork({super.key, required this.size, this.image});

  final double size;
  final Future<Uint8List?>? image;

  @override
  Widget build(BuildContext context) {
    final placeholder = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff493460), Color(0xff241932), Color(0xff1b1429)],
        ),
      ),
      child: Center(
        child: Image.asset('assets/denis-music.png', width: size * .63),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size > 60 ? 16 : 9),
      child: SizedBox.square(
        dimension: size,
        child: FutureBuilder<Uint8List?>(
          future: image,
          builder: (_, snapshot) {
            final bytes = snapshot.data;
            if (snapshot.connectionState == ConnectionState.waiting ||
                bytes == null) {
              return placeholder;
            }
            return Image.memory(
              bytes,
              cacheWidth: size <= 52
                  ? (size * MediaQuery.devicePixelRatioOf(context)).ceil()
                  : null,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => placeholder,
            );
          },
        ),
      ),
    );
  }
}

class TransportBar extends StatefulWidget {
  const TransportBar({
    super.key,
    required this.playback,
    required this.disabled,
    this.artwork,
    this.desktopStyle = false,
  });

  final Playback playback;
  final bool disabled;
  final Future<Uint8List?>? artwork;
  final bool desktopStyle;

  @override
  State<TransportBar> createState() => _TransportBarState();
}

class _TransportBarState extends State<TransportBar> {
  LibraryTrack? _track;
  double? _drag;

  @override
  void didUpdateWidget(covariant TransportBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_track != widget.playback.current) {
      _track = widget.playback.current;
      _drag = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final playback = widget.playback;
    final track = playback.current;
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('shuffle'),
          tooltip: playback.shuffled
              ? 'Выключить перемешивание'
              : 'Перемешать треки',
          isSelected: playback.shuffled,
          selectedIcon: Icon(Icons.shuffle_rounded, color: playerAccent),
          icon: const Icon(Icons.shuffle_rounded, size: 20),
          onPressed: widget.disabled ? null : playback.toggleShuffle,
        ),
        IconButton(
          tooltip: 'Предыдущий трек',
          onPressed: widget.disabled || !playback.canPrevious
              ? null
              : () => playback.move(-1),
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        IconButton.filled(
          tooltip: playback.playing ? 'Пауза' : 'Воспроизвести',
          onPressed: widget.disabled || track == null ? null : playback.toggle,
          iconSize: 24,
          style: widget.desktopStyle
              ? IconButton.styleFrom(minimumSize: const Size.square(42))
              : null,
          icon: Icon(
            playback.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          ),
        ),
        IconButton(
          tooltip: 'Следующий трек',
          onPressed: widget.disabled || !playback.canNext
              ? null
              : () => playback.move(1),
          icon: const Icon(Icons.skip_next_rounded),
        ),
      ],
    );

    return Padding(
      padding: widget.desktopStyle
          ? const EdgeInsets.fromLTRB(8, 0, 8, 8)
          : EdgeInsets.zero,
      child: DecoratedBox(
        decoration: widget.desktopStyle
            ? BoxDecoration(
                color: playerSurface,
                border: Border.all(color: playerBorder),
                borderRadius: BorderRadius.circular(16),
              )
            : const BoxDecoration(
                color: playerSurface,
                border: Border(top: BorderSide(color: playerBorder)),
              ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 740) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (constraints.maxWidth < 335) ...[
                      buttons,
                      _volume(),
                    ] else
                      Row(
                        children: [
                          buttons,
                          const SizedBox(width: 8),
                          Expanded(child: _volume()),
                        ],
                      ),
                    _timeline(),
                  ],
                );
              }
              return Row(
                children: [
                  SizedBox(
                    width: constraints.maxWidth > 1000 ? 252 : 180,
                    child: Row(
                      children: [
                        TrackArtwork(
                          size: widget.desktopStyle ? 52 : 48,
                          image: widget.artwork,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track?.title ?? 'Выбери трек',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (track != null)
                                Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: playerMuted,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [buttons, _timeline()],
                      ),
                    ),
                  ),
                  SizedBox(width: 186, child: _volume()),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _timeline() => ValueListenableBuilder(
    valueListenable: widget.playback.positionChanges,
    builder: (_, position, _) => _timelineAt(position),
  );

  Widget _timelineAt(Duration elapsed) {
    final playback = widget.playback;
    final limit = playback.duration.inMilliseconds.toDouble();
    final position = (_drag ?? elapsed.inMilliseconds.toDouble()).clamp(
      0,
      limit,
    );
    const timeStyle = TextStyle(color: playerMuted, fontSize: 11);
    return Row(
      children: [
        Text(
          trackTime(Duration(milliseconds: position.round())),
          style: timeStyle,
        ),
        Expanded(
          child: Slider(
            key: const ValueKey('position'),
            value: position.toDouble(),
            max: limit > 0 ? limit : 1,
            semanticFormatterCallback: (value) =>
                trackTime(Duration(milliseconds: value.round())),
            onChanged: widget.disabled || !playback.ready
                ? null
                : (value) => setState(() => _drag = value),
            onChangeEnd: (value) async {
              await playback.seek(Duration(milliseconds: value.round()));
              if (mounted) setState(() => _drag = null);
            },
          ),
        ),
        Text(trackTime(playback.duration), style: timeStyle),
      ],
    );
  }

  Widget _volume() {
    final playback = widget.playback;
    final level = (playback.volume * 100).round();
    return Row(
      children: [
        IconButton(
          tooltip: level == 0 ? 'Включить звук' : 'Выключить звук',
          icon: Icon(
            level == 0
                ? Icons.volume_off_rounded
                : level < 50
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded,
            size: 20,
          ),
          onPressed: playback.toggleMute,
        ),
        Expanded(
          child: Semantics(
            label: 'Громкость',
            child: Slider(
              key: const ValueKey('volume'),
              value: playback.volume,
              semanticFormatterCallback: (value) => '${(value * 100).round()}%',
              onChanged: playback.setVolume,
            ),
          ),
        ),
        if (MediaQuery.sizeOf(context).width > 460)
          SizedBox(
            width: 40,
            child: Text(
              '$level%',
              textAlign: TextAlign.end,
              style: const TextStyle(color: playerMuted, fontSize: 11),
            ),
          ),
      ],
    );
  }
}

String trackTime(Duration value) =>
    '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';
