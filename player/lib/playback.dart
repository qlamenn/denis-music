import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'exported_library.dart';
import 'library_source.dart';

abstract interface class PlaybackEngine {
  Stream<bool> get playing;
  Stream<Duration> get positions;
  Stream<void> get ended;
  Stream<Object> get errors;
  Future<Duration?> load(Uri uri);
  Future<void> play();
  Future<void> pause();
  Future<void> setVolume(double value);
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

class LocalAudioEngine implements PlaybackEngine {
  final _player = AudioPlayer();

  @override
  Stream<bool> get playing => _player.playingStream;
  @override
  late final Stream<Duration> positions = _player.createPositionStream();
  @override
  Stream<void> get ended => _player.processingStateStream
      .distinct()
      .where((state) => state == ProcessingState.completed)
      .map((_) {});
  @override
  Stream<Object> get errors => _player.errorStream;
  @override
  Future<Duration?> load(Uri uri) =>
      _player.setAudioSource(AudioSource.uri(uri));
  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> setVolume(double value) => _player.setVolume(value);
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> dispose() => _player.dispose();
}

class Playback extends ChangeNotifier {
  Playback(this._engine) {
    _subscriptions = [
      _engine.playing.listen((value) {
        _playing = value;
        _changed();
      }),
      _engine.positions.listen((value) {
        if (_ready && !_disposed) _position.value = value;
      }),
      _engine.ended.listen((_) => unawaited(_finishTrack())),
      _engine.errors.listen((_) {
        if (_ready) {
          _error = 'Воспроизведение остановилось из-за ошибки.';
          _ready = false;
          _changed();
        }
      }),
    ];
  }

  final PlaybackEngine _engine;
  late final List<StreamSubscription<dynamic>> _subscriptions;
  List<LibraryTrack> _queue = const [];
  List<LibraryTrack> _playlist = const [];
  List<int> _order = const [];
  PlayerLibrary? _library;
  int _index = 0;
  int _generation = 0;
  bool _ready = false;
  Completer<void>? _operation;
  bool _playing = false;
  bool _finished = false;
  bool _disposed = false;
  final _position = ValueNotifier(Duration.zero);
  Duration _duration = Duration.zero;
  String? _error;
  double _volume = 1;
  double _audibleVolume = 1;
  bool _updatingVolume = false;
  bool _shuffled = false;

  LibraryTrack? get current => _queue.isEmpty ? null : _queue[_index];
  int get queuePosition => _queue.isEmpty ? 0 : _index + 1;
  int get queueLength => _queue.length;
  List<LibraryTrack> get queue => _queue;
  bool get shuffled => _shuffled;
  double get volume => _volume;
  bool get canPrevious => _index > 0;
  bool get canNext => _index + 1 < _queue.length;
  bool get ready => _ready;
  bool get busy => _operation != null;
  bool get playing => _playing;
  Duration get position => _position.value;
  ValueListenable<Duration> get positionChanges => _position;
  Duration get duration => _duration;
  String? get error => _error;

  Future<Uri?> currentArtworkUri() async {
    final track = current;
    return track == null ? null : await _library?.artworkUri?.call(track);
  }

  Future<void> select(
    PlayerLibrary library,
    List<LibraryTrack> tracks,
    int index,
  ) => _perform(() async {
    _library = library;
    _playlist = List.unmodifiable(tracks);
    final order = List.generate(tracks.length, (position) => position);
    if (_shuffled) {
      order.removeAt(index);
      order.shuffle();
      order.insert(0, index);
    }
    _setOrder(order);
    await _load(_shuffled ? 0 : index);
  });

  void toggleShuffle() {
    if (busy || _disposed) return;
    _shuffled = !_shuffled;
    if (_order.isNotEmpty) {
      if (_shuffled) {
        final upcoming = _order.sublist(_index + 1)..shuffle();
        _setOrder([..._order.take(_index + 1), ...upcoming]);
      } else {
        _index = _order[_index];
        _setOrder(List.generate(_playlist.length, (position) => position));
      }
    }
    _changed();
  }

