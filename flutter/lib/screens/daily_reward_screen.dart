
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/daily_reward_service.dart';
import '../services/player_repository.dart';
import '../widgets/module_window.dart';

/// Календарь ежедневных наград: 7-дневный цикл, серия входов.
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
        PlayerRepository.instance.notifyListeners();
      }
      setState(() => _result = res);
    } else {
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(res.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerRepository.instance;
    final canClaim = DailyRewardService.canClaim(player.data);
    final streak = DailyRewardService.streakOf(player.data);
    final nextDay = DailyRewardService.nextCycleDay(player.data);
    final claimedToday = !canClaim && _result == null;

    if (_result != null) {
      final r = _result!;
      return ModuleWindow(
        title: '🎁 НАГРАДА ЗАБРАНА',
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('🎉', style: TextStyle(fontSize: 72)),
            const SizedBox(height: 12),
            Text('День ${r['day']} цикла — твоя награда:',
                style: const TextStyle(
                    color: Color(0xFFE5E5E5), fontSize: 16)),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if ((r['gold'] as int? ?? 0) > 0)
                  Text('+${r['gold']} 💰   ',
                      style: const TextStyle(
                          color: kGoldColor,
                          fontSize: 26,
                          fontWeight: FontWeight.bold)),
                if ((r['rune'] as int? ?? 0) > 0)
                  Text('+${r['rune']} 🔮',
                      style: const TextStyle(
                          color: kRuneBlue,
                          fontSize: 26,
                          fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 10),
            Text('🔥 Серия входов: ${r['streak']} дн.',
                style: const TextStyle(color: Color(0xFFFF8080), fontSize: 15)),
            const SizedBox(height: 24),
            Text('Заходи завтра — за день ${(r['day'] as int) % 7 + 1} награда больше!',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white38, fontSize: 12)),
          ],
        ),
      );
    }

    return ModuleWindow(
      title: '🎁 ЕЖЕДНЕВНАЯ НАГРАДА',
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              streak > 0
                  ? '🔥 Серия входов: $streak дн.${claimedToday ? ' — награда забрана' : ''}'
                  : 'Начни серию — награды растут каждый день!',
              style: const TextStyle(color: kGoldColor, fontSize: 14),
            ),
          ),
          Expanded(
            child: GridView.count(
              crossAxisCount: 4,
              padding: const EdgeInsets.all(12),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.95,
              children: [
                for (var d = 1; d <= 7; d++) _dayTile(d, nextDay, claimedToday),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) {
                  final glow = canClaim
                      ? 0.35 + 0.3 * _pulse.value
                      : 0.15;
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
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: kGoldColor))
                        : Text(
                            canClaim
                                ? 'ЗАБРАТЬ НАГРАДУ ДНЯ $nextDay'
                                : '✅ УЖЕ ЗАБРАНО — ПРИХОДИ ЗАВТРА',
                            style: TextStyle(
                                color: canClaim
                                    ? kGoldColor
                                    : Colors.white38,
                                fontSize: 14,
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

  Widget _dayTile(int day, int nextDay, bool claimedToday) {
    final reward = DailyRewardService.rewards[day - 1];
    final isPast = day < nextDay || claimedToday;
    final isToday = day == nextDay && !claimedToday;
    final gold = reward['gold'] ?? 0;
    final rune = reward['rune'] ?? 0;
    final rewardText = rune > 0 ? '$gold💰 $rune🔮' : '$gold 💰';
    return Container(
      decoration: BoxDecoration(
        color: isToday
            ? const Color(0xFF3A2E14)
            : const Color(0xFF221D18),
        border: Border.all(
            color: isToday
                ? kGoldColor
                : isPast
                    ? const Color(0x3380FF80)
                    : const Color(0x33FFD700),
            width: isToday ? 2 : 1),
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.all(4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            isPast ? '✅' : (isToday ? '📌 День $day' : 'День $day'),
            style: TextStyle(
                color: isToday
                    ? kGoldColor
                    : isPast
                        ? const Color(0xFF80FF80)
                        : Colors.white54,
                fontSize: isToday ? 12 : 11,
                fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 3),
          Text(rewardText,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: isToday
                      ? kGoldColor
                      : isPast
                          ? Colors.white24
                          : const Color(0xFFCCCCCC),
                  fontSize: 11)),
        ],
      ),
    );
  }
}

