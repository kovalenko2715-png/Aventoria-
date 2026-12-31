import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'player_repository.dart';
import '../data/game_data.dart';

class QuestState {
  static QuestState instance = QuestState._();
  QuestState._();

  List<Map<String, dynamic>> _dailyOffers = [];
  List<Map<String, dynamic>> _weeklyOffers = [];

  List<Map<String, dynamic>> get dailyOffers => _dailyOffers;
  List<Map<String, dynamic>> get weeklyOffers => _weeklyOffers;

  static List<Map<String, dynamic>> buildAll() {
    final all = <Map<String, dynamic>>[];
    var id = 1;
    for (final e in questMobsDb.entries) {
      final mob = e.value as Map<String, dynamic>;
      for (final count in questKillCounts) {
        all.add({
          'id': 'q_${id++}',
          'name': '${mob['name']} ($count)',
          'type': 'kill',
          'rank': mob['rank'],
          'level_required': mob['level_req'],
          'location': mob['location_name'],
          'target_id': e.key,
          'target_name': mob['name'],
          'target_count': count,
          'reward_exp': count * 10,
          'reward_gold': count * 20,
          'reward_points': count ~/ 5 < 1 ? 1 : count ~/ 5,
          'icon': mob['icon'],
        });
      }
      for (final count in questCollectCounts) {
        all.add({
          'id': 'q_${id++}',
          'name': '${mob['item_name']} ($count)',
          'type': 'collect',
          'rank': mob['rank'],
          'level_required': mob['level_req'],
          'location': mob['location_name'],
          'target_id': mob['item'],
          'target_name': mob['item_name'],
          'target_count': count,
          'reward_exp': count * 8,
          'reward_gold': count * 15,
          'reward_points': count ~/ 5 < 1 ? 1 : count ~/ 5,
          'icon': '📦',
        });
      }
    }
    return all;
  }

  Map<String, dynamic> _makeOffer(
      Map<String, dynamic> base, DateTime now, Random rnd, bool daily) {
    final offer = Map<String, dynamic>.from(base);
    offer['current_count'] = 0;
    offer['expires_at'] = daily
        ? now.millisecondsSinceEpoch ~/ 1000 + (rnd.nextInt(41) + 20) * 60
        : now.millisecondsSinceEpoch ~/ 1000 + (rnd.nextInt(7) + 1) * 86400;
    return offer;
  }

  List<Map<String, dynamic>> generate(
      List<String> ranks, int count, Random rnd, bool daily, DateTime now) {
    final all = buildAll();
    final available = all
        .where((q) => ranks.contains(q['rank']))
        .toList()
      ..shuffle(rnd);
    return [
      for (final q in available.take(count)) _makeOffer(q, now, rnd, daily)
    ];
  }

