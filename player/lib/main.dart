import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import 'android_playback.dart';
import 'library_source.dart';
import 'playback.dart';
import 'player_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    JustAudioMediaKit.ensureInitialized(windows: true, linux: false);
  }
  final androidPlayback = Platform.isAndroid
      ? Playback(LocalAudioEngine())
      : null;
  runApp(
    DenisMusicApp(
      openLibrary: selectLibrary,
      restoreLibrary: restoreLibrary,
      createEngine: LocalAudioEngine.new,
      androidPlayer: Platform.isAndroid,
      sharedPlayback: androidPlayback,
    ),
  );
  if (androidPlayback != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startMediaSession(androidPlayback));
    });
  }
}

Future<void> _startMediaSession(Playback playback) async {
  try {
    await AudioService.init(
      builder: () => AndroidPlayback(playback),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.denismusic.playback',
        androidNotificationChannelName: 'Воспроизведение музыки',
        androidNotificationIcon: 'drawable/ic_music_notification',
        androidStopForegroundOnPause: false,
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
  } on Exception catch (error, stack) {
    debugPrint(
      'Не удалось запустить системное управление воспроизведением: $error\n$stack',
    );
  }
}
