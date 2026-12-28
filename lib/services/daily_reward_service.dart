import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'player_repository.dart';

/// Ежедневная награда: цикл 7 дней (награды растут), серия входов.
/// Календарь показываем на месяц, механика — циклическая.
/// Хранится в документе игрока: daily_streak, daily_last_day, daily_total.
/// Без транзакций: обычное чтение -> проверка -> запись
/// (транзакции падали failed-precondition).
class DailyRewardService {
  DailyRewardService._();
  static final DailyRewardService instance = DailyRewardService._();

  /// Награды за 1..7 день цикла.
  static const List<Map<String, int>> rewards = [
    {'gold': 200, 'rune': 0},
    {'gold': 300, 'rune': 0},
    {'gold': 400, 'rune': 1},
    {'gold': 500, 'rune': 1},
    {'gold': 700, 'rune': 1},
    {'gold': 900, 'rune': 2},
    {'gold': 1500, 'rune': 3},
  ];

  /// Особый день цикла: подарок.
  static const int chestCycleDay = 7;

  static int dayNumberOf(DateTime now) {
    final day = DateTime(now.year, now.month, now.day);
    return day.millisecondsSinceEpoch ~/ 86400000;
  }

  static int _dayNumber() => dayNumberOf(DateTime.now());

  /// Серверное время Firestore (защита от перевода часов на устройстве).
  static Future<DateTime> _serverNow() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return DateTime.now();
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    try {
      await ref.update({'_srv_ping': FieldValue.serverTimestamp()});
      final snap = await ref.get();
      final ts = snap.data()?['_srv_ping'];
      if (ts is Timestamp) return ts.toDate();
    } catch (_) {}
    return DateTime.now();
  }

  /// Серия игрока с учётом «сегодня/вчера».
  static int streakOf(Map<String, dynamic>? data) {
    final last = (data?['daily_last_day'] as num?)?.toInt() ?? -100;
    final cur = ((data?['daily_streak'] as num?)?.toInt() ?? 0);
    final today = _dayNumber();
    if (last == today || last == today - 1) return cur;
    return 0;
  }

  /// Можно ли забрать награду сегодня.
  static bool canClaim(Map<String, dynamic>? data) {
    final last = (data?['daily_last_day'] as num?)?.toInt() ?? -100;
    return last != _dayNumber();
  }

  /// Номер дня цикла, который игрок получит СЕЙЧАС (1..7).
  static int nextCycleDay(Map<String, dynamic>? data) {
    final streak = streakOf(data) + (canClaim(data) ? 1 : 0);
    return ((streak - 1) % 7) + 1;
  }

  /// День цикла для произвольной даты относительно «сегодня».
  static int cycleDayForDate(DateTime date, int todayCycleDay) {
    final today = DateTime.now();
    final d = DateTime(date.year, date.month, date.day);
    final t = DateTime(today.year, today.month, today.day);
    final shift = d.difference(t).inDays;
    return ((todayCycleDay - 1 + shift) % 7 + 7) % 7 + 1;
  }

  /// Забрать награду. Возвращает Map с результатом или строку с ошибкой.
  Future<dynamic> claim() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return 'Нужно войти в аккаунт';
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    try {
      final today = dayNumberOf(await _serverNow());
      final snap = await ref.get();
      final data = snap.data() ?? const {};
      final last = (data['daily_last_day'] as num?)?.toInt() ?? -100;
      if (last == today) return 'Награда уже забрана сегодня';
      final streak = streakOf(data) + 1;
      final cycleDay = ((streak - 1) % 7) + 1;
      final reward = rewards[cycleDay - 1];
      final gold = reward['gold'] ?? 0;
      final rune = reward['rune'] ?? 0;
      final curGold = (data['gold'] as num?)?.toInt() ?? 0;
      final curRune = (data['rune'] as num?)?.toInt() ?? 0;
      await ref.update({
        'gold': curGold + gold,
        'rune': curRune + rune,
        'daily_streak': streak,
        'daily_last_day': today,
        'daily_total': ((data['daily_total'] as num?)?.toInt() ?? 0) + 1,
      });
      final result = {
        'day': cycleDay,
        'gold': gold,
        'rune': rune,
        'streak': streak,
      };
      await PlayerRepository.logIncome(
          gold, 'daily', playerName: PlayerRepository.instance.name);
      return result;
    } catch (e) {
      return 'Ошибка: $e';
    }
  }

  /// Локально обновить данные игрока после claim (без перечитывания).
  void applyLocal(Map<String, dynamic> playerData, Map result) {
    playerData['daily_streak'] = result['streak'];
    playerData['daily_last_day'] = _dayNumber();
    playerData['daily_total'] =
        ((playerData['daily_total'] as num?)?.toInt() ?? 0) + 1;
  }
}