  Future<void> load(PlayerRepository player) async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day)
        .millisecondsSinceEpoch ~/ 86400000;
    final week = now.millisecondsSinceEpoch ~/ (86400000 * 7);
    final data = player.data ?? const {};

    var dailyDay = (data['quest_offers_daily_day'] as num?)?.toInt() ?? -1;
    var offersDailyRaw =
        data['quest_offers_daily'] as List<dynamic>? ?? <dynamic>[];
    if (dailyDay != day || offersDailyRaw.isEmpty) {
      _dailyOffers = generate(
          ['F', 'E', 'D'], 8, Random(day * 7919), true, now);
      offersDailyRaw = _dailyOffers;
      dailyDay = day;
      await player.replaceField('quest_offers_daily_day', day);
      await player.replaceField('quest_offers_daily', offersDailyRaw);
    } else {
      _dailyOffers = offersDailyRaw.cast<Map<String, dynamic>>();
    }

    var weeklyWeek = (data['quest_offers_weekly_week'] as num?)?.toInt() ?? -1;
    var offersWeeklyRaw =
        data['quest_offers_weekly'] as List<dynamic>? ?? <dynamic>[];
    if (weeklyWeek != week || offersWeeklyRaw.isEmpty) {
      _weeklyOffers = generate(
          ['C', 'B', 'A', 'S'], 4, Random(week * 104729), false, now);
      offersWeeklyRaw = _weeklyOffers;
      weeklyWeek = week;
      await player.replaceField('quest_offers_weekly_week', week);
      await player.replaceField('quest_offers_weekly', offersWeeklyRaw);
    } else {
      _weeklyOffers = offersWeeklyRaw.cast<Map<String, dynamic>>();
    }
  }

  List<Map<String, dynamic>> myQuests(PlayerRepository player) =>
      ((player.data?['my_quests'] as List<dynamic>?) ?? <dynamic>[])
          .cast<Map<String, dynamic>>();

  Future<void> accept(PlayerRepository player, Map<String, dynamic> offer) async {
    final mine = myQuests(player);
    if (mine.any((q) => q['id'] == offer['id'])) return;
    mine.add({...offer, 'current_count': 0});
    await player.replaceField('my_quests', mine);
  }

  Future<void> recordKillProgress(PlayerRepository player, String mobId,
      {int kills = 1}) async {
    final mine = myQuests(player);
    var changed = false;
    for (final q in mine) {
      if (q['type'] == 'kill' && q['target_id'] == mobId) {
        final current = (q['current_count'] as num?)?.toInt() ?? 0;
        final target = (q['target_count'] as num?)?.toInt() ?? 1;
        if (current < target) {
          q['current_count'] = min(current + kills, target);
          changed = true;
        }
      }
    }
    if (changed) await player.replaceField('my_quests', mine);
  }

  bool _hasItems(List<dynamic> inventory, String itemId, int count) {
    var total = 0;
    for (final inst in inventory) {
      if (inst is Map && inst['id']?.toString() == itemId) {
        total += (inst['quantity'] as num?)?.toInt() ?? 1;
      }
    }
    return total >= count;
  }

  void refreshCollectProgress(PlayerRepository player) {
    final inv = player.inventory;
    for (final q in myQuests(player)) {
      if (q['type'] == 'collect') {
        final has = _hasItems(
            inv, q['target_id'].toString(),
            (q['target_count'] as num?)?.toInt() ?? 1);
        q['current_count'] = has ? q['target_count'] : 0;
      }
    }
  }

  Future<Map<String, dynamic>?> complete(
      PlayerRepository player, Map<String, dynamic> quest) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    final userRef = FirebaseFirestore.instance.collection('users').doc(uid);

    Map<String, dynamic>? reward;
    List<dynamic>? newInv;
    List<Map<String, dynamic>>? newMine;
    int? newExp;
    int? newLevel;
    int? newGold;
    int? newStatPoints;
    int? newGuildPoints;

    // Одна транзакция: проверка квеста и предметов по свежему документу,
    // списание, награда, удаление квеста и очки гильдии — атомарно.
    // (Раньше было несколько отдельных записей: сбой между ними терял
    // предметы без награды, а двойной тап мог провести завершение дважды.)
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(userRef);
      final data = snap.data() ?? const {};
      final mine = ((data['my_quests'] as List<dynamic>?) ?? <dynamic>[])
          .cast<Map<String, dynamic>>();
      final idx = mine.indexWhere((q) => q['id'] == quest['id']);
      if (idx < 0) return; // уже завершён
      final q = mine[idx];
      final target = (q['target_count'] as num?)?.toInt() ?? 1;
      final inv =
          List<dynamic>.from(data['inventory'] as List<dynamic>? ?? const []);
      if (q['type'] == 'collect') {
        var have = 0;
        for (final inst in inv) {
          if (inst is Map &&
              inst['id']?.toString() == q['target_id']?.toString()) {
            have += (inst['quantity'] as num?)?.toInt() ?? 1;
          }
        }
        if (have < target) return; // предметов не хватает (устаревший кэш)
        var left = target;
        final cleaned = <dynamic>[];
        for (final inst in inv) {
          if (left > 0 &&
              inst is Map &&
              inst['id']?.toString() == q['target_id']?.toString()) {
            final m = Map<String, dynamic>.from(inst);
            final qty = (m['quantity'] as num?)?.toInt() ?? 1;
            if (qty > left) {
              m['quantity'] = qty - left;
              cleaned.add(m);
            }
            left -= qty < left ? qty : left;
            continue;
          }
          cleaned.add(inst);
        }
        newInv = cleaned;
      } else {
        final current = (q['current_count'] as num?)?.toInt() ?? 0;
        if (current < target) return;
      }
      final exp = (q['reward_exp'] as num?)?.toInt() ?? 0;
      final gold = (q['reward_gold'] as num?)?.toInt() ?? 0;
      final points = (q['reward_points'] as num?)?.toInt() ?? 1;
      final oldExp = (data['exp'] as num?)?.toInt() ?? 0;
      final levelBefore = (data['level'] as num?)?.toInt() ?? 1;
      newExp = oldExp + exp;
      final levelAfter = 1 + newExp! ~/ 300;
      var statGain = (levelAfter - levelBefore) * 3;
      if (statGain < 0) statGain = 0;
      newLevel = levelAfter;
      newGold = ((data['gold'] as num?)?.toInt() ?? 0) + gold;
      newStatPoints =
          ((data['stat_points'] as num?)?.toInt() ?? 0) + statGain;
      newGuildPoints =
          ((data['guild_quest_points'] as num?)?.toInt() ?? 0) + points;

      final upd = <String, dynamic>{
        'exp': newExp,
        'level': newLevel,
        'gold': FieldValue.increment(gold),
        'stat_points': FieldValue.increment(statGain),
        'guild_quest_points': FieldValue.increment(points),
      };
      if (newInv != null) upd['inventory'] = newInv;
      mine.removeAt(idx);
      newMine = mine;
      upd['my_quests'] = mine;

      // Очки гильдии — тем же коммитом, если документ гильдии существует.
      final gid = data['guild_id'] as String?;
      if (gid != null && gid.isNotEmpty) {
        final gRef =
            FirebaseFirestore.instance.collection('guilds').doc(gid);
        final gSnap = await tx.get(gRef);
        if (gSnap.exists) {
          tx.update(gRef, {
            'guild_points': FieldValue.increment(points),
          });
        }
      }
      tx.update(userRef, upd);
      reward = {
        'exp': exp,
        'gold': gold,
        'points': points,
        'name': q['name']?.toString() ?? quest['name']?.toString() ?? '',
      };
    });
    if (reward == null) return null;
    final gold = reward!['gold'] as int;
    if (gold > 0) {
      await PlayerRepository.logIncome(gold, 'quest');
    }
    final statsPvp = Map<String, dynamic>.from(
        player.data?['stats_pvp'] as Map<String, dynamic>? ?? const {});
    statsPvp['earned'] =
        ((statsPvp['earned'] as num?)?.toInt() ?? 0) + gold;
    player.applyData({
      ...?player.data,
      if (newInv != null) 'inventory': newInv,
      'my_quests': newMine,
      'exp': newExp,
      'level': newLevel,
      'gold': newGold,
      'stat_points': newStatPoints,
      'guild_quest_points': newGuildPoints,
      'stats_pvp': statsPvp,
    });
    return reward;
  }
}
