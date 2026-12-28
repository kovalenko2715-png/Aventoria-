import 'package:flutter/material.dart';

import '../main.dart';
import '../services/daily_reward_service.dart';
import '../services/player_repository.dart';
import '../services/push_notify.dart';
import '../widgets/module_window.dart';

/// Компактный календарь наград на текущий месяц:
/// название месяца, дни недели, маленькие плитки, сегодня подсвечен.
class DailyRewardScreen extends StatefulWidget {
  const DailyRewardScreen({super.key});

  @override
  State<DailyRewardScreen> createState() => _DailyRewardScreenState();
}

class _DailyRewardScreenState extends State<DailyRewardScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);
  bool _busy = false;
  Map? _result;

  static const _weekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
  static const _months = [
    'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь',
    'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь',
  ];

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _claim() async {
    if (_busy) return;
    setState(() => _busy = true);
    final res = await DailyRewardService.instance.claim();
    if (!mounted) return;
    if (res is Map) {
      final data = PlayerRepository.instance.data;
      if (data != null) {
        DailyRewardService.instance.applyLocal(data, res);
        PlayerRepository.instance.refreshUi();
        // Перепланируем напоминание на завтра.
        PushNotify.instance.scheduleDailyRewardReminder();
      }
      setState(() {
        _result = res;
        _busy = false;
      });
    } else {
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(res.toString())));
    }
  }

  String _rewardLabel(int cycleDay) {
    final r = DailyRewardService.rewards[cycleDay - 1];
    final gold = r['gold'] ?? 0;
    final rune = r['rune'] ?? 0;
    return rune > 0 ? '$gold💰+$rune🔮' : '$gold💰';
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerRepository.instance;
    final canClaim = DailyRewardService.canClaim(player.data);
    final streak = DailyRewardService.streakOf(player.data);
    final nextDay = DailyRewardService.nextCycleDay(player.data);
    final now = DateTime.now();
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final firstWeekday = DateTime(now.year, now.month, 1).weekday - 1; // 0 = Пн

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '🎁 ${_months[now.month - 1]} ${now.year}',
            style: const TextStyle(
                color: kGoldColor, fontSize: 16, fontWeight: FontWeight.bold),
          ),
          Text(
            streak > 0 ? '🔥 Серия: ${streak} дн.' : 'Начни серию!',
            style: const TextStyle(color: Color(0xFFFF8080), fontSize: 12),
          ),
        ],
      ),
    );

    final weekdayRow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          for (final w in _weekdays)
            Expanded(
              child: Center(
                child: Text(w,
                    style: const TextStyle(
                        color: Colors.white38, fontSize: 9)),
              ),
            ),
        ],
      ),
    );

    final calendar = Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: GridView.count(
          crossAxisCount: 7,
          childAspectRatio: 1.0,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (var i = 0; i < firstWeekday; i++) const SizedBox(),
            for (var d = 1; d <= daysInMonth; d++)
              _dayTile(d, nextDay, streak, canClaim),
          ],
        ),
      ),
    );

    if (_result != null) {
      final r = _result!;
      final runeGot = (r['rune'] as int? ?? 0);
      return ModuleWindow(
        title: '🎁 НАГРАДА ЗАБРАНА',
        child: Column(
          children: [
            const SizedBox(height: 8),
            const Text('🎉', style: TextStyle(fontSize: 48)),
            const SizedBox(height: 8),
            Text('День ' + (r['day'] ?? '').toString() + ' — награда:',
                style: const TextStyle(
                    color: Color(0xFFE5E5E5), fontSize: 14)),
            Text(
              '+' + (r['gold'] ?? 0).toString() + ' 💰' + (runeGot > 0 ? '  +' + runeGot.toString() + ' 🔮' : ''),
              style: const TextStyle(
                  color: kGoldColor,
                  fontSize: 22,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text('🔥 Серия входов: ' + (r['streak'] ?? '').toString() + ' дн.',
                style: const TextStyle(
                    color: Color(0xFFFF8080), fontSize: 13)),
            const SizedBox(height: 10),
            SizedBox(
              width: 220,
              height: 40,
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('ЗАКРЫТЬ',
                    style: TextStyle(color: kGoldColor, fontSize: 13)),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      );
    }

    return ModuleWindow(
      title: '🎁 ЕЖЕДНЕВНАЯ НАГРАДА',
      child: Column(
        children: [
          header,
          weekdayRow,
          calendar,
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: SizedBox(
              width: double.infinity,
              height: 42,
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) {
                  final glow =
                      canClaim ? 0.35 + 0.3 * _pulse.value : 0.15;
                  return OutlinedButton(
                    onPressed: canClaim && !_busy ? _claim : null,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                          color: kGoldColor.withOpacity(glow), width: 2),
                      backgroundColor: canClaim
                          ? const Color(0xFF3A2E14)
                          : const Color(0xFF221D18),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: kGoldColor))
                        : Text(
                            canClaim
                                ? 'ЗАБРАТЬ: ' + _rewardLabel(nextDay)
                                : '✅ ЗАБРАНО — ПРИХОДИ ЗАВТРА',
                            style: TextStyle(
                                color: canClaim
                                    ? kGoldColor
                                    : Colors.white38,
                                fontSize: 13,
                                fontWeight: FontWeight.bold)),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayTile(int day, int nextDay, int streak, bool canClaim) {
    final now = DateTime.now();
    final isToday = day == now.day;
    // День цикла для этой даты.
    final cycleDay = DailyRewardService.cycleDayForDate(
        DateTime(now.year, now.month, day), nextDay);
    // Засчитанные дни: окно серии до (и включая) сегодня.
    final isClaimed = !canClaim
        ? day <= now.day && day > now.day - (streak - 1)
        : day < now.day && day > now.day - streak - 1;
    final isChest = cycleDay == DailyRewardService.chestCycleDay;
    final isNext = isToday && canClaim;

    Color border = const Color(0x33FFD700);
    if (isNext) {
      border = kGoldColor;
    } else if (isToday) {
      border = const Color(0xFFFFD70088);
    } else if (isClaimed) {
      border = const Color(0x3380FF80);
    }

    return Container(
      decoration: BoxDecoration(
        color: isToday
            ? const Color(0xFF3A2E14)
            : const Color(0xFF221D18),
        border: Border.all(color: border, width: isToday ? 2 : 1),
        borderRadius: BorderRadius.circular(6),
      ),
      padding: const EdgeInsets.all(1),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            isClaimed && !isToday ? '✅' : '$day',
            style: TextStyle(
              color: isToday
                  ? kGoldColor
                  : isClaimed
                      ? const Color(0xFF80FF80)
                      : Colors.white54,
              fontSize: 10,
              fontWeight: isToday ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            isChest ? '🎁' : _rewardLabel(cycleDay),
            style: TextStyle(
              color: isChest
                  ? const Color(0xFFFF8080)
                  : isToday
                      ? kGoldColor
                      : const Color(0xFF999999),
              fontSize: 8,
            ),
            maxLines: 1,
            overflow: TextOverflow.clip,
          ),
        ],
      ),
    );
  }
}
