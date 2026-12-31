import 'package:flutter_test/flutter_test.dart';

import 'package:aventoria/data/game_data.dart';

void main() {
  test('itemDb и shopItems не расходятся по общим предметам', () {
    for (final id in shopItems.keys) {
      final item = itemDb[id] as Map<String, dynamic>?;
      expect(item, isNotNull, reason: '$id отсутствует в itemDb');
      final shop = shopItems[id] as Map<String, dynamic>;
      expect(item!['bonuses'], shop['bonuses'], reason: '$id bonuses');
      expect(item['level'], shop['level'], reason: '$id level');
      expect(item['requirements'], shop['requirements'],
          reason: '$id requirements');
      expect(item['durability'], shop['durability'],
          reason: '$id durability');
    }
  });

  test('bonusesLine читается по-русски', () {
    expect(
      bonusesLine({'attack': 10, 'strength': 5, 'crit_chance': 3}),
      '+10 атака, +5 сила, +3% крит',
    );
    expect(bonusesLine(const {}), '');
  });

  test('еда в таверне даёт только опыт/золото, без статов', () {
    for (final e in foodDb.entries) {
      final type = (e.value as Map)['buff_type'];
      expect(['exp', 'gold'], contains(type),
          reason: '${e.key} даёт $type вместо exp/gold');
    }
  });

  test('песни в таверне — только известные типы баффов', () {
    const allowed = {
      'attack',
      'defense',
      'crit_chance',
      'evasion',
      'exp',
      'regen',
      'berserk',
    };
    for (final e in songsDb.entries) {
      final type = (e.value as Map)['buff_type'];
      expect(allowed, contains(type), reason: '${e.key}: $type');
    }
  });
}
