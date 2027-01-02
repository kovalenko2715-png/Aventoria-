
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'combat_service.dart';
import 'event_service.dart';
import 'items_catalog.dart';
import 'push_notify.dart';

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
    await enforceBan(user.uid);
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
        'hp': 200,
        'hp_at': FieldValue.serverTimestamp(),
        'created_at': FieldValue.serverTimestamp(),
      };
      await ref.set(fresh);
      final created = await ref.get();
      _data = created.data();
      await logEvent('register');
    } else {
      _data = doc.data();
      final createdAt = doc.data()?['created_at'];
      await logEvent('session_start', {
        if (createdAt is Timestamp)
          'days_since':
              DateTime.now().difference(createdAt.toDate()).inDays,
      });
    }
    _loaded = true;
    notifyListeners();
    await refreshHp();
    await saveFcmToken();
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

  /// Уведомить слушателей об изменении данных извне (после claim ежедневки).
  void refreshUi() => notifyListeners();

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


  /// Аналитика воронки: события в коллекцию analytics (правила — только
  /// создание своих записей, чтение только владельцем проекта).
  static Future<void> logEvent(String event,
      [Map<String, dynamic> extra = const {}]) async {
    final id = FirebaseAuth.instance.currentUser?.uid;
    if (id == null) return;
    try {
      await FirebaseFirestore.instance.collection('analytics').add({
        'uid': id,
        'event': event,
        'ts': FieldValue.serverTimestamp(),
        ...extra,
      });
    } catch (_) {}
  }

  /// Журнал дохода (анти-чит): каждая выдача золота пишется
  /// в income_log. Править/удалять записи нельзя никому.
  static Future<void> logIncome(int amount, String source,
      {String? uid, String? playerName}) async {
    final id = uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (id == null || amount <= 0) return;
    try {
      final n = DateTime.now();
      final day =
          '${n.year}${n.month.toString().padLeft(2, '0')}${n.day.toString().padLeft(2, '0')}';
      await FirebaseFirestore.instance.collection('income_log').add({
        'uid': id,
        'name': playerName ?? '',
        'amount': amount,
        'source': source,
        'day': day,
        'created_at': FieldValue.serverTimestamp(),
      });
      await _reportIfSuspicious(id, playerName ?? '', amount, source, day);
    } catch (_) {}
  }

  /// Авто-жалоба: разовое начисление 5000+ золота попадает в reports,
  /// админ видит это на экране игроков и решает: ок / бан / откат.
  static Future<void> _reportIfSuspicious(String uid, String name,
      int amount, String source, String day) async {
    if (amount < 5000) return;
    try {
      await FirebaseFirestore.instance.collection('reports').add({
        'uid': uid,
        'name': name,
        'amount': amount,
        'source': source,
        'day': day,
        'reason': 'Крупное начисление: ' + amount.toString() + ' золота (' + source + ')',
        'status': 'new',
        'created_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  /// Проверка бана при входе: забаненным вход закрыт.
  static Future<void> enforceBan(String uid) async {
    try {
      final ban =
          await FirebaseFirestore.instance.collection('bans').doc(uid).get();
      if (ban.exists) {
        final reason = ban.data()?['reason']?.toString() ?? 'нарушение правил';
        await FirebaseAuth.instance.signOut();
        throw Exception('Твой аккаунт заблокирован: ' + reason);
      }
    } catch (e) {
      if (e.toString().contains('заблокирован')) rethrow;
      // не смогли проверить (сеть) — не блокируем вход
    }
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

  // --- Постоянное HP и реген вне боя ---
  // hp — текущее здоровье, hp_at — серверное время последнего пересчёта.
  // Как в БК: в бой выходишь с тем, что есть; проиграл — выходишь с 0.

  Duration _serverOffset = Duration.zero;
  bool _offsetSynced = false;

  Future<void> _syncServerOffset() async {
    if (_offsetSynced) return;
    _offsetSynced = true;
    final id = uid;
    if (id == null) return;
    try {
      final ref = FirebaseFirestore.instance.collection('users').doc(id);
      final before = DateTime.now();
      await ref.update({'_srv_ping': FieldValue.serverTimestamp()});
      final snap = await ref.get();
      final ts = snap.data()?['_srv_ping'];
      if (ts is Timestamp) _serverOffset = ts.toDate().difference(before);
    } catch (_) {}
  }

  DateTime _serverNow() => DateTime.now().add(_serverOffset);

  /// Максимальное HP: статы + шмот + баффы таверны.
  int get effectiveMaxHp {
    final stats = data?['stats'] as Map<String, dynamic>? ?? const {};
    final equipment = data?['equipment'] as Map<String, dynamic>? ?? const {};
    return CombatService.compute(stats: stats, equipment: equipment)
        .withTavernBuffs(CombatService.activeTavernBuffs(data))
        .maxHp;
  }

  /// Текущее HP с учётом регена на сейчас (без записи в Firestore).
  int get currentHp => CombatService.previewCurrentHp(
      data, effectiveMaxHp, _serverNow().millisecondsSinceEpoch);

  /// Дорегенить и записать hp/hp_at в документ (только если изменилось).
  Future<void> refreshHp() async {
    final id = uid;
    if (id == null || _data == null) return;
    await _syncServerOffset();
    await _scheduleHpFullReminder();
    final hp = currentHp;
    if ((_data!['hp'] as num?)?.toInt() == hp && _data!['hp_at'] != null) {
      return;
    }
    try {
      await FirebaseFirestore.instance.collection('users').doc(id).update({
        'hp': hp,
        'hp_at': FieldValue.serverTimestamp(),
      });
      applyData({
        ..._data!,
        'hp': hp,
        'hp_at': Timestamp.fromDate(_serverNow()),
      });
    } catch (_) {}
  }

  /// Итог PvE-боя: сколько HP осталось после боя (поражение — 0).
  Future<void> settleBattleHp(int hpAfter) async {
    final id = uid;
    if (id == null || _data == null) return;
    final v = hpAfter.clamp(0, effectiveMaxHp);
    try {
      await FirebaseFirestore.instance.collection('users').doc(id).update({
        'hp': v,
        'hp_at': FieldValue.serverTimestamp(),
      });
      applyData({
        ..._data!,
        'hp': v,
        'hp_at': Timestamp.fromDate(_serverNow()),
      });
      await _scheduleHpFullReminder();
    } catch (_) {}
  }

  /// Зелье вне боя: сначала дорегенить, потом прибавить и записать.
  Future<void> healByHp(int amount) async {
    final id = uid;
    if (id == null || _data == null || amount <= 0) return;
    await refreshHp();
    final v = (currentHp + amount).clamp(0, effectiveMaxHp);
    try {
      await FirebaseFirestore.instance.collection('users').doc(id).update({
        'hp': v,
        'hp_at': FieldValue.serverTimestamp(),
      });
      applyData({
        ..._data!,
        'hp': v,
        'hp_at': Timestamp.fromDate(_serverNow()),
      });
      await _scheduleHpFullReminder();
    } catch (_) {}
  }

  bool _fcmSubscribed = false;

  /// FCM-токен устройства в свой документ: серверные пуши (PvP) шлются на него.
  Future<void> saveFcmToken() async {
    final id = uid;
    if (id == null) return;
    try {
      final msg = FirebaseMessaging.instance;
      await msg.requestPermission(alert: true, badge: true, sound: true);
      final token = await msg.getToken();
      final tokens =
          ((data?['fcm_tokens'] as List<dynamic>?) ?? const [])
              .map((e) => e.toString())
              .toSet();
      if (token != null && token.isNotEmpty && !tokens.contains(token)) {
        await FirebaseFirestore.instance.collection('users').doc(id).update({
          'fcm_token': token,
          'fcm_tokens': FieldValue.arrayUnion([token]),
        });
        applyData({
          ...?data,
          'fcm_token': token,
          'fcm_tokens': [...tokens, token],
        });
      }
      if (!_fcmSubscribed) {
        _fcmSubscribed = true;
        msg.onTokenRefresh.listen((t) async {
          try {
            await FirebaseFirestore.instance.collection('users').doc(id).update({
              'fcm_token': t,
              'fcm_tokens': FieldValue.arrayUnion([t]),
            });
          } catch (_) {}
        });
      }
    } catch (_) {}
  }

  /// Момент полного HP пишется в документ (hp_full_at): серверный
  /// планировщик по нему шлёт пуш, даже когда игра полностью закрыта.
  /// Локальный пуш больше не ставим (дубль с серверным).
  Future<void> _scheduleHpFullReminder() async {
    final id = uid;
    if (id == null || _data == null) return;
    try {
      int? fullAt;
      final maxHp = effectiveMaxHp;
      if (maxHp > 0 && currentHp < maxHp) {
        fullAt = CombatService.hpFullAtMs(
            data, maxHp, _serverNow().millisecondsSinceEpoch);
      }
      // Серверу на будущее: момент полного HP в документе.
      final prev = (_data!['hp_full_at'] as num?)?.toInt();
      if (prev != fullAt) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(id)
            .update({'hp_full_at': fullAt});
        applyData({..._data!, 'hp_full_at': fullAt});
      }
      // Локально (Spark — серверный планировщик не работает):
      if (fullAt == null) {
        await PushNotify.instance.cancelHpFull();
      } else {
        await PushNotify.instance.scheduleHpFull(fullAt);
      }
    } catch (_) {}
  }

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

  /// Стакаться могут только расходники/лут/материалы. Экипировка — всегда
  /// отдельным экземпляром (у неё своя прочность и слот).
  static bool _stackableType(String? type) => type != 'equipment';

  static String? _stackProbe(Map<String, dynamic> entry) {
    final probe = Map<String, dynamic>.from(entry)..remove('quantity');
    try {
      return jsonEncode(probe);
    } catch (_) {
      return null;
    }
  }

  /// Добавляет предмет в инвентарь со стакованием: одинаковые не-экипировочные
  /// экземпляры (тот же id и те же поля, кроме quantity) сливаются в один слот.
  static List<dynamic> mergeIntoInventory(
      List<dynamic> inv, Map<String, dynamic> instance) {
    String type = instance['type']?.toString() ?? '';
    if (type.isEmpty) {
      type = ItemsCatalog.instance
              .itemById(instance['id']?.toString() ?? '')['type']
              ?.toString() ??
          'material';
    }
    final addQty = (instance['quantity'] as num?)?.toInt() ?? 1;
    if (!_stackableType(type)) {
      inv.add(instance);
      return inv;
    }
    final key = _stackProbe(instance);
    if (key == null) {
      inv.add(instance);
      return inv;
    }
    for (var i = 0; i < inv.length; i++) {
      final e = inv[i] as Map<String, dynamic>? ?? const {};
      if ((e['id']?.toString() ?? '') !=
          (instance['id']?.toString() ?? '')) {
        continue;
      }
      final eType = e['type']?.toString() ??
          ItemsCatalog.instance
              .itemById(e['id']?.toString() ?? '')['type']
              ?.toString() ??
          'material';
      if (!_stackableType(eType)) continue;
      if (_stackProbe(e) == key) {
        inv[i] = {
          ...e,
          'quantity': ((e['quantity'] as num?)?.toInt() ?? 1) + addQty,
        };
        return inv;
      }
    }
    inv.add({...instance, 'quantity': addQty});
    return inv;
  }

  Future<void> addInventoryItem(Map<String, dynamic> instance) async {
    final inv = mergeIntoInventory(
        List<dynamic>.from(inventory), instance);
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
      mergeIntoInventory(inv, instance);
      tx.update(ref, {
        'gold': FieldValue.increment(-gold),
        'rune': FieldValue.increment(-rune),
        'inventory': inv,
      });
      return true;
    });
    if (!ok || _data == null) return ok;
    final inv = mergeIntoInventory(
        List<dynamic>.from(inventory), instance);
    applyData({
      ..._data!,
      'gold': ((_data!['gold'] as num?)?.toInt() ?? 0) - gold,
      'rune': ((_data!['rune'] as num?)?.toInt() ?? 0) - rune,
      'inventory': inv,
    });
    return true;
  }

  /// Продажа одной транзакцией: убираем КОНКРЕТНЫЙ экземпляр (сравнение по
  /// содержимому без quantity — инвентарь мог синхронизироваться) + золото.
  /// Стак (quantity > 1) уменьшается на 1, а не продаётся целиком.
  Future<bool> sellItem(Map<String, dynamic> instance, int price) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    final key = _stackProbe(instance);
    if (key == null) return false;
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    final ok = await FirebaseFirestore.instance
        .runTransaction<bool>((tx) async {
      final snap = await tx.get(ref);
      final cur = snap.data() ?? const {};
      final inv = List<dynamic>.from(
          (cur['inventory'] as List<dynamic>?) ?? const []);
      var idx = -1;
      for (var i = 0; i < inv.length; i++) {
        final e = inv[i] as Map<String, dynamic>? ?? const {};
        if (_stackProbe(e) == key) { idx = i; break; }
      }
      if (idx < 0) return false;
      final entry =
          (inv[idx] as Map<String, dynamic>? ?? const {}).cast<String, dynamic>();
      final qty = (entry['quantity'] as num?)?.toInt() ?? 1;
      if (qty > 1) {
        inv[idx] = {...entry, 'quantity': qty - 1};
      } else {
        inv.removeAt(idx);
      }
      tx.update(ref, {
        'inventory': inv,
        'gold': FieldValue.increment(price),
      });
      return true;
    });
    if (ok) await logIncome(price, 'sell');
    if (!ok || _data == null) return ok;
    final inv = List<dynamic>.from(inventory);
    var idx = -1;
    for (var i = 0; i < inv.length; i++) {
      final e = inv[i] as Map<String, dynamic>? ?? const {};
      if (_stackProbe(e) == key) { idx = i; break; }
    }
    if (idx >= 0) {
      final entry =
          (inv[idx] as Map<String, dynamic>? ?? const {}).cast<String, dynamic>();
      final qty = (entry['quantity'] as num?)?.toInt() ?? 1;
      if (qty > 1) {
        inv[idx] = {...entry, 'quantity': qty - 1};
      } else {
        inv.removeAt(idx);
      }
    }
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
    // Сначала пробуем серверную функцию (анти-чит): сервер сам клампит
    // значения, считает ивент-множители и пишет транзакцией. Если функции
    // ещё нет (не задеплоена) или связь оборвалась — работаем по-старому.
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('claimBattleReward');
      final res = await callable
          .call({'gold': gold, 'exp': exp, 'victory': victory})
          .timeout(const Duration(seconds: 15));
      final d = (res.data as Map?)?.cast<String, dynamic>() ?? const {};
      final serverResult = BattleRewardResult(
        goldGained: (d['goldGained'] as num?)?.toInt() ?? 0,
        expGained: (d['expGained'] as num?)?.toInt() ?? 0,
        levelBefore: (d['levelBefore'] as num?)?.toInt() ?? 1,
        levelAfter: (d['levelAfter'] as num?)?.toInt() ?? 1,
        statPointsGained: (d['statPointsGained'] as num?)?.toInt() ?? 0,
      );
      if (_data != null) {
        final stats = Map<String, dynamic>.from(
            _data!['stats_pvp'] as Map<String, dynamic>? ?? const {});
        stats['monsters'] =
            ((stats['monsters'] as num?)?.toInt() ?? 0) + (victory ? 1 : 0);
        stats['earned'] = ((stats['earned'] as num?)?.toInt() ?? 0) +
            (victory ? serverResult.goldGained : 0);
        applyData({
          ..._data!,
          'gold': serverResult.goldGained + ((_data!['gold'] as num?)?.toInt() ?? 0),
          'exp': serverResult.expGained + ((_data!['exp'] as num?)?.toInt() ?? 0),
          'level': serverResult.levelAfter,
          'stat_points': ((_data!['stat_points'] as num?)?.toInt() ?? 0) +
              serverResult.statPointsGained,
          'stats_pvp': stats,
        });
      }
      await PlayerRepository.logIncome(serverResult.goldGained, 'battle', playerName: name);
      return serverResult;
    } catch (_) {
      // фолбэк: локальная транзакция ниже
    }

    final db = FirebaseFirestore.instance;
    final ref = db.collection('users').doc(uid);

    // Ивенты (выходные x2 опыт, час золота и т.д.) умножают награду.
    final evMult = EventService.instance.multipliers();
    // Анти-чит (пока нет сервера): клиент прислал награду — клампим
    // разовое начисление и ограничиваем число оплаченных боёв в день.
    final clampedGold = gold > 1000 ? 1000 : (gold < 0 ? 0 : gold);
    final clampedExp = exp > 1000 ? 1000 : (exp < 0 ? 0 : exp);
    final nowDt = DateTime.now();
    final battleDay =
        '${nowDt.year}${nowDt.month.toString().padLeft(2, '0')}${nowDt.day.toString().padLeft(2, '0')}';
    try {
      final pre = await ref.get();
      final preData = pre.data() ?? const {};
      if (preData['battle_day']?.toString() == battleDay &&
          ((preData['battle_count'] as num?)?.toInt() ?? 0) >= 50) {
        return const BattleRewardResult(
            goldGained: 0,
            expGained: 0,
            levelBefore: 1,
            levelAfter: 1,
            statPointsGained: 0);
      }
    } catch (_) {}
    final goldMult = (clampedGold * evMult.gold).round();
    final expMult = (clampedExp * evMult.exp).round();

    final result = await db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final current = snap.data() ?? const {};
      final levelBefore = (current['level'] as num?)?.toInt() ?? 1;
      final oldExp = (current['exp'] as num?)?.toInt() ?? 0;
      final newExp = oldExp + expMult;
      final levelAfter = 1 + newExp ~/ kExpPerLevel;
      final statGain = levelAfter > levelBefore ? (levelAfter - levelBefore) * 3 : 0;

      final sameDay = current['battle_day']?.toString() == battleDay;
      tx.update(ref, {
        'gold': FieldValue.increment(goldMult),
        'exp': newExp,
        'battle_day': battleDay,
        'battle_count': (sameDay
                ? ((current['battle_count'] as num?)?.toInt() ?? 0)
                : 0) +
            1,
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

    await PlayerRepository.logIncome(result.goldGained, 'battle', playerName: name);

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
