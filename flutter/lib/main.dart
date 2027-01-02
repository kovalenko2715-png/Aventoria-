
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/services.dart'
    show
        DeviceOrientation,
        SystemChrome,
        SystemUiMode,
        SystemNavigator;

import 'screens/auth_screen.dart';
import 'screens/main_screen.dart';
import 'screens/pvp_battle_screen.dart';
import 'services/audio_manager.dart';
import 'services/player_repository.dart';
import 'services/push_notify.dart';
import 'services/pvp_service.dart';
import 'services/resource_service.dart';
import 'services/update_service.dart';
import 'widgets/godot_viewport.dart';

const kGoldColor = Color(0xFFFFD700);
const kRuneBlue = Color(0xFF80CCFF);
const kDarkBackground = Color(0xFF151515);
const kPanelColor = Color(0xFF1E1E1E);

TextScaler gameTextScaler() {
  final v = PlayerRepository
          .instance.data?['settings_ui_font']
          ?.toString() ??
      'medium';
  const scales = {'small': 0.85, 'medium': 1.0, 'large': 1.25};
  return TextScaler.linear(scales[v] ?? 1.0);
}

void _errorScreen(Object error, Object? stack) {
  runApp(Directionality(
    textDirection: TextDirection.ltr,
    child: Material(
      color: const Color(0xFF151515),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Text(
              'ОШИБКА ЗАПУСКА:\n\n$error\n\n$stack',
              style: const TextStyle(color: Colors.redAccent, fontSize: 11),
            ),
          ),
        ),
      ),
    ),
  ));
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
    final n = message.notification;
    if (n != null) {
      await PushNotify.instance.showNow(n.title ?? 'Aventoria', n.body ?? '');
    }
  } catch (_) {}
}

Future<void> main() async {
  return runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    ErrorWidget.builder = (FlutterErrorDetails details) {
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Material(
          color: const Color(0xFF151515),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                child: Text(
                  details.exceptionAsString(),
                  style:
                      const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
            ),
          ),
        ),
      );
    };
    runApp(const AventoriaApp());
  }, _errorScreen);
}

class AventoriaApp extends StatefulWidget {
  const AventoriaApp({super.key});

  @override
  State<AventoriaApp> createState() => _AventoriaAppState();
}

enum _BootStage { boot, resources, error, app }

