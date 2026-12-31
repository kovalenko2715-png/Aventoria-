import 'package:flutter_test/flutter_test.dart';

import 'package:aventoria/services/event_service.dart';

void main() {
  final svc = EventService.instance;

  test('выходные x2 активны в субботу и воскресенье, не в понедельник', () {
    // 2026-01-03 — суббота, 04 — воскресенье, 05 — понедельник.
    expect(svc.isActive('weekend_exp', now: DateTime(2026, 1, 3, 12)), isTrue);
    expect(svc.isActive('weekend_exp', now: DateTime(2026, 1, 4, 12)), isTrue);
    expect(svc.isActive('weekend_exp', now: DateTime(2026, 1, 5, 12)), isFalse);
    expect(svc.isActive('weekend_exp', now: DateTime(2026, 1, 2, 12)), isFalse);
  });

  test('множитель воскресенья: опыт x2', () {
    final m = svc.multipliers(now: DateTime(2026, 1, 4, 12));
    expect(m.exp, 2.0);
    expect(m.gold, 1.0);
  });

  test('час золота: только 21:00-22:00', () {
    expect(svc.isActive('gold_hour', now: DateTime(2026, 1, 3, 20, 0)), isFalse);
    expect(svc.isActive('gold_hour', now: DateTime(2026, 1, 3, 21, 30)), isTrue);
    expect(svc.isActive('gold_hour', now: DateTime(2026, 1, 3, 22, 0)), isFalse);
  });

  test('upcomingWindows: ближайшие старты в будущем, суббота и 21:00', () {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final ups = svc.upcomingWindows(1);
    expect(ups, isNotEmpty);
    for (final w in ups) {
      expect(w.startMs, greaterThan(nowMs));
    }
    final weekend =
        ups.firstWhere((w) => w.id == 'weekend_exp');
    expect(DateTime.fromMillisecondsSinceEpoch(weekend.startMs).weekday,
        DateTime.saturday);
    final gold = ups.firstWhere((w) => w.id == 'gold_hour');
    expect(DateTime.fromMillisecondsSinceEpoch(gold.startMs).hour, 21);
  });
}
