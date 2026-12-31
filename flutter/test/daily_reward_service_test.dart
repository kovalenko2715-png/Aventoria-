import 'package:flutter_test/flutter_test.dart';

import 'package:aventoria/services/daily_reward_service.dart';

void main() {
  test('таблица наград цикла из 7 дней', () {
    expect(DailyRewardService.rewards.length, 7);
    expect(DailyRewardService.rewards.first['gold'], 200);
    expect(DailyRewardService.rewards.last['gold'], 1500);
    expect(DailyRewardService.rewards.last['rune'], 3);
    expect(DailyRewardService.chestCycleDay, 7);
  });

  test('streakOf: сегодня и вчера сохраняют серию, дальше — сброс', () {
    final today = DailyRewardService.dayNumberOf(DateTime.now());
    expect(
      DailyRewardService.streakOf(
          {'daily_last_day': today, 'daily_streak': 5}),
      5,
    );
    expect(
      DailyRewardService.streakOf(
          {'daily_last_day': today - 1, 'daily_streak': 5}),
      5,
    );
    expect(
      DailyRewardService.streakOf(
          {'daily_last_day': today - 2, 'daily_streak': 5}),
      0,
    );
  });

  test('canClaim и nextCycleDay (цикл заворачивается после 7)', () {
    final today = DailyRewardService.dayNumberOf(DateTime.now());
    expect(DailyRewardService.canClaim({}), isTrue);
    expect(
      DailyRewardService.canClaim({'daily_last_day': today}),
      isFalse,
    );
    expect(DailyRewardService.nextCycleDay({}), 1);
    expect(
      DailyRewardService.nextCycleDay(
          {'daily_last_day': today - 1, 'daily_streak': 7}),
      1,
    );
  });

  test('cycleDayForDate сдвигает день цикла по дате', () {
    final now = DateTime.now();
    expect(DailyRewardService.cycleDayForDate(now, 3), 3);
    expect(
      DailyRewardService.cycleDayForDate(
          now.add(const Duration(days: 1)), 3),
      4,
    );
    expect(
      DailyRewardService.cycleDayForDate(
          now.subtract(const Duration(days: 1)), 3),
      2,
    );
  });
}