  void _setOrder(List<int> order) {
    _order = order;
    _queue = List.unmodifiable(order.map((index) => _playlist[index]));
  }

  Future<void> move(int delta) {
    final index = _index + delta;
    if (index < 0 || index >= _queue.length) return Future.value();
    return _perform(() => _load(index));
  }

  Future<void> toggle() => _playing ? pause() : play();

  Future<void> play() => _perform(() async {
    if (current == null) return;
    if (!_ready) {
      await _load(_index);
    } else if (!_playing) {
      if (_finished) {
        await _engine.seek(Duration.zero);
        _finished = false;
      }
      unawaited(_play(_generation));
    }
  });

  Future<void> pause() => _perform(() async {
    if (_ready && _playing) await _engine.pause();
  });

  Future<void> seek(Duration position) => _perform(() async {
    if (!_ready) return;
    final target = position.isNegative
        ? Duration.zero
        : position > _duration
        ? _duration
        : position;
    await _engine.seek(target);
    if (_disposed) return;
    _finished = false;
    _position.value = target;
  });

  void setVolume(double value) {
    final level = value.clamp(0, 1).toDouble();
    if (_disposed || level == _volume) return;
    _volume = level;
    if (level > 0) _audibleVolume = level;
    _changed();
    if (!_updatingVolume) unawaited(_applyVolume());
  }

  void toggleMute() => setVolume(_volume == 0 ? _audibleVolume : 0);

  Future<void> _applyVolume() async {
    _updatingVolume = true;
    try {
      while (!_disposed) {
        final level = _volume;
        try {
          await _engine.setVolume(level);
        } on Exception {
          if (level != _volume) continue;
          _error = 'Не удалось изменить громкость.';
          _changed();
          break;
        }
        if (level == _volume) break;
      }
    } finally {
      _updatingVolume = false;
    }
  }

  Future<void> clear() async {
    var pending = _operation;
    while (pending != null) {
      await pending.future;
      pending = _operation;
    }
    await _perform(() async {
      _generation++;
      _queue = const [];
      _playlist = const [];
      _order = const [];
      _index = 0;
      _library = null;
      _ready = false;
      _finished = false;
      _duration = Duration.zero;
      _position.value = Duration.zero;
      await _engine.stop();
    });
  }

  Future<void> _load(int index) async {
    _generation++;
    _index = index;
    _duration = current!.duration;
    _ready = false;
    _finished = false;
    _position.value = Duration.zero;
    _changed();
    await _engine.stop();
    final uri = await _library!.audio(current!);
    if (_disposed) return;
    final duration = await _engine.load(uri);
    if (_disposed) return;
    if (duration != null && duration > Duration.zero) _duration = duration;
    _ready = true;
    unawaited(_play(_generation));
  }

  Future<void> _play(int generation) async {
    try {
      await _engine.play();
    } catch (_) {
      if (generation == _generation && !_disposed) {
        _error = 'Не удалось воспроизвести трек.';
        _ready = false;
        _changed();
      }
    }
  }

  Future<void> _finishTrack() async {
    if (!_ready) return;
    final generation = _generation;
    await _operation?.future;
    if (!_ready || generation != _generation || _disposed) return;
    if (canNext) {
      await move(1);
    } else {
      _finished = true;
      await _perform(_engine.pause);
    }
  }

  Future<void> _perform(Future<void> Function() operation) async {
    if (busy || _disposed) return;
    final operationDone = Completer<void>();
    _operation = operationDone;
    _error = null;
    _changed();
    try {
      await operation();
    } on Exception {
      _ready = false;
      _error = 'Не удалось открыть или воспроизвести этот файл.';
    } finally {
      _operation = null;
      operationDone.complete();
      _changed();
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _position.dispose();
    unawaited(_engine.dispose());
    super.dispose();
  }
}
