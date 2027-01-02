import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/game_data.dart';
import 'event_service.dart';
import 'world_boss_service.dart';

/// Локальные push-уведомления: окна мировых боссов (предупреждение + старт),
/// ивенты x2, ежедневка, полное восстановление HP, обновление игры.
/// Планируются при каждом входе в хаб; у каждого семейства свой диапазон id,
/// чтобы одно не сносило другое (раньше общий cancelAll сносил ежедневку).
class PushNotify {
  /// Идентификатор уведомления-напоминания о ежедневке.
  static const int dailyReminderId = 777;
  static const int hpFullId = 778;
  static const int updateReminderId = 779;
  static const int updateAvailableId = 780;
  static const int _bossIdBase = 100;
  static const int _eventBossIdBase = 200;
  static const int _eventIdBase = 1000;
  PushNotify._();
  static final PushNotify instance = PushNotify._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _inited = false;

  Future<void> init() async {
    if (_inited) return;
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(
          const InitializationSettings(android: android));
      final impl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      // Android 13+ спрашивает разрешение; на старых — просто ок.
      await impl?.requestNotificationsPermission();
      // Точные алармы: один раз просим доступ (открывает системный экран),
      // дальше не дёргаем. Без него _zoned упадёт в inexact-фолбэк.
      try {
        final canExact =
            await impl?.canScheduleExactNotifications() ?? true;
        if (!canExact) {
          final docs = await getApplicationDocumentsDirectory();
          final marker = File('${docs.path}/exact_alarm_asked.txt');
          if (!await marker.exists()) {
            await marker.writeAsString('1');
            await impl?.requestExactAlarmsPermission();
          }
        }
      } catch (_) {}
      // Канал создаётся плагином автоматически по AndroidNotificationDetails,
      // отдельный createChannel в 17.x не нужен.
      _inited = true;
    } catch (_) {
      _inited = false;
    }
  }

  /// Показывает уведомление сразу (foreground-сообщения FCM и фон-обработчик).
  Future<void> showNow(String title, String body) async {
    await init();
    if (!_inited) return;
    try {
      await _plugin.show(
        790,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'pvp',
            'PvP',
            channelDescription: 'Вызовы и бои арены',
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
      );
    } catch (_) {}
  }

  /// Плановые пуши теперь серверные (Cloud Functions по расписанию,
  /// см. functions/index.js): здесь только инициализация и разрешения
  /// при входе в хаб. Локальные scheduled-функции ниже оставлены как
  /// резерв/для foreground-показа, но из scheduleAll не вызываются.
  /// Все семейства последовательно: ежедневка -> боссы -> событийные
  /// боссы -> ивенты. Ежедневка первой — она одна и самая скорая.
  /// (Серверный планировщик в functions/index.js на Spark не деплоится,
  /// поэтому плановые пуши снова локальные; сервер — только PvP-триггеры
  /// Плановые пуши теперь серверные (GitHub Actions cron + FCM, см.
  /// scripts/cron-push.js): здесь только инициализация и разрешения
  /// при входе в хаб. Локальные scheduled-методы ниже оставлены как
  /// резерв/для foreground-показа, но из scheduleAll не вызываются.
  Future<void> scheduleAll() async {
    await init();
    // Снимаем оставшиеся локальные расписания прошлых версий,
    // чтобы не дублировать серверные пуши.
    try {
      for (var id = _bossIdBase; id < _bossIdBase + 40; id++) {
        await _plugin.cancel(id);
      }
      for (var id = _eventBossIdBase; id < _eventBossIdBase + 20; id++) {
        await _plugin.cancel(id);
      }
      for (var id = _eventIdBase; id < _eventIdBase + 20; id++) {
        await _plugin.cancel(id);
      }
      await _plugin.cancel(dailyReminderId);
      await _plugin.cancel(hpFullId);
    } catch (_) {}
  }

  /// zonedSchedule с точным алармом; если точные запрещены системой —
  /// падаем в inexact, чтобы уведомления не терялись совсем.
  Future<void> _zoned(int id, String title, String body, int atMs,
      NotificationDetails details) async {
    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        _tz(atMs),
        details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    } on PlatformException {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        _tz(atMs),
        details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  }

  /// Событийные боссы по своим датам из bossesEvent: предупреждение
  /// за 5 минут и старт окна. Подземелья всегда открыты — без пушей.
  Future<void> scheduleEventBossWindows() async {
    await init();
    if (!_inited) return;
    try {
      for (var id = _eventBossIdBase; id < _eventBossIdBase + 20; id++) {
        await _plugin.cancel(id);
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'boss_awaken',
          'Мировые боссы',
          channelDescription: 'Пробуждение мировых боссов',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          sound: RawResourceAndroidNotificationSound('boss_alert'),
          styleInformation: BigPictureStyleInformation(
            DrawableResourceAndroidBitmap('boss_push_banner'),
            largeIcon: DrawableResourceAndroidBitmap('boss_push_banner'),
          ),
        ),
      );
      var idx = 0;
      for (final e in bossesEvent.entries) {
        final def = e.value as Map<String, dynamic>;
        final window = _nextEventBossWindow(def, nowMs);
        if (window == null) continue;
        final icon = def['icon']?.toString() ?? '👹';
        final name = def['name']?.toString() ?? 'Событийный босс';
        final loc = def['location_name']?.toString() ?? '';
        final locPart = loc.isEmpty ? '' : ' ($loc)';
        final baseId = _eventBossIdBase + idx * 2;
        idx++;
        final warnAt = window.$1 - 5 * 60 * 1000;
        if (warnAt > nowMs) {
          await _zoned(baseId, '$icon Событийный босс скоро!',
              '$name появится через 5 минут$locPart. Готовься!',
              warnAt, details);
        }
        if (window.$1 > nowMs) {
          await _zoned(baseId + 1, '$icon Событийный босс: $name!',
              '$name уже здесь$locPart. В бой!', window.$1, details);
        }
      }
    } catch (_) {}
  }

  /// Ближайшее окно событийного босса по его датам (start_month/day —
  /// end_month/day, год может пересекаться, как у ледяного великана).
  (int, int)? _nextEventBossWindow(Map<String, dynamic> def, int nowMs) {
    final sm = (def['start_month'] as num?)?.toInt() ?? 0;
    final sd = (def['start_day'] as num?)?.toInt() ?? 1;
    final em = (def['end_month'] as num?)?.toInt() ?? 0;
    final ed = (def['end_day'] as num?)?.toInt() ?? 1;
    if (sm <= 0 || em <= 0) return null;
    final thisYear = DateTime.now().year;
    for (var add = 0; add < 2; add++) {
      final y = thisYear + add;
      final start = DateTime(y, sm, sd);
      var end = DateTime(y, em, ed, 23, 59, 59);
      if (end.isBefore(start)) end = DateTime(y + 1, em, ed, 23, 59, 59);
      if (end.millisecondsSinceEpoch > nowMs) {
        return (start.millisecondsSinceEpoch, end.millisecondsSinceEpoch);
      }
    }
    return null;
  }

  /// Планируем ближайшие N окон каждого мирового босса: предупреждение
  /// за 5 минут и старт окна. Отменяем только боссовые id (100..199).
  Future<void> scheduleBossWindows({int windowsAhead = 2}) async {
    await init();
    if (!_inited) return;
    try {
      for (var id = _bossIdBase; id < _bossIdBase + 40; id++) {
        await _plugin.cancel(id);
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'boss_awaken',
          'Мировые боссы',
          channelDescription: 'Пробуждение мировых боссов',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          sound: RawResourceAndroidNotificationSound('boss_alert'),
          styleInformation: BigPictureStyleInformation(
            DrawableResourceAndroidBitmap('boss_push_banner'),
            largeIcon: DrawableResourceAndroidBitmap('boss_push_banner'),
          ),
        ),
      );
      var bossIdx = 0;
      for (final id in WorldBossService.scheduleDefaults.keys) {
        bossIdx++;
        final def = WorldBossService.instance.bossDef(id);
        if (def == null) continue;
        final name = def['name']?.toString() ?? 'Мировой босс';
        final loc = def['location_name']?.toString() ?? '';
        final locPart = loc.isEmpty ? '' : ' ($loc)';
        final sched = WorldBossService.scheduleDefaults[id]!;
        final first = WorldBossService.instance.currentWindow(id, now: now);
        final durationMs = sched[1] * 60000;
        for (var w = 0; w < windowsAhead; w++) {
          final start = first.$1 + w * sched[0] * 60000;
          final end = start + durationMs;
          if (start <= now || end <= now) continue;
          final baseId = _bossIdBase + bossIdx * 10 + w * 2;
          final warnAt = start - 5 * 60 * 1000;
          if (warnAt > now) {
            await _zoned(baseId, '⚔️ Мировой босс скоро!',
                '$name пробудится через 5 минут$locPart. Готовься!',
                warnAt, details);
          }
          await _zoned(baseId + 1, '🔥 Босс пробуждается!',
              '$name вышел на охоту$locPart. Успей вступить!',
              start, details);
        }
      }
    } catch (_) {}
  }

  /// Ближайшие старты x2-ивентов: предупреждение за 10 минут и сам старт.
  /// Отменяем только свои id (1000..1099).
  Future<void> scheduleEventWindows() async {
    await init();
    if (!_inited) return;
    try {
      for (var id = _eventIdBase; id < _eventIdBase + 20; id++) {
        await _plugin.cancel(id);
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'events',
          'События',
          channelDescription: 'Ивенты x2 и сезонные события',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      );
      final upcoming = EventService.instance.upcomingWindows(1);
      var order = 0;
      for (final w in upcoming) {
        final def = EventService.eventDefs[w.id];
        if (def == null) continue;
        final emoji = def['emoji']?.toString() ?? '✨';
        final name = def['name']?.toString() ?? w.id;
        final desc = def['desc']?.toString() ?? '';
        final baseId = _eventIdBase + order * 2;
        order++;
        final warnAt = w.startMs - 10 * 60 * 1000;
        if (warnAt > nowMs) {
          await _zoned(baseId, '$emoji Скоро: $name',
              'Через 10 минут: $desc', warnAt, details);
        }
        if (w.startMs > nowMs) {
          await _zoned(baseId + 1, '$emoji $name началось!', desc,
              w.startMs, details);
        }
      }
    } catch (_) {}
  }

  /// Напоминание о ежедневной награде: завтра в 12:00 по местному времени.
  Future<void> scheduleDailyRewardReminder() async {
    await init();
    if (!_inited) return;
    try {
      final now = DateTime.now();
      var target = DateTime(now.year, now.month, now.day, 12);
      if (!target.isAfter(now)) target = target.add(const Duration(days: 1));
      await _plugin.cancel(dailyReminderId);
      await _zoned(
        dailyReminderId,
        '🎁 Ежедневная награда ждёт!',
        'Заходи в Aventoria — забери золото и руны за сегодня!',
        target.millisecondsSinceEpoch,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'daily_reward',
            'Ежедневная награда',
            channelDescription: 'Напоминания о ежедневной награде',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
      );
    } catch (_) {}
  }

  /// Напоминание «HP восстановлено полностью» на момент полного регена.
  /// atMs == null или уже наступил — только отмена.
  Future<void> scheduleHpFull(int? atMs) async {
    await init();
    try {
      await _plugin.cancel(hpFullId);
      if (!_inited || atMs == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (atMs <= now) return;
      await _zoned(
        hpFullId,
        '❤️ HP восстановлено полностью',
        'Здоровье в норме — можно снова в бой!',
        atMs,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'hp_recovered',
            'Восстановление HP',
            channelDescription: 'Когда здоровье восстановилось полностью',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
      );
    } catch (_) {}
  }

  Future<void> cancelHpFull() async {
    try {
      await _plugin.cancel(hpFullId);
    } catch (_) {}
  }

  NotificationDetails get _updateDetails => const NotificationDetails(
        android: AndroidNotificationDetails(
          'updates',
          'Обновления игры',
          channelDescription: 'Вышло обновление игры',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      );

  /// Сразу показывает уведомление о найденном обновлении — в тот момент,
  /// когда клиент узнал о новой версии.
  Future<void> showUpdateAvailable(String tag) async {
    await init();
    if (!_inited) return;
    try {
      await _plugin.show(
        updateAvailableId,
        '🔄 Вышло обновление игры',
        'Версия $tag — пожалуйста, обновитесь',
        _updateDetails,
      );
    } catch (_) {}
  }

  /// Напоминание на завтра в 12:00, если обновление отложили.
  Future<void> scheduleUpdateReminder(String tag) async {
    await init();
    if (!_inited) return;
    try {
      final now = DateTime.now();
      var target = DateTime(now.year, now.month, now.day, 12);
      if (!target.isAfter(now)) target = target.add(const Duration(days: 1));
      await _zoned(
        updateReminderId,
        '🔄 Вышло обновление игры',
        'Версия $tag — пожалуйста, обновитесь при входе в игру',
        target.millisecondsSinceEpoch,
        _updateDetails,
      );
    } catch (_) {}
  }

  Future<void> cancelUpdateReminders() async {
    try {
      await _plugin.cancel(updateAvailableId);
      await _plugin.cancel(updateReminderId);
    } catch (_) {}
  }

  tz.TZDateTime _tz(int ms) {
    tzdata.initializeTimeZones();
    return tz.TZDateTime.from(
        DateTime.fromMillisecondsSinceEpoch(ms), tz.local);
  }
}
