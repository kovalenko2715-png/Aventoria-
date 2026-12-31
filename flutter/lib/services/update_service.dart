

import 'dart:convert';
import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:permission_handler/permission_handler.dart';

/// In-app updater: checks GitHub Releases and installs newer APKs.
class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const _repo = 'kovalenko2715-png/Aventoria-';

  String? _latestTag;
  String? _apkUrl;
  int _apkSize = 0;
  String? _appVersion;
  String? _minVersion;
  String notifiedTag = '';

  /// Обновление обязательно, если версия релиза ниже version_min.txt.
  bool get updateRequired {
    final mv = _minVersion;
    final av = _appVersion;
    if (mv == null || av == null) return false;
    return _versionValue(mv) > _versionValue(av);
  }

  String get minVersion => _minVersion ?? '';

  bool get hasUpdate => _apkUrl != null;

  String get latestTag => _latestTag ?? '';

  String get releaseUrl => 'https://github.com/$_repo/releases/latest';

  int get apkSize => _apkSize;

  static String normalized(String v) {
    var s = v.trim();
    if (s.startsWith('v')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    return s;
  }

  static int _versionValue(String v) {
    final parts = normalized(v).split('.');
    var value = 0;
    for (var i = 0; i < 3; i++) {
      final p = i < parts.length ? int.tryParse(parts[i]) ?? 0 : 0;
      value = value * 1000 + p;
    }
    return value;
  }

  static bool isNewer(String remote, String local) =>
      _versionValue(remote) > _versionValue(local);

  Future<void> checkForUpdate(String appVersion) async {
    _appVersion = appVersion;
    try {
      final client = HttpClient();
      final req = await client.getUrl(
          Uri.parse('https://api.github.com/repos/$_repo/releases/latest'));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        client.close(force: true);
        return;
      }
      final body = await res.transform(utf8.decoder).join();
      client.close(force: true);
      final tag = jsonDecode(body)['tag_name'] as String?;
      if (tag == null || !isNewer(tag, appVersion)) return;
      final assets = jsonDecode(body)['assets'] as List<dynamic>;
      // Минимально допустимая версия (обязательное обновление).
      for (final a in assets) {
        if ((a['name'] as String? ?? '') == 'version_min.txt') {
          try {
            final client2 = HttpClient();
            final rq2 = await client2.getUrl(
                Uri.parse(a['browser_download_url'] as String));
            final rs2 =
                await rq2.close().timeout(const Duration(seconds: 15));
            if (rs2.statusCode == 200) {
              final txt = await rs2.transform(utf8.decoder).join();
              _minVersion = normalized(txt.trim());
            }
            client2.close(force: true);
          } catch (_) {}
        }
      }
      for (final a in assets) {
        final name = a['name'] as String? ?? '';
        if (name.endsWith('.apk') && name.contains('release')) {
          _apkUrl = a['browser_download_url'] as String?;
          _apkSize = a['size'] as int? ?? 0;
          _latestTag = normalized(tag);
          return;
        }
      }
    } catch (_) {}
  }

  Future<File> downloadApk(
    void Function(int received, int total, int bytesPerSec) onProgress, {
    String savePath = '/tmp/',
  }) async {
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(_apkUrl!));
    final res = await req.close().timeout(const Duration(seconds: 300));
    if (res.statusCode != 200) {
      client.close(force: true);
      throw Exception('Сервер ответил ${res.statusCode}');
    }
    final file = File('${savePath}aventoria-update.apk');
    final sink = file.openWrite();
    var received = 0;
    final total = res.contentLength > 0
        ? res.contentLength
        : (_apkSize > 0 ? _apkSize : 0);
    final sw = Stopwatch()..start();
    var lastReported = 0;
    await for (final chunk in res) {
      received += chunk.length;
      sink.add(chunk);
      if (sw.elapsedMilliseconds >= 500) {
        final bps =
            ((received - lastReported) * 1000) ~/ sw.elapsedMilliseconds;
        lastReported = received;
        sw.reset();
        onProgress(received, total, bps);
      }
    }
    onProgress(received, total, 0);
    await sink.flush();
    sink.close();
    client.close(force: true);
    return file;
  }

  /// Разрешение на установку из неизвестных источников — просим ДО загрузки,
  /// чтобы скачивание не прерывалось посередке.
  Future<bool> requestInstallPermission() async {
    final status = await Permission.requestInstallPackages.request();
    return status.isGranted;
  }

  /// Открывает системный установщик. Возвращает '' при успехе, иначе текст ошибки.
  Future<String> install(File apk) async {
    final res = await OpenFilex.open(apk.path,
        type: 'application/vnd.android.package-archive');
    return res.type == ResultType.done
        ? ''
        : (res.message.isNotEmpty ? res.message : 'Установщик не открылся');
  }
}
