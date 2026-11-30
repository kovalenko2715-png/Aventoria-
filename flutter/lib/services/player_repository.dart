import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'event_service.dart';

class PlayerRepository extends ChangeNotifier {
  PlayerRepository._();
  static final PlayerRepository instance = PlayerRepository._();

  static const _defaultStats = {
    'strength': 0,
    'agility': 0,
    'intuition': 0,
    'endurance': 0,
    'intellect': 0,
    'wisdom': 0,
    'spirit': 0,
  };

  static const _defaultElements = {
    'fire': 0,
    'water': 0,
    'earth': 0,
    'air': 0,
    'light': 0,
    'dark': 0,
  };

  static const _defaultStatsPvp = {
    'pvp_wins': 0,
    'monsters': 0,
    'earned': 0,
    'bosses': 0,
  };

  Map<String, dynamic>? _data;
  bool _loaded = false;

  Map<String, dynamic>? get data => _data;
  bool get isLoaded => _loaded;

  int get gold => (data?['gold'] as num?)?.toInt() ?? 200;
  int get rune => (data?['rune'] as num?)?.toInt() ?? 0;
  int get level => (data?['level'] as num?)?.toInt() ?? 1;
  String get name => data?['name'] as String? ?? 'Герой';
  String? get uid => FirebaseAuth.instance.currentUser?.uid;

  bool get nicknameMissing {
    if (!_loaded) return false;
    if ((data?['nickname_set'] as bool?) == true) return false;
    final n = (data?['name'] as String? ?? '').trim();
    return n.isEmpty || n == 'Герой';
  }