class _AventoriaAppState extends State<AventoriaApp>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  _BootStage _stage = _BootStage.boot;
  String _error = '';
  String _bootLabel = 'Firebase...';
  int _bootSeconds = 0;
  User? _user;
  StreamSubscription<User?>? _authSub;
  Timer? _poll;
  Timer? _resPoll;
  Timer? _updPoll;
  Timer? _bootTimer;
  bool _checkingUpdate = false;
  StreamSubscription<RemoteMessage>? _msgOpenedSub;
  String? _pendingBattleId;
  String? _pendingChallengeId;

  // Перелив радуги на надписи процента в полноэкранном окне загрузки.
  late final AnimationController _rainbowCtrl = AnimationController(
      vsync: this, duration: const Duration(seconds: 3))
    ..repeat();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _stage == _BootStage.boot) {
        setState(() => _bootSeconds++);
      }
    });
    _bootSteps();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSub?.cancel();
    _poll?.cancel();
    _resPoll?.cancel();
    _updPoll?.cancel();
    _bootTimer?.cancel();
    _msgOpenedSub?.cancel();
    _rainbowCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Вернулись в игру: напоминание о полном HP больше не нужно,
      // реген пересчитается и при неполном HP перепланируется.
      unawaited(PushNotify.instance.cancelHpFull());
      unawaited(PlayerRepository.instance.refreshHp());
      if (_checkingUpdate) {
        _checkUpdateResult();
      }
    }
  }

  /// После закрытия установщика проверяем фактическую версию APK:
  /// если она не изменилась — установка не прошла, и мы об этом скажем.
  Future<void> _checkUpdateResult() async {
    final upd = UpdateService.instance;
    final expected = upd.latestTag;
    if (!_checkingUpdate || expected.isEmpty) return;
    try {
      final info = await PackageInfo.fromPlatform();
      if (!UpdateService.isNewer(expected, info.version)) {
        _checkingUpdate = false;
        unawaited(PushNotify.instance.cancelUpdateReminders());
        await _cleanupStaleUpdateApk();
        return;
      }
    } catch (_) {
      return;
    }
    _checkingUpdate = false;
    if (!mounted) return;
    final ctx = _navKey.currentContext;
    if (ctx == null) return;
    showDialog<void>(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        backgroundColor: const Color(0xFF151515),
        title: const Text('Обновление не установилось',
            style: TextStyle(color: Colors.white, fontSize: 16)),
        content: const Text(
          'Телефон сообщил об установке, но версия игры не изменилась.\n\n'
          'Можно попробовать ещё раз или открыть страницу релиза в браузере и скачать APK там.\n'
          'Если установка не проходит поверх — сначала удали игру, потом установи.',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Позже',
                style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dCtx);
              launchUrl(Uri.parse(upd.releaseUrl),
                  mode: LaunchMode.externalApplication);
            },
            child: const Text('Открыть страницу релиза',
                style: TextStyle(color: kRuneBlue)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dCtx);
              _downloadUpdate();
            },
            child: const Text('Попробовать ещё раз',
                style: TextStyle(
                    color: kGoldColor, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _handlePushTap(RemoteMessage m) {
    final battleId = m.data['battle_id']?.toString() ?? '';
    final challengeId = m.data['challenge_id']?.toString() ?? '';
    if (battleId.isNotEmpty) {
      _pendingBattleId = battleId;
    } else if (challengeId.isNotEmpty) {
      _pendingChallengeId = challengeId;
    } else {
      return;
    }
    unawaited(_openPendingBattle());
  }

  Future<void> _openPendingBattle() async {
    if (_stage != _BootStage.app || _user == null) return; // дождёмся _enterGame
    var battleId = _pendingBattleId;
    final challengeId = _pendingChallengeId;
    if ((battleId == null || battleId.isEmpty) &&
        challengeId != null &&
        challengeId.isNotEmpty) {
      for (var i = 0; i < 10 && battleId == null; i++) {
        final found = await PvpService.instance.findBattleByChallenge(challengeId);
        if (found != null) {
          if (found.value == 'finished') {
            _pendingChallengeId = null;
            return;
          }
          battleId = found.key;
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    _pendingBattleId = null;
    _pendingChallengeId = null;
    if (!mounted || battleId == null || battleId.isEmpty) return;
    final ctx = _navKey.currentContext;
    if (ctx == null) return;
    Navigator.of(ctx, rootNavigator: true).push(MaterialPageRoute(
        builder: (_) => PvpBattleScreen(battleId: battleId!)));
  }

  Future<void> _bootSteps() async {
    // Музыка с самого запуска: Vxod на старте и загрузке, дальше — меню в игре.
    unawaited(AudioManager.instance.startLoginMusic());
    _setLabel('Проверка движка...');
    await Future<void>.delayed(const Duration(seconds: 1));
    try {
      _setLabel('Firebase...');
      await Firebase.initializeApp().timeout(const Duration(seconds: 20));
      // Crashlytics: все падения уходят в Firebase Console.
      FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
      PlatformDispatcher.instance.onError = (e, st) {
        FirebaseCrashlytics.instance.recordError(e, st, fatal: true);
        return true;
      };
      // Подписка строго ПОСЛЕ инициализации Firebase, иначе [core/no-app].
      // Слушатель только маршрутизирует вход/выход. Меню-музыку здесь НЕ
      // запускаем: она стартует в _enterGame (залогинен) или после входа
      // с экрана авторизации — только внутри игры, не на загрузке/входе.
      _authSub = FirebaseAuth.instance.authStateChanges().listen((u) {
        if (!mounted) return;
        if (u != _user) {
          setState(() => _user = u);
        }
      });
      // FCM: фон-обработчик, тап по пушу, показ входящих в foreground.
      FirebaseMessaging.onBackgroundMessage(
          _firebaseMessagingBackgroundHandler);
      _msgOpenedSub =
          FirebaseMessaging.onMessageOpenedApp.listen(_handlePushTap);
      FirebaseMessaging.onMessage.listen((m) {
        // Обновление в foreground покажет игровая плашка — сразу проверяем.
        if (m.data['type']?.toString() == 'update_available') {
          if (mounted) unawaited(_checkUpdates());
          return;
        }
        final n = m.notification;
        if (n != null && mounted) {
          unawaited(
              PushNotify.instance.showNow(n.title ?? 'Aventoria', n.body ?? ''));
        }
      });
      try {
        final initial = await FirebaseMessaging.instance.getInitialMessage();
        if (initial != null) _handlePushTap(initial);
      } catch (_) {}
    } catch (e) {
      if (mounted) {
        setState(() {
          _stage = _BootStage.error;
          _error = 'Firebase: $e';
        });
      }
      return;
    }
    await Future.delayed(const Duration(milliseconds: 100));
    _setLabel('Ресурсы...');
    await ResourceService.instance.loadLocal();
    if (!mounted) return;
    setState(() => _stage = _BootStage.resources);
    await _handleResources();
  }

  Future<void> _enterGame() async {
    _setLabel('Запуск...');
    final alreadyIn = FirebaseAuth.instance.currentUser != null;
    if (alreadyIn) {
      AudioManager.instance.switchToGameMusic();
    } else {
      AudioManager.instance.startLoginMusic();
    }
    if (mounted) {
      setState(() {
        _stage = _BootStage.app;
      });
    }
    _resPoll?.cancel();
    _resPoll = Timer.periodic(
        const Duration(minutes: 15), (_) => _checkResourcesSilent());
    _updPoll = Timer.periodic(
        const Duration(minutes: 15), (_) => _checkUpdates());
    _syncUser();
    _bootTimer?.cancel();
    await _cleanupStaleUpdateApk();
    _checkUpdates();
    unawaited(_openPendingBattle());
  }

  /// Пока играешь — сама проверяет GitHub на новые файлы игры
  /// (картинки предметов из админки и т.п.) и тихо докачивает их.
  Future<void> _checkResourcesSilent() async {
    try {
      await ResourceService.instance.checkRemote();
      if (!ResourceService.instance.hasRemoteUpdate) return;
      await ResourceService.instance.download((_, __, ___) {});
      final ctx = _navKey.currentContext;
      if (ctx != null && mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
            content: Text(
                'Файлы игры обновлены: новые картинки и ресурсы загружены 🎨')));
      }
    } catch (_) {
      // тихо: попробуем в следующий раз
    }
  }

  Future<void> _handleResources() async {
    final ctx = _navKey.currentContext;
    if (ctx == null) {
      await _enterGame();
      return;
    }
    var sizeMb = 0;
    var checked = false;
    while (!checked) {
      try {
        await ResourceService.instance.checkRemote();
        sizeMb = (ResourceService.instance.latestSize / (1024 * 1024)).round();
        checked = true;
      } catch (e) {
        final retry = await showDialog<bool>(
          context: ctx,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF151515),
            title: const Text('Нет связи с сервером',
                style: TextStyle(color: Colors.white, fontSize: 17)),
            content: const Text(
              'Не удалось проверить файлы игры на GitHub.\nПроверь интернет и повтори.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Выход',
                    style: TextStyle(color: Colors.white54)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Повторить',
                    style: TextStyle(
                        color: kGoldColor, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
        if (retry != true) {
          await SystemNavigator.pop();
          exit(0);
        }
      }
    }
    if (!ResourceService.instance.installed) {
      final yes = await showDialog<bool>(
        context: ctx,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF151515),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: kGoldColor.withOpacity(0.6), width: 1.5)),
          title: const Text('Файлы игры не загружены',
              style: TextStyle(color: Colors.white, fontSize: 17)),
          content: Text(
            'Клиент скачает файлы игры с GitHub:\nМузыка и графика — $sizeMb МБ.\n\nСкачать сейчас?',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Нет, выйти',
                  style: TextStyle(color: Colors.white54)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Скачать',
                  style: TextStyle(
                      color: kGoldColor, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) {
        await SystemNavigator.pop();
        exit(0);
      }
    } else if (!ResourceService.instance.hasRemoteUpdate) {
      await _enterGame();
      return;
    } else {
      final yes = await showDialog<bool>(
        context: ctx,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF151515),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: kGoldColor.withOpacity(0.6), width: 1.5)),
          title: const Text('Файлы игры обновились',
              style: TextStyle(color: Colors.white, fontSize: 17)),
          content: Text(
            'На сервере новая версия файлов игры:\n$sizeMb МБ.\n\nОбновить сейчас? Игра сама скачает и распакует.',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Позже',
                  style: TextStyle(color: Colors.white54)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Обновить',
                  style: TextStyle(
                      color: kGoldColor, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (yes != true) {
        await _enterGame();
        return;
      }
    }
    await _downloadResources();
  }

  /// Полноэкранный экран загрузки обновления отдельным маршрутом
  /// с плавным проявлением поверх текущего экрана.
  Future<void> _pushUpdateScreen(WidgetBuilder pageBuilder) {
    final ctx = _navKey.currentContext;
    if (ctx == null) return Future.value();
    return Navigator.of(ctx, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 450),
        reverseTransitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (ctx2, animation, secondaryAnimation) =>
            pageBuilder(ctx2),
        transitionsBuilder: (ctx2, animation, secondaryAnimation, child) =>
            FadeTransition(
          opacity:
              CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    );
  }

  Future<void> _downloadResources() async {
    var received = 0, total = 0, bps = 0;
    StateSetter? dlgSet;
    final ctx = _navKey.currentContext;
    if (ctx == null) return;
    unawaited(AudioManager.instance.startLoginMusic());
    _pushUpdateScreen((_) => PopScope(
          canPop: false,
          child: StatefulBuilder(builder: (ctx2, setDlg) {
            dlgSet = setDlg;
            return _FullscreenDownload(
              label: 'Файлы игры',
              received: received,
              total: total,
              bps: bps,
              rainbow: _rainbowCtrl,
            );
          }),
        ));
    var ok = false;
    while (!ok) {
      try {
        await ResourceService.instance.download((r, t, b) {
          received = r;
          total = t;
          bps = b;
          if (dlgSet != null) dlgSet!(() {});
        });
        ok = true;
      } catch (e) {
        final retryCtx = _navKey.currentContext;
        if (retryCtx == null) return;
        final retry = await showDialog<bool>(
          context: retryCtx,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF151515),
            title: const Text('Ошибка загрузки',
                style: TextStyle(color: Colors.redAccent, fontSize: 16)),
            content: Text('$e',
                style: const TextStyle(
                    color: Colors.white70, fontSize: 12)),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Выход',
                      style: TextStyle(color: Colors.white54))),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Повторить',
                      style: TextStyle(color: kGoldColor))),
            ],
          ),
        );
        if (retry != true) {
          await SystemNavigator.pop();
          exit(0);
        }
      }
    }
    final doneCtx = _navKey.currentContext;
    if (doneCtx != null && Navigator.of(doneCtx, rootNavigator: true).canPop()) {
      Navigator.of(doneCtx, rootNavigator: true).pop();
    }
    await _enterGame();
  }

  String _modSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb.toStringAsFixed(1);
  }

  String _modSpeed(int bps) {
    if (bps <= 0) return '';
    final mbps = bps / (1024 * 1024);
    if (mbps >= 1) return '~${mbps.toStringAsFixed(1)} МБ/с';
    return '~${(bps / 1024).toStringAsFixed(0)} КБ/с';
  }

  Future<void> _checkUpdates() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    try {
      final ctx = _navKey.currentContext;
      if (ctx == null || !mounted) return;
      final info = await PackageInfo.fromPlatform();
      await UpdateService.instance.checkForUpdate(info.version);
      final upd = UpdateService.instance;
      if (!mounted) return;
      if (!upd.hasUpdate) {
        unawaited(PushNotify.instance.cancelUpdateReminders());
        return;
      }
      // Клиент только что узнал об обновлении — сразу оповещаем:
      // push на телефон сейчас + напоминание на завтра, если отложит.
      if (upd.notifiedTag != upd.latestTag) {
        upd.notifiedTag = upd.latestTag;
        unawaited(PushNotify.instance.showUpdateAvailable(upd.latestTag));
        unawaited(
            PushNotify.instance.scheduleUpdateReminder(upd.latestTag));
        // Напоминание на завтра не ставим: серверный планировщик сам
        // оповестит о новой версии сразу при релизе (см. functions).
      }
      final tag = upd.latestTag;
      final sizeMb = _modSize(upd.apkSize);
      final required = upd.updateRequired;
      if (!mounted) return;
      var liveCtx = _navKey.currentContext;
      if (liveCtx == null) return;
      // В игре и обновление необязательное — ненавязчивый баннер.
      if (!required && _stage == _BootStage.app) {
        ScaffoldMessenger.of(liveCtx).hideCurrentMaterialBanner();
        ScaffoldMessenger.of(liveCtx).showMaterialBanner(MaterialBanner(
          backgroundColor: const Color(0xFF2A2210),
          leading: const Icon(Icons.system_update, color: kGoldColor),
          content: Text(
              '🎉 Доступна обнова $tag ($sizeMb МБ) — обновись, чтобы продолжить',
              style: const TextStyle(color: Colors.white, fontSize: 13)),
          actions: [
            TextButton(
              onPressed: () {
                ScaffoldMessenger.of(liveCtx).hideCurrentMaterialBanner();
                _downloadUpdate();
              },
              child: const Text('Обновить',
                  style: TextStyle(
                      color: kGoldColor, fontWeight: FontWeight.bold)),
            ),
            TextButton(
              onPressed: () =>
                  ScaffoldMessenger.of(liveCtx).hideCurrentMaterialBanner(),
              child: const Text('Скрыть',
                  style: TextStyle(color: Colors.white54))),
          ],
        ));
        return;
      }
      final install = await showDialog<bool>(
        context: liveCtx,
        barrierDismissible: !required,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF151515),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: kGoldColor.withOpacity(0.6), width: 1.5)),
          title: Row(
            children: [
              const Icon(Icons.system_update,
                  color: kGoldColor, size: 22),
              const SizedBox(width: 8),
              Text('Обновление $tag',
                  style: const TextStyle(
                      color: Colors.white, fontSize: 17)),
            ],
          ),
          content: Text(
            required
                ? 'ВЫШЛА НОВАЯ ВЕРСИЯ $tag — ОБЯЗАТЕЛЬНОЕ ОБНОВЛЕНИЕ.\nВес: $sizeMb МБ.\n\nИграть на старой версии нельзя: сервер изменился. Скачаем с GitHub и установим поверх — ресурсы сохранятся.\n\nЕсли Android напишет «опасно» — жми «Всё равно установить», это норма для игр вне Google Play.'
                : 'Доступна новая версия игры.\nВес: $sizeMb МБ.\n\nСкачаем с GitHub и установим поверх — ресурсы сохранятся.\n\nЕсли Android напишет «опасно» — жми «Всё равно установить», это норма для игр вне Google Play.',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: required
                  ? () {
                      Navigator.pop(ctx, false);
                      SystemNavigator.pop();
                    }
                  : () => Navigator.pop(ctx, false),
              child: Text(required ? 'Выйти' : 'Позже',
                  style: TextStyle(color: Colors.white54)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Обновить',
                  style: TextStyle(
                      color: kGoldColor,
                      fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (install == true && mounted) _downloadUpdate();
    } catch (_) {}
  }

  Future<void> _downloadUpdate() async {
    final upd = UpdateService.instance;
    var liveCtx = _navKey.currentContext;
    if (liveCtx == null) return;
    final granted = await upd.requestInstallPermission();
    if (!granted) {
      final denCtx = _navKey.currentContext;
      if (denCtx == null) return;
      showDialog<void>(
        context: denCtx,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF151515),
          title: const Text('Нужно разрешение',
              style: TextStyle(color: Colors.white, fontSize: 16)),
          content: const Text(
            'Разреши установку из этого приложения в настройках Android, потом попробуй обновление ещё раз.',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK',
                    style: TextStyle(color: kGoldColor))),
          ],
        ),
      );
      return;
    }
    final dir = await getTemporaryDirectory();
    final apkFile = File('${dir.path}/aventoria-update.apk');
    final marker = File('${dir.path}/aventoria-update.done');
    final alreadyDownloaded = apkFile.existsSync() &&
        marker.existsSync() &&
        marker.readAsStringSync().trim() == upd.latestTag;
    if (!alreadyDownloaded) {
      var received = 0, total = 0, bps = 0;
      StateSetter? dlgSet;
      final dCtx = _navKey.currentContext;
      if (dCtx == null) return;
      await AudioManager.instance.startLoginMusic();
      _pushUpdateScreen((_) => PopScope(
            canPop: false,
            child: StatefulBuilder(builder: (ctx2, setDlg) {
              dlgSet = setDlg;
              return _FullscreenDownload(
                label: upd.latestTag.isEmpty
                    ? 'Обновление игры'
                    : 'Обновление игры ${upd.latestTag}',
                received: received,
                total: total,
                bps: bps,
                rainbow: _rainbowCtrl,
              );
            }),
          ));
      try {
        await upd.downloadApk((r, t, b) {
          received = r;
          total = t;
          bps = b;
          if (dlgSet != null) dlgSet!(() {});
        }, savePath: '${dir.path}/');
        await marker.writeAsString(upd.latestTag);
      } catch (e) {
        final errCtx = _navKey.currentContext;
        if (errCtx != null &&
            Navigator.of(errCtx, rootNavigator: true).canPop()) {
          Navigator.of(errCtx, rootNavigator: true).pop();
        }
        final failCtx = _navKey.currentContext;
        if (failCtx != null) {
          final retry = await showDialog<bool>(
            context: failCtx,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF151515),
              title: const Text('Ошибка обновления',
                  style: TextStyle(color: Colors.redAccent, fontSize: 16)),
              content: Text('$e\n\nСкачивание оборвалось — при повторе файл скачается заново. Можно повторить сейчас или позже: при следующем запуске игра снова предложит обновление.',
                  style: const TextStyle(
                      color: Colors.white70, fontSize: 12)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Позже',
                        style: TextStyle(color: Colors.white54))),
                TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      launchUrl(Uri.parse(upd.releaseUrl),
                          mode: LaunchMode.externalApplication);
                    },
                    child: const Text('Страница релиза',
                        style: TextStyle(color: Colors.white70))),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Попробовать ещё раз',
                        style: TextStyle(
                            color: kGoldColor,
                            fontWeight: FontWeight.bold))),
              ],
            ),
          );
          if (retry == true) {
            await Future<void>.delayed(const Duration(milliseconds: 400));
            await _downloadUpdate();
          }
        }
        return;
      }
    }
    final doneCtx = _navKey.currentContext;
    if (doneCtx != null &&
        Navigator.of(doneCtx, rootNavigator: true).canPop()) {
      Navigator.of(doneCtx, rootNavigator: true).pop();
    }
    if (FirebaseAuth.instance.currentUser != null) {
      unawaited(AudioManager.instance.switchToGameMusic());
    }
    final installError = await upd.install(apkFile);
    if (installError.isNotEmpty) {
      final errCtx = _navKey.currentContext;
      if (errCtx == null || !mounted) return;
      showDialog<void>(
        context: errCtx,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF151515),
          title: const Text('Установщик не открылся',
              style: TextStyle(color: Colors.redAccent, fontSize: 16)),
          content: Text('Попробуй скачать APK со страницы релиза в браузере.\n\n$installError',
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
          actions: [
            TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  launchUrl(Uri.parse(upd.releaseUrl),
                      mode: LaunchMode.externalApplication);
                },
                child: const Text('Открыть страницу релиза',
                    style: TextStyle(color: kGoldColor))),
          ],
        ),
      );
      return;
    }
    _checkingUpdate = true;
    Timer(const Duration(seconds: 5), () {
      if (mounted && _checkingUpdate) _checkUpdateResult();
    });
  }

  /// Скачанный ранее APK после установки больше не нужен — подчищаем.
  Future<void> _cleanupStaleUpdateApk() async {
    try {
      final dir = await getTemporaryDirectory();
      final marker = File('${dir.path}/aventoria-update.done');
      if (marker.existsSync()) {
        marker.deleteSync();
        final apk = File('${dir.path}/aventoria-update.apk');
        if (apk.existsSync()) apk.deleteSync();
      }
    } catch (_) {}
  }

  void _setLabel(String label) {
    if (mounted) setState(() => _bootLabel = label);
  }

  void _syncUser() {
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      return;
    }
    if (!mounted) return;
    if (user != _user || _stage != _BootStage.app) {
      setState(() {
        _user = user;
        _stage = _BootStage.app;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Aventoria',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navKey,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kDarkBackground,
        colorScheme: ColorScheme.fromSeed(
          seedColor: kGoldColor,
          brightness: Brightness.dark,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: kPanelColor,
          foregroundColor: Colors.white,
        ),
      ),
      builder: (context, child) => ListenableBuilder(
        listenable: PlayerRepository.instance,
        builder: (context, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: gameTextScaler()),
          child: GodotViewport(child: child!),
        ),
      ),
      home: switch (_stage) {
        _BootStage.boot =>
            _BootScreen(label: _bootLabel, seconds: _bootSeconds),
        _BootStage.resources => const _ResourceGate(),
        _BootStage.error => _BootError(error: _error),
        _BootStage.app => _user != null
            ? const MainScreen()
            : const AuthScreen(),
      },
    );
  }
}

