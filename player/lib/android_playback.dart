import 'dart:async';

import 'package:audio_service/audio_service.dart';

import 'exported_library.dart';
import 'playback.dart';

class AndroidPlayback extends BaseAudioHandler {
  static const shuffleAction = 'app.denismusic.toggle_shuffle';

  AndroidPlayback(this.player) {
    player.addListener(_publish);
    player.positionChanges.addListener(_publish);
    _publish();
  }

  final Playback player;
  LibraryTrack? _track;
  int _artworkRequest = 0;
  (AudioProcessingState, bool, bool, bool, bool, String?)? _lastState;

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> skipToNext() => player.move(1);

  @override
  Future<void> skipToPrevious() => player.move(-1);

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> stop() => player.clear();

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if (player.shuffled != (shuffleMode != AudioServiceShuffleMode.none)) {
      player.toggleShuffle();
    }
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) {
    if (name != shuffleAction) return super.customAction(name, extras);
    return setShuffleMode(
      player.shuffled
          ? AudioServiceShuffleMode.none
          : AudioServiceShuffleMode.all,
    );
  }

  @override
  Future<void> onTaskRemoved() async {
    if (!player.playing && !player.busy) await stop();
  }

  void _publish() {
    final track = player.current;
    final trackChanged = !identical(track, _track);
    if (trackChanged) {
      _track = track;
      final request = ++_artworkRequest;
      mediaItem.add(
        track == null
            ? null
            : MediaItem(
                id: track.id,
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: player.duration,
              ),
      );
      if (track?.coverPath != null) unawaited(_publishArtwork(request));
    } else if (mediaItem.value case final item?) {
      if (item.duration != player.duration) {
        mediaItem.add(item.copyWith(duration: player.duration));
      }
    }

    final processing = switch ((track, player.ready, player.error)) {
      (null, _, _) => AudioProcessingState.idle,
      (_, true, _) => AudioProcessingState.ready,
      (_, _, String()) => AudioProcessingState.error,
      _ => AudioProcessingState.loading,
    };
    final playing =
        track != null &&
        (player.playing ||
            (processing == AudioProcessingState.loading &&
                playbackState.value.playing));
    final state = (
      processing,
      playing,
      player.canPrevious,
      player.canNext,
      player.shuffled,
      player.error,
    );
    final old = playbackState.value;
    final delta = (player.position - old.position).inMilliseconds.abs();
    if (!trackChanged && state == _lastState && delta < (playing ? 1200 : 1)) {
      return;
    }
    _lastState = state;
    final controls = track == null
        ? <MediaControl>[]
        : [
            if (player.canPrevious) MediaControl.skipToPrevious,
            playing ? MediaControl.pause : MediaControl.play,
            if (player.canNext) MediaControl.skipToNext,
          ];
    final compactIndices = List.generate(controls.length, (i) => i);
    if (track != null) {
      controls.add(
        MediaControl.custom(
          androidIcon: player.shuffled
              ? 'drawable/ic_shuffle_on'
              : 'drawable/ic_shuffle_off',
          label: player.shuffled
              ? 'Выключить перемешивание'
              : 'Перемешать треки',
          name: shuffleAction,
        ),
      );
    }
    playbackState.add(
      PlaybackState(
        controls: controls,
        androidCompactActionIndices: compactIndices,
        systemActions: {
          if (player.ready) MediaAction.seek,
          if (track != null) MediaAction.setShuffleMode,
        },
        processingState: processing,
        playing: playing,
        updatePosition: player.position,
        errorMessage: player.error,
        shuffleMode: player.shuffled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  Future<void> _publishArtwork(int request) async {
    try {
      final uri = await player.currentArtworkUri();
      if (uri != null &&
          request == _artworkRequest &&
          mediaItem.value != null) {
        mediaItem.add(mediaItem.value!.copyWith(artUri: uri));
      }
    } on Exception {
      // The session remains usable when the document provider can't open the cover.
    }
  }
}