  Future<bool> claimNickname(String nick) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return false;
    final clean = nick.trim();
    if (clean.length < 3 || clean.length > 16) return false;
    final db = FirebaseFirestore.instance;
    final userRef = db.collection('users').doc(user.uid);
    // Атомарная бронь ника: отдельный документ в коллекции nicknames
    // с id = ник. Два игрока одновременно — транзакция одного из них
    // abort/увидит занятость, двойной захват невозможен.
    final ok = await db.runTransaction<bool>((tx) async {
      final mySnap = await tx.get(userRef);
      if ((mySnap.data()?['nickname_set'] as bool?) == true) return false;
      final nickRef = db.collection('nicknames').doc(clean.toLowerCase());
      final existing = await tx.get(nickRef);
      if (existing.exists) {
        final owner = existing.data()?['uid']?.toString() ?? '';
        if (owner != user.uid) return false;
      }
      tx.set(nickRef, {'uid': user.uid, 'name': clean});
      tx.update(userRef, {'name': clean, 'nickname_set': true});
      return true;
    });
    if (!ok) return false;
    _data = {...?_data, 'name': clean, 'nickname_set': true};
    notifyListeners();
    await db.collection('presence').doc(user.uid).set({
      'name': clean,
      'last_seen': DateTime.now().millisecondsSinceEpoch,
    }, SetOptions(merge: true));
    return true;
  }

  Future<void> loadOrCreate(User user) async {
    final db = FirebaseFirestore.instance;
    final ref = db.collection('users').doc(user.uid);
    final doc = await ref.get();

    if (!doc.exists) {
      final email = user.email ?? '';
      final fresh = <String, dynamic>{
        'name': '',
        'email': email,
        'gold': 200,
        'rune': 0,
        'nickname_set': false,
        'stat_points': 15,
        'level': 1,
        'gender': 'Не указан',
        'element': '—',
        'title': '—',
        'guild': '—',
        'guild_emblem': '—',
        'stats': _defaultStats,
        'elements': _defaultElements,
        'stats_pvp': _defaultStatsPvp,
        'inventory': <dynamic>[
          {'id': 'health_potion', 'quantity': 2, 'icon': '🧪'},
        ],
        'equipment': <String, dynamic>{},
        'quick_slots': <dynamic>[null, null, null, null],
        'guild_quest_points': 0,
        'personal_storage': <dynamic>[],
        'created_at': FieldValue.serverTimestamp(),
      };
      await ref.set(fresh);
      final created = await ref.get();
      _data = created.data();
    } else {
      _data = doc.data();
    }
    _loaded = true;
    notifyListeners();
    await _bootstrapOwnerAdmin(user);
  }

  static const String ownerEmail = 'kovalenko2715@gmail.com';

  Future<void> _bootstrapOwnerAdmin(User user) async {
    if ((user.email ?? '') != ownerEmail) return;
    try {
      final db = FirebaseFirestore.instance;
      final ref = db.collection('admins').doc(user.uid);
      final doc = await ref.get();
      if (!doc.exists) {
        await ref.set({
          'rank': 5,
          'name': _data?['name']?.toString() ?? '',
          'email': user.email,
        });
      }
    } catch (_) {}
  }

  void applyData(Map<String, dynamic>? value) {
    _data = value;
    _loaded = true;
    notifyListeners();
  }

  /// Перечитать свой документ из Firestore (например, после выдачи
  /// ресурсов из админки — иначе золото/руны на экране останутся старыми).
  Future<void> reload() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      if (doc.exists) applyData(doc.data());
    } catch (_) {}
  }

  Future<void> updateField(String key, Object value) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    await FirebaseFirestore.instance.collection('users').doc(uid).update({
      key: value,
    });
  }

  List<dynamic> get inventory =>
      (data?['inventory'] as List<dynamic>?) ?? <dynamic>[];

  Map<String, dynamic> get statsMap =>
      (data?['stats'] as Map<String, dynamic>?) ?? const {};

  Future<bool> spendCurrency({required int gold, required int rune}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    final ok = await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final current = snap.data() ?? const {};
      final haveGold = (current['gold'] as num?)?.toInt() ?? 0;
      final haveRune = (current['rune'] as num?)?.toInt() ?? 0;
      if (haveGold < gold || haveRune < rune) return false;
      tx.update(ref, {
        'gold': FieldValue.increment(-gold),
        'rune': FieldValue.increment(-rune),
      });
      return true;
    });
    if (!ok) return false;
    if (_data != null) {
      applyData({
        ..._data!,
        'gold': ((_data!['gold'] as num?)?.toInt() ?? 0) - gold,
        'rune': ((_data!['rune'] as num?)?.toInt() ?? 0) - rune,
      });
    }
    return true;
  }

  Future<bool> spendStatPoint(String stat) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    final ok = await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final current = snap.data() ?? const {};
      final points = (current['stat_points'] as num?)?.toInt() ?? 0;
      if (points <= 0) return false;
      tx.update(ref, {
        'stat_points': FieldValue.increment(-1),
        'stats.$stat': FieldValue.increment(1),
      });
      return true;
    });
    if (!ok) return false;
    if (_data != null) {
      final stats = Map<String, dynamic>.from(
          _data!['stats'] as Map<String, dynamic>? ?? const {});
      stats[stat] = ((stats[stat] as num?)?.toInt() ?? 0) + 1;
      applyData({
        ..._data!,
        'stats': stats,
        'stat_points': ((_data!['stat_points'] as num?)?.toInt() ?? 0) - 1,
      });
    }
    return true;
  }

  Future<void> addInventoryItem(Map<String, dynamic> instance) async {
    final inv = List<dynamic>.from(inventory)..add(instance);
    _data = {...?_data, 'inventory': inv};
    notifyListeners();
    await updateField('inventory', inv);
  }

  Future<void> replaceInventory(List<dynamic> newInventory) async {
    _data = {...?_data, 'inventory': newInventory};
    notifyListeners();
    await updateField('inventory', newInventory);
  }

  Future<void> replaceEquipment(Map<String, dynamic> equipment) async {
    _data = {...?_data, 'equipment': equipment};
    notifyListeners();
    await updateField('equipment', equipment);
  }


  /// Покупка в лавке одной транзакцией: проверка баланса, списание
  /// и добавление предмета атомарно — нельзя потерять деньги или вещь.
  Future<bool> buyItem({
    required String id,
    required Map<String, dynamic> info,
    required int gold,
    required int rune,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    final instance = <String, dynamic>{
      'id': id,
      'icon': info['icon'] ?? '📦',
      'name': info['name'],
      'level': info['level'] ?? 1,
      'type': info['type'],
      'slot': info['slot'],
      'description': info['description'],
      'durability': info['durability'] ?? -1,
      'price': gold > 0 ? gold : rune,
      'requirements': info['requirements'] ?? const {},
      'bonuses': info['bonuses'] ?? const {},
    };
    final ok = await FirebaseFirestore.instance
        .runTransaction<bool>((tx) async {
      final snap = await tx.get(ref);
      final cur = snap.data() ?? const {};
      final haveGold = (cur['gold'] as num?)?.toInt() ?? 0;
      final haveRune = (cur['rune'] as num?)?.toInt() ?? 0;
      if (haveGold < gold || haveRune < rune) return false;
      final inv = List<dynamic>.from(
          (cur['inventory'] as List<dynamic>?) ?? const []);
      inv.add(instance);
      tx.update(ref, {
        'gold': FieldValue.increment(-gold),
        'rune': FieldValue.increment(-rune),
        'inventory': inv,
      });
      return true;
    });
    if (!ok || _data == null) return ok;
    final inv = List<dynamic>.from(inventory)..add(instance);
    applyData({
      ..._data!,
      'gold': ((_data!['gold'] as num?)?.toInt() ?? 0) - gold,
      'rune': ((_data!['rune'] as num?)?.toInt() ?? 0) - rune,
      'inventory': inv,
    });
    return true;
  }

  /// Продажа одной транзакцией: убираем КОНКРЕТНЫЙ экземпляр (сравнение по
  /// содержимому, не по индексу — инвентарь мог синхронизироваться) + золото.
  Future<bool> sellItem(Map<String, dynamic> instance, int price) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    String key;
    try {
      key = jsonEncode(instance);
    } catch (_) {
      return false;
    }
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    final ok = await FirebaseFirestore.instance
        .runTransaction<bool>((tx) async {
      final snap = await tx.get(ref);
      final cur = snap.data() ?? const {};
      final inv = List<dynamic>.from(
          (cur['inventory'] as List<dynamic>?) ?? const []);
      var idx = -1;
      for (var i = 0; i < inv.length; i++) {
        try {
          if (jsonEncode(inv[i]) == key) { idx = i; break; }
        } catch (_) {}
      }
      if (idx < 0) return false;
      inv.removeAt(idx);
      tx.update(ref, {
        'inventory': inv,
        'gold': FieldValue.increment(price),
      });
      return true;
    });
    if (!ok || _data == null) return ok;
    final inv = List<dynamic>.from(inventory);
    var idx = -1;
    for (var i = 0; i < inv.length; i++) {
      try {
        if (jsonEncode(inv[i]) == key) { idx = i; break; }
      } catch (_) {}
    }
    if (idx >= 0) inv.removeAt(idx);
    applyData({
      ..._data!,
      'inventory': inv,
      'gold': ((_data!['gold'] as num?)?.toInt() ?? 0) + price,
    });
    return true;
  }
  Future<void> replaceField(String key, Object value) async {
    _data = {...?_data, key: value};
    notifyListeners();
    await updateField(key, value);
  }
}

