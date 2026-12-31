import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aventoria/services/combat_service.dart';

void main() {
  group('CombatService.compute', () {
    test('база без шмота считается от статов', () {
      final c = CombatService.compute(
        stats: const {
          'strength': 10,
          'endurance': 5,
          'agility': 4,
          'intuition': 2,
          'wisdom': 3,
          'intellect': 50,
          'spirit': 50,
        },
        equipment: const {},
      );
      expect(c.attack, 120); // 100 + сила*2
      expect(c.defense, 55); // 50 + выносливость
      expect(c.maxHp, 225); // 200 + выносливость*5
      expect(c.maxMana, 109); // 100 + мудрость*3
      expect(c.critChance, 7);
      expect(c.critDamage, 152);
      expect(c.evasion, 7);
      expect(c.magicFind, 5);
    });

    test('стат-бонусы шмота идут в эффективный стат', () {
      final c = CombatService.compute(
        stats: const {'strength': 10},
        equipment: const {
          'weapon': {
            'bonuses': {'strength': 5, 'attack': 10}
          },
        },
      );
      // атака = 100 + (10+5)*2 + 10 от шмота
      expect(c.attack, 140);
    });

    test('withTavernBuffs: проценты и плоские добавки', () {
      final base = CombatService.compute(stats: const {}, equipment: const {});
      final c = base.withTavernBuffs(const [
        {'type': 'attack', 'value': 15},
        {'type': 'berserk', 'value': 25},
        {'type': 'defense', 'value': 10},
        {'type': 'strength', 'value': 5},
        {'type': 'max_hp', 'value': 30},
        {'type': 'crit_chance', 'value': 7},
        {'type': 'evasion', 'value': 3},
      ]);
      expect(c.attack, 145); // 100 * 1.4 + 5
      expect(c.defense, 55); // 50 * 1.1
      expect(c.maxHp, 230);
      expect(c.critChance, 12);
      expect(c.evasion, 8);
    });
  });

  group('activeTavernBuffs / множители наград', () {
    test('понимает оба формата ключей и отсекает истёкшие', () {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final data = <String, dynamic>{
        'tavern_buffs': {
          'active_food_buff': {
            'name': 'Старая еда',
            'buff_type': 'exp',
            'buff_value': 10,
            'expires_at': nowSec - 10,
          },
          'active_song_buff': {
            'name': 'Старая песня',
            'type': 'attack',
            'value': 15,
            'expires_at': nowSec + 3600,
          },
        },
      };
      final buffs = CombatService.activeTavernBuffs(data);
      expect(buffs.length, 1);
      expect(buffs.first['type'], 'attack');
      expect(buffs.first['value'], 15);
    });

    test('exp/gold множители суммируются по баффам', () {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final data = <String, dynamic>{
        'tavern_buffs': {
          'active_food_buff': {
            'buff_type': 'exp',
            'buff_value': 10,
            'expires_at': nowSec + 600,
          },
          'active_song_buff': {
            'buff_type': 'exp',
            'buff_value': 15,
            'expires_at': nowSec + 600,
          },
        },
      };
      expect(CombatService.tavernRewardMultiplier(data, 'exp'), 1.25);
      expect(CombatService.tavernRewardMultiplier(data, 'gold'), 1.0);
    });
  });

  group('previewCurrentHp (реген вне боя)', () {
    const nowMs = 1700000000000;
    Map<String, dynamic> doc(int hp, int atMs, [Map<String, dynamic>? buffs]) =>
        {
          'hp': hp,
          'hp_at': Timestamp.fromMillisecondsSinceEpoch(atMs),
          if (buffs != null) 'tavern_buffs': buffs,
        };

    test('нет поля hp — полный запас', () {
      expect(CombatService.previewCurrentHp(const {}, 200, nowMs), 200);
    });

    test('базовый реген: полный запас за 30 минут', () {
      // 50 HP, прошло 10 минут из 30 -> +66.7 -> 117
      expect(
        CombatService.previewCurrentHp(doc(50, nowMs - 600000), 200, nowMs),
        117,
      );
    });

    test('реген-бафф удваивает скорость на своём отрезке', () {
      final data = doc(50, nowMs - 600000, {
        'active_song_buff': {
          'buff_type': 'regen',
          'buff_value': 5,
          'expires_at': (nowMs - 300000) ~/ 1000,
        },
      });
      // 5 минут с баффом (x2) + 5 минут без = 100 HP прироста
      expect(CombatService.previewCurrentHp(data, 200, nowMs), 150);
    });

    test('hpFullAtMs: момент полного HP с реген-баффом и без', () {
      const t0 = 1700000000000;
      final data = <String, dynamic>{
        'hp': 50,
        'hp_at': Timestamp.fromMillisecondsSinceEpoch(t0),
      };
      // Без баффа: нужно 150 HP при 200/30мин -> 22.5 мин
      expect(CombatService.hpFullAtMs(data, 200, t0), t0 + 1350000);
      // С реген-Now expires_at (сек) как в сохранённом баффе.
      final withBuff = <String, dynamic>{
        ...data,
        'tavern_buffs': {
          'active_song_buff': {
            'buff_type': 'regen',
            'buff_value': 5,
            'expires_at': (t0 + 300000) ~/ 1000,
          },
        },
      };
      // 5 мин x2 (66.7 HP) + оставшиеся 83.3 базовой скоростью (12.5 мин)
      expect(CombatService.hpFullAtMs(withBuff, 200, t0), t0 + 1050000);
      // Уже полное — null.
      expect(
          CombatService.hpFullAtMs(
              {'hp': 200, 'hp_at': Timestamp.fromMillisecondsSinceEpoch(t0)},
              200,
              t0),
          isNull);
    });

    test('не превышает максимум и не уходит ниже нуля', () {
      expect(
        CombatService.previewCurrentHp(doc(190, nowMs - 3600000), 200, nowMs),
        200,
      );
      expect(
        CombatService.previewCurrentHp(doc(0, nowMs + 1000), 200, nowMs),
        0,
      );
    });
  });
}