/// Полноэкранное окно загрузки обновления (APK и файлы игры): закольцованное
/// видео на весь экран, внизу полоса в стиле игры слева направо, слева над
/// полосой — что качается, справа — скорость и объём, на полосе —
/// процент с радужным переливом (переливается только надпись).
/// Видео без звука (в файле нет дорожки, в коде ещё и volume 0 — своя музыка
/// играет через AudioManager). Пока видео грузится или при ошибке — логотип.
class _FullscreenDownload extends StatefulWidget {
  const _FullscreenDownload({
    required this.label,
    required this.received,
    required this.total,
    required this.bps,
    required this.rainbow,
  });

  final String label;
  final int received;
  final int total;
  final int bps;
  final Animation<double> rainbow;

  @override
  State<_FullscreenDownload> createState() => _FullscreenDownloadState();
}

class _FullscreenDownloadState extends State<_FullscreenDownload> {
  VideoPlayerController? _ctrl;
  bool _videoShown = false;

  @override
  void initState() {
    super.initState();
    final ctrl = VideoPlayerController.asset('assets/video/update_bg.mp4');
    _ctrl = ctrl;
    ctrl.initialize().then((_) {
      if (!mounted) return;
      ctrl.setLooping(true);
      ctrl.setVolume(0); // звука нет: поверх играет музыка игры
      ctrl.play();
      _videoShown = true;
      setState(() {});
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  String _mb(int v) => (v / (1024 * 1024)).toStringAsFixed(1);

  String get _speed {
    final bps = widget.bps;
    if (bps <= 0) return '';
    final mb = bps / (1024 * 1024);
    return mb >= 1
        ? '~${mb.toStringAsFixed(1)} МБ/с'
        : '~${(bps / 1024).round()} КБ/с';
  }

  @override
  Widget build(BuildContext context) {
    final pct =
        widget.total > 0 ? (widget.received / widget.total).clamp(0.0, 1.0) : 0.0;
    final percentText = '${(pct * 100).round()}/100';
    final rightText = [
      if (_speed.isNotEmpty) _speed,
      '${_mb(widget.received)} из ${_mb(widget.total)} МБ',
    ].join(' • ');
    final ctrl = _ctrl;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset('assets/logo.png', fit: BoxFit.cover),
        if (ctrl != null && ctrl.value.isInitialized)
          AnimatedOpacity(
            opacity: _videoShown ? 1 : 0,
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOut,
            child: SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: ctrl.value.size.width,
                  height: ctrl.value.size.height,
                  child: VideoPlayer(ctrl),
                ),
              ),
            ),
          ),
        Container(color: Colors.black.withOpacity(0.45)),
        Positioned(
          left: 24,
          right: 24,
          bottom: 36,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(widget.label,
                      style: const TextStyle(
                          color: kGoldColor,
                          fontSize: 13,
                          fontWeight: FontWeight.bold)),
                  Text(rightText,
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                height: 28,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: const Color(0xFF221D18),
                  border: Border.all(
                      color: kGoldColor.withOpacity(0.6), width: 2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: pct,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFFD700), Color(0xFFFFAB00)],
                          ),
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                    ),
                    Center(
                      child: AnimatedBuilder(
                        animation: widget.rainbow,
                        builder: (ctx, _) {
                          final t = widget.rainbow.value;
                          return ShaderMask(
                            blendMode: BlendMode.srcIn,
                            shaderCallback: (rect) => const LinearGradient(
                              colors: [
                                Color(0xFFFF5252),
                                Color(0xFFFF9800),
                                Color(0xFFFFEB3B),
                                Color(0xFF69F0AE),
                                Color(0xFF40C4FF),
                                Color(0xFFB388FF),
                                Color(0xFFFF5252),
                              ],
                              tileMode: TileMode.repeated,
                            ).createShader(Rect.fromLTWH(
                                -rect.width * t, 0, rect.width * 2, rect.height)),
                            child: Text(
                              percentText,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                shadows: [
                                  Shadow(
                                      color: Colors.black87,
                                      blurRadius: 4,
                                      offset: Offset(1, 1)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BootScreen extends StatelessWidget {
  const _BootScreen({required this.label, required this.seconds});

  final String label;
  final int seconds;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: Center(
              child: Image.asset('assets/logo.png', fit: BoxFit.contain),
            ),
          ),
          Text('Загрузка: $label ($seconds с)',
              style: const TextStyle(color: Colors.white70, fontSize: 13)),
          const Padding(
            padding: EdgeInsets.only(bottom: 40),
            child: CircularProgressIndicator(),
          ),
        ],
      ),
    );
  }
}

class _ResourceGate extends StatelessWidget {
  const _ResourceGate();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/logo.png', fit: BoxFit.cover),
          Container(color: Colors.black.withOpacity(0.45)),
          Center(
            child: Text('Загрузка файлов игры...',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    backgroundColor: Colors.black54)),
          ),
        ],
      ),
    );
  }
}

class _BootError extends StatelessWidget {
  const _BootError({required this.error});

  final String error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Text('ОШИБКА FIREBASE:\n\n$error',
                style: const TextStyle(
                    color: Colors.redAccent, fontSize: 12)),
          ),
        ),
      ),
    );
  }
}

