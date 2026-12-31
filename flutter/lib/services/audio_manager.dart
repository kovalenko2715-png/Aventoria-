import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';

import 'resource_service.dart';

class AudioManager {
  AudioManager._();
  static final AudioManager instance = AudioManager._();

  static const List<String> _menuTracks = [
    'audio/menu2.mp3',
    'audio/menu3.mp3',
    'audio/menu.mp3',
  ];

  /// Боевая музыка: трек из пачки ресурсов, луп на весь бой.
  static const String _battleTrack = 'audio/battle_1.mp3';
  int _prevTrackIndex = 0;

  final AudioPlayer _player = AudioPlayer();
  int _trackIndex = 0;
  bool _menuStarted = false;
  bool _loginStarted = false;
  int _failStreak = 0;
  bool _enabled = true;
  double _volume = 1.0;
  StreamSubscription<void>? _completeSub;

  bool get isMusicEnabled => _enabled;
  double get musicVolume => _volume;

  Source _resolve(String asset) {
    final path = ResourceService.instance.filePath(asset);
    return path != null ? DeviceFileSource(path) : AssetSource(asset);
  }

  Future<void> startLoginMusic() async {
    // Музыка экрана входа (vxod.mp3) — только на входе и на стартовой
    // загрузке, в лупе. Меню-музыка здесь не играет: она только внутри
    // игры, в главном меню (см. switchToGameMusic из _enterGame).
    if (_loginStarted) return;
    _menuStarted = false;
    await _completeSub?.cancel();
    _completeSub = null;
    try {
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player
          .play(_resolve('audio/vxod.mp3'))
          .timeout(const Duration(seconds: 5));
      _loginStarted = true;
    } catch (_) {}
  }

  Future<void> switchToGameMusic() async {
    if (_menuStarted) return; // уже играет — не перезапускаем трек заново
    _loginStarted = false;
    await _completeSub?.cancel();
    _completeSub = _player.onPlayerComplete.listen((_) => _playNextMenuTrack());
    // Старт с случайного трека: порядок не очередь, а рандом.
    _trackIndex = Random().nextInt(_menuTracks.length);
    await _playCurrentMenuTrack();
  }

  /// Музыка боя (зацикливается). Запуск — на входе в бой.
  Future<void> startBattleMusic() async {
    try {
      _prevTrackIndex = _trackIndex;
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player
          .play(_resolve(_battleTrack))
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  /// Выход из боя: возвращаемся к обычному списку треков меню.
  Future<void> stopBattleMusic() async {
    try {
      await _player.stop();
    } catch (_) {}
    if (_enabled && _volume > 0) {
      _trackIndex = _prevTrackIndex;
      await _playCurrentMenuTrack();
    }
  }

  Future<void> _playCurrentMenuTrack() async {
    try {
      // Без loop-режима: по окончании трека слушатель выберет следующий
      // случайный (очередь не используем). Боевая музыка настраивает
      // loop отдельно и здесь не затрагивается.
      await _player.setReleaseMode(ReleaseMode.release);
      await _player
          .play(_resolve(_menuTracks[_trackIndex]))
          .timeout(const Duration(seconds: 5));
      _failStreak = 0;
      _menuStarted = true;
      _loginStarted = false;
    } catch (_) {
      // Файлов ещё нет (свежая установка, ресурсы не скачаны): пробуем
      // остальные треки по разу, потом сдаёмся — следующий switchToGameMusic
      // после загрузки ресурсов попробует снова.
      _failStreak++;
      if (_failStreak < _menuTracks.length) {
        _playNextMenuTrack();
      } else {
        _failStreak = 0;
        _menuStarted = false;
      }
    }
  }

  void _playNextMenuTrack() {
    // Следующий трек — случайный, но не тот же самый подряд.
    var next = Random().nextInt(_menuTracks.length);
    if (_menuTracks.length > 1) {
      while (next == _trackIndex) {
        next = Random().nextInt(_menuTracks.length);
      }
    }
    _trackIndex = next;
    _playCurrentMenuTrack();
  }

  /// Разовый звуковой эффект (не мешает музыке — отдельный плеер).
  final AudioPlayer _sfxPlayer = AudioPlayer();

  Future<void> playSfx(String asset, {double volume = 1.0}) async {
    try {
      await _sfxPlayer.stop();
      await _sfxPlayer.play(_resolve(asset), volume: volume);
    } catch (_) {}
  }

  Future<void> setMusicEnabled(bool enabled) async {
    _enabled = enabled;
    await _player.setVolume(enabled ? _volume : 0.0);
  }

  Future<void> setMusicVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    if (_enabled) await _player.setVolume(_volume);
  }
}
