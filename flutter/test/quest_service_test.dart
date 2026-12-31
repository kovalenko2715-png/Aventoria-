import 'package:flutter_test/flutter_test.dart';

import 'package:aventoria/data/game_data.dart';
import 'package:aventoria/services/player_repository.dart';
import 'package:aventoria/services/quest_service.dart';

void main() {
  test('buildAll: каждый моб даёт kill и collect варианты на каждый счёт', () {
    final all = QuestState.buildAll();
    expect(questKillCounts.length, 8);
    expect(questCollectCounts.length, 8);
    expect(all.length,
        questMobsDb.length * (questKillCounts.length + questCollectCounts.length));
  });

  test('формулы наград: kill x20 у крысы — 200 опыта / 400 золота / 4 очка', () {
    final all = QuestState.buildAll();
    final q = all.firstWhere(
        (e) => e['type'] == 'kill' && e['target_id'] == 'rat' && e['target_count'] == 20);
    expect(q['reward_exp'], 200);
    expect(q['reward_gold'], 400);
    expect(q['reward_points'], 4);
  });

  test('сбор считается по количеству в стаке, а не по числу записей', () {
    final repo = PlayerRepository.instance;
    repo.applyData({
      'inventory': [
        {'id': 'rat_tail', 'quantity': 3},
      ],
      'my_quests': [
        {
          'id': 'q_test',
          'type': 'collect',
          'target_id': 'rat_tail',
          'target_count': 2,
          'current_count': 0,
        },
      ],
    });
    QuestState.instance.refreshCollectProgress(repo);
    final quests = repo.data?['my_quests'] as List;
    expect(quests.first['current_count'], 2);
  });
}
