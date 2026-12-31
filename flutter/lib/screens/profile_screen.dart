import 'dart:async';

import 'package:flutter/material.dart';

import '../data/game_data.dart';
import '../main.dart';
import '../services/combat_service.dart';
import '../services/player_repository.dart';
import '../widgets/module_window.dart';
import '../widgets/doll_panel.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Timer? _hpTimer;

  @override
  void initState() {
    super.initState();
    // Открытый профиль: HP и таймеры баффов обновляются на глазах,
    // не нужно закрывать и открывать заново.
    _hpTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _hpTimer?.cancel();
    super.dispose();
  }

  String _buffStatusLine(Map<String, dynamic>? buffs, String key, String prefix) {
    final buff = buffs?[key] as Map<String, dynamic>?;
    if (buff == null) return '';
    final name = buff['name'] ?? '';
    final expires = (buff['expires_at'] as num?)?.toInt() ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final remaining = expires - now;
    if (remaining <= 0) return '';
    final m = remaining ~/ 60;
    final s = remaining % 60;
    // Что даёт бафф — отдельной подписью перед таймером.
    // Ключи: покупка пишет buff_type/buff_value, старые документы — type/value.
    final type = (buff['buff_type'] ?? buff['type'] ?? '').toString();
    final value =
        ((buff['buff_value'] ?? buff['value']) as num?)?.toInt() ?? 0;
    String descOf(String tp) {
      if (tp == 'attack' || tp == 'berserk') return '+$value% атаки';
      if (tp == 'defense') return '+$value% защиты';
      if (tp == 'max_hp') return '+$value HP';
      if (tp == 'strength') return '+$value к атаке';
      if (tp == 'crit_chance') return '+$value% крита';
      if (tp == 'evasion') return '+$value% уклонения';
      if (tp == 'exp') return '+$value% опыта';
      if (tp == 'gold') return '+$value% золота';
      return '';
    }
    final desc = descOf(type);
    final effect = desc.isEmpty ? '' : ' ($desc)';
    return '$name$effect ($m:${s.toString().padLeft(2, '0')})';
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerRepository.instance;
    final data = player.data ?? const {};
    final stats = player.statsMap;
    final pvp = (data['stats_pvp'] as Map<String, dynamic>?) ?? const {};
    final elements = (data['elements'] as Map<String, dynamic>?) ?? const {};
    final buffs = (data['tavern_buffs'] as Map<String, dynamic>?) ?? const {};

    int stat(String k) => (stats[k] as num?)?.toInt() ?? 0;

    var attackMult = 1.0;
    var defenseMult = 1.0;
    var hpBonus = 0, critBonus = 0, evasionBonus = 0;
    final foodBuff = buffs['active_food_buff'] as Map<String, dynamic>?;
    final songBuff = buffs['active_song_buff'] as Map<String, dynamic>?;
    int remaining(Map<String, dynamic>? b) {
      final ex = (b?['expires_at'] as num?)?.toInt() ?? 0;
      return ex - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    }
    // Покупка в таверне пишет buff_type/buff_value, старые документы — type/value.
    String buffType(Map<String, dynamic>? b) =>
        (b?['buff_type'] ?? b?['type'] ?? '').toString();
    int buffValue(Map<String, dynamic>? b) =>
        ((b?['buff_value'] ?? b?['value']) as num?)?.toInt() ?? 0;

    if (foodBuff != null && remaining(foodBuff) > 0) {
      switch (buffType(foodBuff)) {
        case 'strength':
          attackMult += 0;
          break;
        case 'max_hp':
          hpBonus += buffValue(foodBuff);
        case 'defense':
          defenseMult += buffValue(foodBuff) / 100.0;
        case 'attack':
          attackMult += buffValue(foodBuff) / 100.0;
      }
    }
    if (songBuff != null && remaining(songBuff) > 0) {
      switch (buffType(songBuff)) {
        case 'attack':
        case 'berserk':
          attackMult += buffValue(songBuff) / 100.0;
        case 'defense':
          defenseMult += buffValue(songBuff) / 100.0;
        case 'crit_chance':
          critBonus += buffValue(songBuff);
        case 'evasion':
          evasionBonus += buffValue(songBuff);
      }
    }

    final equipment =
        (data['equipment'] as Map<String, dynamic>?) ?? const {};
    final combat = CombatService.compute(stats: stats, equipment: equipment);
    final strengthFlat = (foodBuff != null &&
            remaining(foodBuff) > 0 &&
            buffType(foodBuff) == 'strength')
        ? buffValue(foodBuff)
        : 0;
    int finalAttack = (combat.attack * attackMult).toInt() + strengthFlat;
    int finalDefense = (combat.defense * defenseMult).toInt();
    int finalHp = combat.maxHp + hpBonus;
    int finalMana = combat.maxMana;
    int critChance = combat.critChance + critBonus;
    int critDamage = combat.critDamage;
    int evasion = combat.evasion + evasionBonus;
    int magicFind = combat.magicFind;
    if (combat.dualWield) finalAttack = (finalAttack * 1.2).round();
    // Прирост от баффов показываем отдельно: шмотка уже внутри базовых
    // combat.*, баффы считаются поверх неё (проценты и плоские добавки).
    // Для атаки дельта — до множителя двух оружий x1.2.
    final attackBuffDelta =
        (combat.attack * attackMult).toInt() + strengthFlat - combat.attack;
    final defenseBuffDelta = finalDefense - combat.defense;
    final hpBuffDelta = finalHp - combat.maxHp;
    final critBuffDelta = critChance - combat.critChance;
    final evasionBuffDelta = evasion - combat.evasion;
    // Текущее HP с регеном вне боя (вверху и в пассивных — слева от максимума).
    final currentHp = player.currentHp > finalHp ? finalHp : player.currentHp;
    String withBuff(int total, int delta) =>
        delta > 0 ? '$total (+$delta)' : '$total';

    String nick = player.name != 'Герой' ? player.name : '—';

    Widget sectionTitle(String t) => Text(t,
        style: const TextStyle(
            color: kGoldColor, fontSize: 15, fontWeight: FontWeight.bold));

    Widget kv(String label, String value, {TextStyle? style}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Text(label,
                  style: const TextStyle(color: Colors.white, fontSize: 13)),
              const SizedBox(width: 4),
              Text(value, style: style ?? const TextStyle(color: kGoldColor, fontSize: 13)),
            ],
          ),
        );

    return ModuleWindow(
      title: 'ПРОФИЛЬ ИГРОКА',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Кукла слева вверху — та же, что в инвентаре, со всеми слотами шмота.
                DollPanel(
                  equipment: (data['equipment'] as Map<String, dynamic>?) ?? const {},
                  look: data['look']?.toString() ?? '',
                  dollWidth: 96,
                  dollHeight: 132,
                  slotSize: 26,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    runSpacing: 4,
                    children: [
                      kv('🎰 Уровень:', '${player.level}'),
                      const SizedBox(width: 14),
                      kv('❤️ HP:', '$currentHp/$finalHp'),
                      const SizedBox(width: 14),
                      kv('🧪 Мана:', '$finalMana/$finalMana'),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sectionTitle('ХАРАКТЕРИСТИКИ'),
                      const SizedBox(height: 4),
                      kv('⭐ Свободные очки:',
                          '${(data['stat_points'] as num?)?.toInt() ?? 0}'),
                      for (final k in playerStatOrder)
                        _StatPlusRow(
                          label: playerStatNames[k]!,
                          value: stat(k),
                          bonus: CombatService.gearBonus(equipment, k),
                          statKey: k,
                          canSpend:
                              ((data['stat_points'] as num?)?.toInt() ?? 0) > 0,
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sectionTitle('ПАССИВНЫЕ'),
                      const SizedBox(height: 4),
                      kv('⚔️ Атака:', withBuff(finalAttack, attackBuffDelta)),
                      kv('🛡️ Защита:', withBuff(finalDefense, defenseBuffDelta)),
                      if (combat.dualWield)
                        kv('✌️ Два оружия:',
                            '2 удара в бою, атака +20%'),
                      kv('❤️ HP:',
                          '$currentHp/${withBuff(finalHp, hpBuffDelta)}'),
                      kv('🧪 Мана:', '$finalMana/$finalMana'),
                      kv('🎯 Шанс крита:', '${withBuff(critChance, critBuffDelta)}%'),
                      kv('💥 Крит.урон:', '$critDamage%'),
                      kv('🌀 Уклонение:', '${withBuff(evasion, evasionBuffDelta)}%'),
                      kv('✨ Маг.файнд:', '$magicFind%'),
                      const SizedBox(height: 10),
                      sectionTitle('СТИХИИ'),
                      const SizedBox(height: 4),
                      kv('🔥 Огонь:',
                          '${(elements['fire'] as num?)?.toInt() ?? 0}'),
                      kv('💧 Вода:',
                          '${(elements['water'] as num?)?.toInt() ?? 0}'),
                      kv('🌍 Земля:',
                          '${(elements['earth'] as num?)?.toInt() ?? 0}'),
                      kv('🌬️ Воздух:',
                          '${(elements['air'] as num?)?.toInt() ?? 0}'),
                      kv('☀️ Свет:',
                          '${(elements['light'] as num?)?.toInt() ?? 0}'),
                      kv('🌙 Тьма:',
                          '${(elements['dark'] as num?)?.toInt() ?? 0}'),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sectionTitle('ИНФОРМАЦИЯ'),
                      const SizedBox(height: 4),
                      kv('Nickname:', nick),
                      kv('Пол:', '—'),
                      kv('Стихия:',
                          itemField(data, 'element', fallback: '—')),
                      kv('Титул:', itemField(data, 'title', fallback: '—')),
                      kv('Гильдия:', itemField(data, 'guild', fallback: '—')),
                      kv('Герб:', itemField(data, 'guild_emblem', fallback: '—')),
                      const SizedBox(height: 10),
                      sectionTitle('СТАТИСТИКА'),
                      const SizedBox(height: 4),
                      kv('⚔️ ПВП побед:',
                          '${(pvp['pvp_wins'] as num?)?.toInt() ?? 0}'),
                      kv('👹 Монстров:',
                          '${(pvp['monsters'] as num?)?.toInt() ?? 0}'),
                      kv('💰 Заработано:',
                          '${(pvp['earned'] as num?)?.toInt() ?? 0}'),
                      kv('👑 Боссов:',
                          '${(pvp['bosses'] as num?)?.toInt() ?? 0}'),
                      const SizedBox(height: 10),
                      sectionTitle('АКТИВНЫЕ БАФЫ'),
                      const SizedBox(height: 4),
                      Text(
                        (() {
                          final food = _buffStatusLine(
                              buffs, 'active_food_buff', '🍽️');
                          final song = _buffStatusLine(
                              buffs, 'active_song_buff', '🎵');
                          final parts = [food, song]
                              .where((b) => b.isNotEmpty)
                              .toList();
                          return parts.isEmpty ? 'Нет активных бафов' : parts.join('\n');
                        })(),
                        style: const TextStyle(
                            color: Color(0xFF80FF80), fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatPlusRow extends StatelessWidget {
  final String label;
  final int value;
  final int bonus;
  final String statKey;
  final bool canSpend;

  const _StatPlusRow({
    required this.label,
    required this.value,
    this.bonus = 0,
    required this.statKey,
    required this.canSpend,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text('$label:',
              style: const TextStyle(color: Colors.white, fontSize: 13)),
          const SizedBox(width: 4),
          Text(bonus > 0 ? '$value (+$bonus)' : '$value',
              style: const TextStyle(color: kGoldColor, fontSize: 13)),
          const Spacer(),
          SizedBox(
            width: 30,
            height: 26,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                side: BorderSide(
                    color: canSpend ? kGoldColor : Colors.white24),
              ),
              onPressed: canSpend
                  ? () =>
                      PlayerRepository.instance.spendStatPoint(statKey)
                  : null,
              child: const Text('+',
                  style: TextStyle(color: kGoldColor, fontSize: 15)),
            ),
          ),
        ],
      ),
    );
  }
}
