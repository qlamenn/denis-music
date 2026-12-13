import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'exported_library.dart';
import 'playback.dart';
import 'player_controls.dart';
import 'player_theme.dart';

class MobileMiniPlayer extends StatelessWidget {
  const MobileMiniPlayer({
    super.key,
    required this.playback,
    required this.artwork,
    required this.open,
  });

  final Playback playback;
  final Future<Uint8List?>? artwork;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final track = playback.current;
    if (track == null) return const SizedBox.shrink();
    final duration = playback.duration.inMilliseconds;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: Material(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: playerBorder),
        ),
        clipBehavior: Clip.antiAlias,
        color: playerRaised,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    button: true,
                    label: 'Открыть текущий трек',
                    child: InkWell(
                      key: const ValueKey('open-mobile-player'),
                      onTap: open,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            TrackArtwork(size: 44, image: artwork),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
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
                            const Icon(
                              Icons.keyboard_arrow_up_rounded,
                              color: playerMuted,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _PlayButton(playback: playback),
                _SkipButton(playback: playback, forward: true),
                const SizedBox(width: 4),
              ],
            ),
            ValueListenableBuilder(
              valueListenable: playback.positionChanges,
              builder: (_, position, _) => LinearProgressIndicator(
                minHeight: 2,
                value: duration <= 0
                    ? 0
                    : (position.inMilliseconds / duration)
                          .clamp(0, 1)
                          .toDouble(),
                backgroundColor: playerBorder,
                color: playerAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MobileNowPlaying extends StatelessWidget {
  const MobileNowPlaying({
    super.key,
    required this.playback,
    required this.artwork,
    required this.collection,
  });

  final Playback playback;
  final Future<Uint8List?>? Function() artwork;
  final String collection;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light,
    child: Scaffold(
      body: SpaceBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: Row(
                  children: [
                    IconButton.outlined(
                      tooltip: 'Свернуть плеер',
                      onPressed: () => Navigator.pop(context),
                      style: IconButton.styleFrom(
                        side: const BorderSide(color: playerBorder),
                      ),
                      icon: const Icon(Icons.keyboard_arrow_down_rounded),
                    ),
                    Expanded(
                      child: Text(
                        collection,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: playerText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton.outlined(
                      tooltip: 'Очередь',
                      onPressed: () => _showQueue(context),
                      style: IconButton.styleFrom(
                        side: const BorderSide(color: playerBorder),
                      ),
                      icon: const Icon(Icons.queue_music_rounded),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: playback,
                  builder: (context, _) => LayoutBuilder(
                    builder: (context, bounds) {
                      final landscape =
                          bounds.maxWidth >= 620 &&
                          bounds.maxWidth > bounds.maxHeight;
                      final availableWidth = math.max(
                        0.0,
                        bounds.maxWidth - 40,
                      );
                      final coverSize = landscape
                          ? math.min(
                              bounds.maxWidth * .42,
                              math.max(144.0, bounds.maxHeight - 24),
                            )
                          : math.min(
                              math.min(460.0, availableWidth),
                              math.max(132.0, bounds.maxHeight * .56),
                            );
                      final cover = DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x5c000000),
                              blurRadius: 28,
                              offset: Offset(0, 12),
                            ),
                          ],
                        ),
                        child: TrackArtwork(size: coverSize, image: artwork()),
                      );
                      final controls = _NowPlayingControls(
                        playback: playback,
                        centered: !landscape,
                      );
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: math.max(0, bounds.maxHeight - 32),
                          ),
                          child: landscape
                              ? Row(
                                  children: [
                                    cover,
                                    const SizedBox(width: 24),
                                    Expanded(child: controls),
                                  ],
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    cover,
                                    const SizedBox(height: 28),
                                    controls,
                                  ],
                                ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  void _showQueue(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => ListenableBuilder(
      listenable: playback,
      builder: (context, _) {
        final next = playback.queuePosition;
        final upcoming = playback.queue.skip(next).toList(growable: false);
        return SafeArea(
          top: false,
          child: Column(
            children: [
              const Text(
                'Дальше в очереди',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: upcoming.isEmpty
                    ? const Center(child: Text('Очередь закончилась'))
                    : ListView.builder(
                        itemCount: upcoming.length,
                        itemBuilder: (_, index) {
                          final track = upcoming[index];
                          return ListTile(
                            leading: const Icon(
                              Icons.music_note_rounded,
                              color: playerMuted,
                            ),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: playback.busy
                                ? null
                                : () {
                                    Navigator.pop(context);
                                    playback.move(index + 1);
                                  },
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _NowPlayingControls extends StatelessWidget {
  const _NowPlayingControls({required this.playback, required this.centered});

  final Playback playback;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final track = playback.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          track?.title ?? 'Выбери трек',
          textAlign: centered ? TextAlign.center : TextAlign.start,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 31,
            fontWeight: FontWeight.w800,
            height: 1.12,
            letterSpacing: -.7,
          ),
        ),
        if (track != null) ...[
          const SizedBox(height: 8),
          Text(
            track.artist,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: playerMuted,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (playback.error case final error?) ...[
          const SizedBox(height: 8),
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 16),
        _MobileTimeline(playback: playback, track: track),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton.outlined(
              tooltip: playback.shuffled
                  ? 'Выключить перемешивание'
                  : 'Перемешать треки',
              isSelected: playback.shuffled,
              selectedIcon: const Icon(
                Icons.shuffle_rounded,
                color: playerAccent,
              ),
              style: IconButton.styleFrom(
                backgroundColor: playback.shuffled
                    ? playerSelected
                    : Colors.transparent,
                side: BorderSide(
                  color: playback.shuffled ? playerAccent : playerBorder,
                ),
              ),
              icon: const Icon(Icons.shuffle_rounded),
              onPressed: playback.busy ? null : playback.toggleShuffle,
            ),
            _SkipButton(playback: playback, forward: false),
            _PlayButton(playback: playback, large: true),
            _SkipButton(playback: playback, forward: true),
            const SizedBox(width: 48),
          ],
        ),
      ],
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.playback, this.large = false});

  final Playback playback;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final playing = playback.playing;
    final action = playback.busy || playback.current == null
        ? null
        : playback.toggle;
    final tooltip = playing ? 'Пауза' : 'Воспроизвести';
    final icon = Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded);
    return large
        ? IconButton.filled(
            tooltip: tooltip,
            onPressed: action,
            iconSize: 36,
            style: IconButton.styleFrom(minimumSize: const Size.square(72)),
            icon: icon,
          )
        : IconButton(tooltip: tooltip, onPressed: action, icon: icon);
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.playback, required this.forward});

  final Playback playback;
  final bool forward;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: forward ? 'Следующий трек' : 'Предыдущий трек',
    icon: Icon(forward ? Icons.skip_next_rounded : Icons.skip_previous_rounded),
    onPressed:
        playback.busy || !(forward ? playback.canNext : playback.canPrevious)
        ? null
        : () => playback.move(forward ? 1 : -1),
  );
}

class _MobileTimeline extends StatefulWidget {
  const _MobileTimeline({required this.playback, required this.track});

  final Playback playback;
  final LibraryTrack? track;

  @override
  State<_MobileTimeline> createState() => _MobileTimelineState();
}

class _MobileTimelineState extends State<_MobileTimeline> {
  double? _drag;

  @override
  void didUpdateWidget(covariant _MobileTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track != widget.track) _drag = null;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.playback.positionChanges,
    builder: (_, position, _) => _timelineAt(position),
  );

  Widget _timelineAt(Duration elapsed) {
    final playback = widget.playback;
    final limit = playback.duration.inMilliseconds.toDouble();
    final position = (_drag ?? elapsed.inMilliseconds)
        .clamp(0, limit)
        .toDouble();
    const timeStyle = TextStyle(color: playerMuted, fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Slider(
          key: const ValueKey('mobile-position'),
          value: position,
          max: limit > 0 ? limit : 1,
          semanticFormatterCallback: (value) =>
              trackTime(Duration(milliseconds: value.round())),
          onChanged: playback.ready && !playback.busy
              ? (value) => setState(() => _drag = value)
              : null,
          onChangeEnd: (value) async {
            await playback.seek(Duration(milliseconds: value.round()));
            if (mounted) setState(() => _drag = null);
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              trackTime(Duration(milliseconds: position.round())),
              style: timeStyle,
            ),
            Text(
              '-${trackTime(Duration(milliseconds: (limit - position).round()))}',
              style: timeStyle,
            ),
          ],
        ),
      ],
    );
  }
}