const int kExpPerLevel = 300;

class BattleRewardResult {
  final int goldGained;
  final int expGained;
  final int levelBefore;
  final int levelAfter;
  final int statPointsGained;

  const BattleRewardResult({
    required this.goldGained,
    required this.expGained,
    required this.levelBefore,
    required this.levelAfter,
    required this.statPointsGained,
  });

  bool get leveledUp => levelAfter > levelBefore;
}

extension BattleRewards on PlayerRepository {
  Future<BattleRewardResult> grantBattleRewards({
    required int gold,
    required int exp,
    required bool victory,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return const BattleRewardResult(
          goldGained: 0,
          expGained: 0,
          levelBefore: 1,
          levelAfter: 1,
          statPointsGained: 0);
    }
    final db = FirebaseFirestore.instance;
    final ref = db.collection('users').doc(uid);

    // Ивенты (выходные x2 опыт, час золота и т.д.) умножают награду.
    final evMult = EventService.instance.multipliers();
    final goldMult = (gold * evMult.gold).round();
    final expMult = (exp * evMult.exp).round();

    final result = await db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final current = snap.data() ?? const {};
      final levelBefore = (current['level'] as num?)?.toInt() ?? 1;
      final oldExp = (current['exp'] as num?)?.toInt() ?? 0;
      final newExp = oldExp + expMult;
      final levelAfter = 1 + newExp ~/ kExpPerLevel;
      final statGain = levelAfter > levelBefore ? (levelAfter - levelBefore) * 3 : 0;

      tx.update(ref, {
        'gold': FieldValue.increment(goldMult),
        'exp': newExp,
        'level': levelAfter,
        'stat_points': FieldValue.increment(statGain),
        'stats_pvp.monsters': FieldValue.increment(victory ? 1 : 0),
        'stats_pvp.earned': FieldValue.increment(victory ? goldMult : 0),
      });

      return BattleRewardResult(
        goldGained: goldMult,
        expGained: expMult,
        levelBefore: levelBefore,
        levelAfter: levelAfter,
        statPointsGained: statGain,
      );
    });

    if (_data != null) {
      final stats = Map<String, dynamic>.from(
          _data!['stats_pvp'] as Map<String, dynamic>? ?? const {});
      stats['monsters'] =
          ((stats['monsters'] as num?)?.toInt() ?? 0) + (victory ? 1 : 0);
      stats['earned'] = ((stats['earned'] as num?)?.toInt() ?? 0) +
          (victory ? goldMult : 0);
      applyData({
        ..._data!,
        'gold': goldMult + ((_data!['gold'] as num?)?.toInt() ?? 0),
        'exp': expMult + ((_data!['exp'] as num?)?.toInt() ?? 0),
        'level': result.levelAfter,
        'stat_points': ((_data!['stat_points'] as num?)?.toInt() ?? 0) +
            result.statPointsGained,
        'stats_pvp': stats,
      });
    }
    return result;
  }
}
