import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'battle_engine.dart';
import 'combat_service.dart';
import 'player_repository.dart';

/// === АРЕНА (PvP) ===
///
/// Модель данных в Firestore:
///  arena/{uid}            — кто стоит в арене ({name, level, rating, since})
///  pvp_challenges/{id}    — вызов на бой ({from_uid, to_uid, status, bet})
///  pvp_battles/{id}       — сам бой
///
/// Раунды считаются детерминированно: оба клиента по одинаковому seed
/// получают одинаковый результат, в Firestore пишет только один (транзакция).
class PvpService {
  PvpService._();
  static final PvpService instance = PvpService._();

  static const int turnSeconds = 60;
  static const int ratingWin = 25;
  static const int ratingLose = 15;

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  Timer? _arenaHeartbeat;

  // --- Серверное время для дедлайнов ходов (не зависит от часов устройства) ---
  Duration _serverOffset = Duration.zero;
  bool _offsetSynced = false;

  int serverNowMs() =>
      DateTime.now().add(_serverOffset).millisecondsSinceEpoch;

  Future<void> syncOffset() async {
    if (_offsetSynced) return;
    _offsetSynced = true;
    final uid = PlayerRepository.instance.uid;
    if (uid == null) return;
    try {
      final ref = _db.collection('users').doc(uid);
      final before = DateTime.now();
      await ref.update({'_srv_ping': FieldValue.serverTimestamp()});
      final snap = await ref.get();
      final ts = snap.data()?['_srv_ping'];
      if (ts is Timestamp) _serverOffset = ts.toDate().difference(before);
    } catch (_) {}
  }

  // ─── ПРИСУТСТВИЕ В АРЕНЕ ─────────────────────────────────────────────

  Future<void> enterArena() async {
    final player = PlayerRepository.instance;
    final uid = player.uid;
    if (uid == null) return;
    await player.replaceField('in_arena', true);
    player.applyData({...?player.data, 'in_arena': true});
    await _db.collection('arena').doc(uid).set({
      'name': player.name,
      'level': player.level,
      'rating': myRating,
      'since': DateTime.now().millisecondsSinceEpoch,
    });
    // Сердцебиение: пока стоим в арене, обновляем since, чтобы список
    // не показывал тех, кто давно закрыл игру (см. фильтр в arenaPlayers).
    _arenaHeartbeat?.cancel();
    _arenaHeartbeat = Timer.periodic(const Duration(seconds: 60), (_) async {
      try {
        await _db.collection('arena').doc(uid).update({
          'since': DateTime.now().millisecondsSinceEpoch,
        });
      } catch (_) {}
    });
  }

  Future<void> leaveArena() async {
    _arenaHeartbeat?.cancel();
    final player = PlayerRepository.instance;
    final uid = player.uid;
    if (uid == null) return;
    await player.replaceField('in_arena', false);
    player.applyData({...?player.data, 'in_arena': false});
    try {
      await _db.collection('arena').doc(uid).delete();
    } catch (_) {}
  }

  bool get inArena =>
      (PlayerRepository.instance.data?['in_arena'] as bool?) == true;

  int get myRating =>
      (PlayerRepository.instance.data?['rating'] as num?)?.toInt() ?? 1000;

  // ─── ВЫЗОВ НА БОЙ ────────────────────────────────────────────────────

  Future<String?> challenge(String toUid, Map<String, dynamic> toDoc,
      {required int bet}) async {
    final player = PlayerRepository.instance;
    final uid = player.uid;
    if (uid == null || uid == toUid) return null;
    if (bet < 0) return null;
    if (player.currentHp <= 0) return null; // обессилен — сначала реген или зелье
    try {
      // Ставка уходит в эскроу сразу: списание и создание вызова — одной
      // транзакцией. Не хватило золота — вызов не создаётся.
      // Возврат зависших вызовов: мои pending старше 10 минут — рефанд.
      // Запрос делаем ДО транзакции (запросы внутри транзакций запрещены),
      // а проверку и возврат — уже внутри, по одному документу.
      final stale = await _db
          .collection('pvp_challenges')
          .where('from_uid', isEqualTo: uid)
          .where('status', isEqualTo: 'pending')
          .limit(5)
          .get();
      final staleList = stale.docs
          .map((d) => MapEntry(d.id, (d.data()['bet'] as num?)?.toInt() ?? 0))
          .toList();
      return await _db.runTransaction<String?>((tx) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        for (final e in staleList) {
          final dref = _db.collection('pvp_challenges').doc(e.key);
          final ds = await tx.get(dref);
          final c = ds.data();
          if (c == null || c['status']?.toString() != 'pending') continue;
          final created = c['created_at'] as Timestamp?;
          final isOld = created == null ||
              nowMs - created.toDate().millisecondsSinceEpoch >
                  10 * 60 * 1000;
          if (!isOld) continue;
          if (e.value > 0) {
            tx.update(_db.collection('users').doc(uid),
                {'gold': FieldValue.increment(e.value)});
          }
          tx.update(dref, {'status': 'expired'});
        }
        final userRef = _db.collection('users').doc(uid);
        final snap = await tx.get(userRef);
        final haveGold = (snap.data()?['gold'] as num?)?.toInt() ?? 0;
        if (haveGold < bet) return null;
        if (bet > 0) {
          tx.update(userRef, {'gold': FieldValue.increment(-bet)});
        }
        final ref = _db.collection('pvp_challenges').doc();
        tx.set(ref, {
          'from_uid': uid,
          'from_name': player.name,
          'from_level': player.level,
          'from_rating': myRating,
          'to_uid': toUid,
          'to_name': toDoc['name']?.toString() ?? '???',
          'to_level': (toDoc['level'] as num?)?.toInt() ?? 1,
          'bet': bet,
          'escrowed': bet > 0,
          'status': 'pending',
          'created_at': FieldValue.serverTimestamp(),
        });
        return ref.id;
      });
    } catch (_) {
      return null;
    }
  }

  /// true — вызов реально принят (только тогда вызывающий экран создаёт бой).
  /// false — отклонён/не принят внутри транзакции (нет золота, 0 HP, протух).
  Future<bool> respondChallenge(String challengeId, bool accept) async {
    final myUid = PlayerRepository.instance.uid;
    if (myUid == null) return false;
    final ref = _db.collection('pvp_challenges').doc(challengeId);
    var accepted = false;
    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final c = snap.data();
      if (c == null || c['status']?.toString() != 'pending') return;
      if (c['to_uid']?.toString() != myUid) return;
      final bet = (c['bet'] as num?)?.toInt() ?? 0;
      final fromUid = c['from_uid']?.toString() ?? '';
      if (accept) {
        // Обессиленному бой не начинаем: отказ + возврат ставки вызвавшему.
        final us0 = await tx.get(_db.collection('users').doc(myUid));
        final uData = us0.data() ?? const <String, dynamic>{};
        final uStats = uData['stats'] as Map<String, dynamic>? ?? const {};
        final uEquip =
            uData['equipment'] as Map<String, dynamic>? ?? const {};
        final uMax = CombatService.compute(stats: uStats, equipment: uEquip)
            .withTavernBuffs(CombatService.activeTavernBuffs(uData))
            .maxHp;
        final uHp = CombatService.previewCurrentHp(
            uData, uMax, DateTime.now().millisecondsSinceEpoch);
        if (uHp <= 0) {
          if (bet > 0 && fromUid.isNotEmpty) {
            tx.update(_db.collection('users').doc(fromUid),
                {'gold': FieldValue.increment(bet)});
          }
          tx.update(ref, {'status': 'declined'});
          return;
        }
      }
      if (accept && bet > 0) {
        // Принимающий тоже вносит ставку в эскроу. Не хватило — автоотказ.
        final userRef = _db.collection('users').doc(myUid);
        final us = await tx.get(userRef);
        final haveGold = (us.data()?['gold'] as num?)?.toInt() ?? 0;
        if (haveGold < bet) {
          if (fromUid.isNotEmpty) {
            tx.update(_db.collection('users').doc(fromUid),
                {'gold': FieldValue.increment(bet)});
          }
          tx.update(ref, {'status': 'declined'});
          return;
        }
        tx.update(userRef, {'gold': FieldValue.increment(-bet)});
      }
      if (!accept && bet > 0 && fromUid.isNotEmpty) {
        // Отказ — возвращаем ставку вызвавшему.
        tx.update(_db.collection('users').doc(fromUid),
            {'gold': FieldValue.increment(bet)});
      }
      tx.update(ref, {'status': accept ? 'accepted' : 'declined'});
      accepted = accept;
    });
    return accepted;
  }

  /// Живой поток вызовов, адресованных мне (их надо принять/отклонить).
  Stream<QuerySnapshot<Map<String, dynamic>>> incomingChallenges() => _db
      .collection('pvp_challenges')
      .where('to_uid', isEqualTo: PlayerRepository.instance.uid)
      .where('status', isEqualTo: 'pending')
      .snapshots()
      .handleError((_) {});

  /// Живой поток МОИХ вызовов (вижу ответы: принял/отклонён).
  Stream<QuerySnapshot<Map<String, dynamic>>> myOutgoingChallenges() => _db
      .collection('pvp_challenges')
      .where('from_uid', isEqualTo: PlayerRepository.instance.uid)
      .snapshots()
      .handleError((_) {});

  /// Список бойцов в арене.
  Stream<List<MapEntry<String, Map<String, dynamic>>>> arenaPlayers() => _db
      .collection('arena')
      .snapshots()
      .map((s) {
        // Только свежие presence: heartbeat раз в минуту, старше 3 минут — призрак.
        final cutoff = DateTime.now().millisecondsSinceEpoch - 3 * 60 * 1000;
        return [
          for (final d in s.docs)
            if (((d.data()['since'] as num?)?.toInt() ?? 0) > cutoff)
              MapEntry(d.id, Map<String, dynamic>.from(d.data())),
        ];
      })
      .handleError((_) => <MapEntry<String, Map<String, dynamic>>>[]);

  // ─── БОЙ ─────────────────────────────────────────────────────────────

  Map<String, dynamic> _myCombatSnapshot() {
    final player = PlayerRepository.instance;
    final stats = player.data?['stats'] as Map<String, dynamic>? ?? const {};
    final equipment =
        (player.data?['equipment'] as Map<String, dynamic>?) ?? const {};
    final c = CombatService.compute(stats: stats, equipment: equipment)
        .withTavernBuffs(CombatService.activeTavernBuffs(player.data));
    return {
      'name': player.name,
      'level': player.level,
      'attack': c.attack,
      'defense': c.defense,
      'maxHp': c.maxHp,
      'hp': player.currentHp > c.maxHp ? c.maxHp : player.currentHp,
      'regen': CombatService.tavernRegenPerRound(player.data),
      'critChance': c.critChance,
      'critDamage': c.critDamage,
      'evasion': c.evasion,
      'dualWield': c.dualWield,
      'look': player.data?['look']?.toString() ?? '',
      'equipment': equipment,
      'rating': myRating,
    };
  }

  Map<String, dynamic> _combatFromUserDoc(Map<String, dynamic> user) {
    final stats = user['stats'] as Map<String, dynamic>? ?? const {};
    final equipment = (user['equipment'] as Map<String, dynamic>?) ?? const {};
    final c = CombatService.compute(stats: stats, equipment: equipment)
        .withTavernBuffs(CombatService.activeTavernBuffs(user));
    return {
      'name': ((user['name']?.toString() ?? '').isNotEmpty)
          ? user['name'].toString()
          : 'Противник',
      'level': (user['level'] as num?)?.toInt() ?? 1,
      'attack': c.attack,
      'defense': c.defense,
      'maxHp': c.maxHp,
      'hp': CombatService.previewCurrentHp(
          user, c.maxHp, DateTime.now().millisecondsSinceEpoch),
      'regen': CombatService.tavernRegenPerRound(user),
      'critChance': c.critChance,
      'critDamage': c.critDamage,
      'evasion': c.evasion,
      'dualWield': c.dualWield,
      'look': user['look']?.toString() ?? '',
      'equipment': equipment,
      'rating': (user['rating'] as num?)?.toInt() ?? 1000,
    };
  }

  /// Создаёт документ боя (тот, кто ПРИНЯЛ вызов, создаёт бой).
  Future<String?> createBattle(Map<String, dynamic> challenge) async {
    final player = PlayerRepository.instance;
    final myUid = player.uid;
    final fromUid = challenge['from_uid']?.toString() ?? '';
    if (myUid == null || fromUid.isEmpty) return null;

    // Бой создаёт только принявший и только если вызов ещё accepted:
    // защита от создания боя после внутреннего отказа (нет золота / 0 HP)
    // и от дублей при повторных срабатываниях.
    await syncOffset();
    final challengeId = challenge['id']?.toString() ?? '';
    if (challengeId.isNotEmpty) {
      try {
        final cs =
            await _db.collection('pvp_challenges').doc(challengeId).get();
        if (cs.data()?['status']?.toString() != 'accepted') return null;
        final existing = await findBattleByChallenge(challengeId);
        if (existing != null) return existing.key;
      } catch (_) {}
    }

    // Читаем статы/шмот вызвавшего — обоим рисуется кукла со шмотом.
    Map<String, dynamic> foeCombat;
    try {
      final foeDoc = await _db.collection('users').doc(fromUid).get();
      foeCombat = _combatFromUserDoc(foeDoc.data() ?? const {});
    } catch (_) {
      foeCombat = _combatFromUserDoc(const {});
    }

    final now = serverNowMs();
    final battle = {
      'challenge_id': challengeId,
      'ps': [fromUid, myUid], // ps[0] бьёт первым в чётных раундах
      'combat': {
        fromUid: foeCombat,
        myUid: _myCombatSnapshot(),
      },
      'bet': (challenge['bet'] as num?)?.toInt() ?? 0,
      'escrow': ((challenge['bet'] as num?)?.toInt() ?? 0) > 0
          ? <String, dynamic>{
              fromUid: (challenge['bet'] as num?)?.toInt() ?? 0,
              myUid: (challenge['bet'] as num?)?.toInt() ?? 0,
            }
          : const <String, dynamic>{},
      'round': 0,
      'round_seed': Random().nextInt(1 << 31),
      'status': 'active',
      'winner': null,
      'turn_deadline': now + turnSeconds * 1000,
      'sels': <String, dynamic>{},
      'ready': <String, bool>{},
      'log': [
        {
          't': now,
          'k': 'info',
          's': '⚔️ PvP! ${foeCombat['name']} против ${player.name}!',
        },
        {
          't': now,
          'k': 'info',
          's': 'Атака — 1 зона, защита — 2 зоны. На ход 60 секунд.',
        },
      ],
      'created_at': FieldValue.serverTimestamp(),
    };
    final ref = await _db.collection('pvp_battles').add(battle);
    return ref.id;
  }

  /// Публикует мой выбор зон + готовность.
  Future<void> submitSelection({
    required String battleId,
    required String uid,
    required int round,
    required String atk,
    String atk2 = '',
    required Set<String> def,
  }) async {
    final ref = _db.collection('pvp_battles').doc(battleId);
    await ref.set({
      'sels.$uid': {
        'r': round,
        'atk': atk,
        if (atk2.isNotEmpty) 'atk2': atk2,
        'def': def.toList(),
      },
      'ready.$uid': true,
    }, SetOptions(merge: true));
  }

  /// Пытается рассчитать раунд — транзакцией, чтобы оба клиента
  /// не записали разный результат. true — расчёт прошёл (не важно кто).
  Future<bool> resolveIfReady(String battleId, String myUid) async {
    await syncOffset();
    final ref = _db.collection('pvp_battles').doc(battleId);
    var resolved = false;
    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;
      final b = snap.data()!;
      if (b['status']?.toString() != 'active') return;
      final ps = List<String>.from(b['ps'] as List<dynamic>);
      if (ps.length < 2 || !ps.contains(myUid)) return;
      final ready = Map<String, dynamic>.from(
          b['ready'] as Map<String, dynamic>? ?? const {});
      final now = serverNowMs();
      final deadline = (b['turn_deadline'] as num?)?.toInt() ?? 0;

      final bothReady = ready[ps[0]] == true && ready[ps[1]] == true;
      final timeout = deadline > 0 && now > deadline;
      if (!bothReady && !timeout) return;

      final combatMap = Map<String, dynamic>.from(
          b['combat'] as Map<String, dynamic>? ?? const {});
      final selsRaw = Map<String, dynamic>.from(
          b['sels'] as Map<String, dynamic>? ?? const {});

      final statsOf = <String, Map<String, dynamic>>{};
      for (final uid in ps) {
        statsOf[uid] = Map<String, dynamic>.from(
            combatMap[uid] as Map<String, dynamic>? ?? const {});
      }

      final sels = <String, Map<String, dynamic>>{};
      final parts = attackParts.keys.toList();
      final seed = (b['round_seed'] as num?)?.toInt() ?? 1;
      final curRound = (b['round'] as num?)?.toInt() ?? 0;
      for (final uid in ps) {
        final raw = selsRaw[uid];
        final selMap =
            raw is Map ? Map<String, dynamic>.from(raw) : null;
        final selRound = (selMap?['r'] as num?)?.toInt();
        // Поздний сабмит прошлого раунда не должен уезжать в следующий;
        // старые бои без поля r принимаем как раньше (совместимость).
        if (selMap != null && (selRound == null || selRound == curRound)) {
          sels[uid] = selMap;
        } else {
          // Молчун (время вышло) — случайный удар, защиты нет (пропуск, как в БК).
          final idx = ps.indexOf(uid);
          sels[uid] = {
            'atk': parts[Random(seed + idx).nextInt(parts.length)],
            'def': <String>[],
          };
        }
      }

      var round = (b['round'] as num?)?.toInt() ?? 0;
      final log = (b['log'] as List<dynamic>? ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      final rng = Random(seed);
      final first = ps[round % 2];
      final second = ps[(round + 1) % 2];
      // Боевой реген (гимн): в начале раунда оба восстанавливают HP.
      for (final uid in ps) {
        final st = statsOf[uid];
        if (st == null) continue;
        final cur = (st['hp'] as num?)?.toInt() ?? 0;
        final mx = (st['maxHp'] as num?)?.toInt() ?? 0;
        final rg = (st['regen'] as num?)?.toInt() ?? 0;
        if (cur > 0 && rg > 0 && cur < mx) {
          final healed = min(rg, mx - cur);
          st['hp'] = cur + healed;
          log.add({
            't': now,
            'k': 'info',
            's': '💚 ${st['name'] ?? '?'}: +$healed HP',
          });
        }
      }
      final firstSkips = sels[first]?['skip'] == true;
      final secondSkips = sels[second]?['skip'] == true;
      if (firstSkips) {
        log.add({
          't': now,
          'k': 'info',
          's': '🧪 ${statsOf[first]?['name'] ?? '?'} использовал зелье и пропустил атаку',
        });
      }
      if (secondSkips) {
        log.add({
          't': now,
          'k': 'info',
          's': '🧪 ${statsOf[second]?['name'] ?? '?'} использовал зелье и пропустил атаку',
        });
      }
      if (!firstSkips) {
        _strike(
          rng: rng,
          atkUid: first,
          defUid: second,
          sels: sels,
          statsOf: statsOf,
          log: log,
          power: 1.0,
          secondWeapon: false,
        );
        // Второе оружие: добивающий удар, только если оба ещё живы.
        if (sels[first]?['atk2'] is String &&
            (sels[first]?['atk2'] as String).isNotEmpty &&
            _alive(statsOf, first) &&
            _alive(statsOf, second)) {
          _strike(
            rng: rng,
            atkUid: first,
            defUid: second,
            sels: sels,
            statsOf: statsOf,
            log: log,
            power: 0.65,
            secondWeapon: true,
          );
        }
      }
      if (!secondSkips && _alive(statsOf, first) && _alive(statsOf, second)) {
        _strike(
          rng: rng,
          atkUid: second,
          defUid: first,
          sels: sels,
          statsOf: statsOf,
          log: log,
          power: 1.0,
          secondWeapon: false,
        );
        if (sels[second]?['atk2'] is String &&
            (sels[second]?['atk2'] as String).isNotEmpty &&
            _alive(statsOf, first) &&
            _alive(statsOf, second)) {
          _strike(
            rng: rng,
            atkUid: second,
            defUid: first,
            sels: sels,
            statsOf: statsOf,
            log: log,
            power: 0.65,
            secondWeapon: true,
          );
        }
      }

      round++;
      resolved = true;

      String? winner;
      if (!_alive(statsOf, ps[0]) || !_alive(statsOf, ps[1])) {
        winner = !_alive(statsOf, ps[0]) ? ps[1] : ps[0];
        log.add({
          't': now,
          'k': 'result',
          's':
              '🏆 ПОБЕДА: ${statsOf[winner]?['name'] ?? '?'}! Бой завершён ($round раундов).',
        });
      }

      final update = <String, dynamic>{
        'combat': {ps[0]: statsOf[ps[0]], ps[1]: statsOf[ps[1]]},
        'sels': <String, dynamic>{},
        'ready': <String, bool>{},
        'round': round,
        'round_seed': (seed * 1103515245 + 12345) % (1 << 31),
        'log': log.length > 80 ? log.sublist(log.length - 80) : log,
        'last_resolved': now,
      };
      if (winner != null) {
        update['status'] = 'finished';
        update['winner'] = winner;
        update['turn_deadline'] = 0;
      } else {
        update['turn_deadline'] = now + turnSeconds * 1000;
      }
      tx.update(ref, update);
    });
    return resolved;
  }

  bool _alive(Map<String, Map<String, dynamic>> statsOf, String uid) =>
      ((statsOf[uid]?['hp'] as num?)?.toInt() ?? 0) > 0;

  /// Один удар: как в BattleEngine — уклон / блок 25% / крит (пробивает) / обычный.
  void _strike({
    required Random rng,
    required String atkUid,
    required String defUid,
    required Map<String, Map<String, dynamic>> sels,
    required Map<String, Map<String, dynamic>> statsOf,
    required List<Map<String, dynamic>> log,
    required double power,
    required bool secondWeapon,
  }) {
    final a = statsOf[atkUid];
    final d = statsOf[defUid];
    if (a == null || d == null) return;
    if (((a['hp'] as num?)?.toInt() ?? 0) <= 0) return;
    if (((d['hp'] as num?)?.toInt() ?? 0) <= 0) return;
    final sel = Map<String, dynamic>.from(sels[atkUid] ?? const {});
    final part =
        (secondWeapon ? (sel['atk2'] ?? sel['atk']) : (sel['atk'] ?? 'chest'))
            .toString();
    final defSel = Map<String, dynamic>.from(sels[defUid] ?? const {});
    final defZones = ((defSel['def'] as List?) ?? const [])
        .map((e) => e.toString())
        .toSet();

    final t = DateTime.now().millisecondsSinceEpoch;
    final atkName = a['name']?.toString() ?? '?';
    final defName = d['name']?.toString() ?? '?';
    final zone = attackPartNames[part]?.toLowerCase() ?? 'грудь';
    final note = secondWeapon ? ' вторым оружием' : '';

    // Уклонение.
    if (rng.nextDouble() * 100 < ((d['evasion'] as num?)?.toDouble() ?? 5)) {
      log.add({
        't': t,
        'k': 'dodge',
        's': '💨 $defName увернулся от удара$note $atkName в $zone.',
      });
      return;
    }
    final crit =
        rng.nextDouble() * 100 < ((a['critChance'] as num?)?.toDouble() ?? 5);
    var dmg = ((a['attack'] as num).toDouble() - ((d['defense'] as num?)?.toDouble() ?? 0) / 2) *
        (attackParts[part] ?? 1.0) *
        power *
        (0.85 + rng.nextDouble() * 0.25);
    if (crit) {
      dmg *= ((a['critDamage'] as num?)?.toDouble() ?? 150) / 100;
    }
    final blocked = !crit && defZones.contains(part);
    if (blocked) {
      dmg = max(1, (dmg * 0.25).round().toDouble());
      log.add({
        't': t,
        'k': 'block',
        's':
            '🛡 $defName заблокировал удар$note $atkName в $zone: −${dmg.round()} HP',
      });
    } else if (crit) {
      log.add({
        't': t,
        'k': 'crit',
        's': '💥 КРИТ! $atkName пробивает$note $defName в $zone: −${dmg.round()} HP',
      });
    } else {
      log.add({
        't': t,
        'k': 'damage',
        's': '🔥 $atkName бьёт$note в $zone $defName: −${dmg.round()} HP',
      });
    }
    d['hp'] = max(0, ((d['hp'] as num?)?.toInt() ?? 0) - dmg.round());
  }

  /// Ищет уже созданный бой по вызову: (id боя, статус) или null.
  /// Бой создаёт принявший; вызвавший только находит его здесь.
  Future<MapEntry<String, String>?> findBattleByChallenge(
      String challengeId) async {
    if (challengeId.isEmpty) return null;
    try {
      final q = await _db
          .collection('pvp_battles')
          .where('challenge_id', isEqualTo: challengeId)
          .limit(1)
          .get();
      if (q.docs.isEmpty) return null;
      final d = q.docs.first;
      return MapEntry(d.id, d.data()['status']?.toString() ?? '');
    } catch (_) {
      return null;
    }
  }

  /// Дозабор наград за завершённые мои бои (заодно пишется остаток HP):
  /// закрыл игру до финиша — награда не потеряна.
  Future<void> claimFinishedBattles() async {
    final uid = PlayerRepository.instance.uid;
    if (uid == null) return;
    try {
      final userSnap = await _db.collection('users').doc(uid).get();
      final claimed = Map<String, dynamic>.from(
          userSnap.data()?['pvp_rewarded'] as Map<dynamic, dynamic>? ??
              const {});
      final snap = await _db
          .collection('pvp_battles')
          .where('ps', arrayContains: uid)
          .where('status', isEqualTo: 'finished')
          .limit(10)
          .get();
      for (final d in snap.docs) {
        if (claimed[d.id] == true) continue;
        await grantRewards(d.id);
      }
    } catch (_) {}
  }

  /// Чистка брошенных вызовов старше 10 минут: pending — возврат ставки
  /// вызвавшему; accepted без созданного боя — возврат обоим.
  Future<void> sweepAbandonedChallenges() async {
    await syncOffset();
    final uid = PlayerRepository.instance.uid;
    if (uid == null) return;
    try {
      final nowMs = serverNowMs();
      final mine = await _db
          .collection('pvp_challenges')
          .where('from_uid', isEqualTo: uid)
          .limit(20)
          .get();
      for (final d in mine.docs) {
        final c = d.data();
        final status = c['status']?.toString() ?? '';
        if (status != 'pending' && status != 'accepted') continue;
        final created = c['created_at'] as Timestamp?;
        if (created == null) continue;
        if (nowMs - created.toDate().millisecondsSinceEpoch <=
            10 * 60 * 1000) {
          continue;
        }
        if (status == 'accepted') {
          final battle = await findBattleByChallenge(d.id);
          if (battle != null) continue;
        }
        final bet = (c['bet'] as num?)?.toInt() ?? 0;
        final toUid = c['to_uid']?.toString() ?? '';
        await _db.runTransaction((tx) async {
          final ref = _db.collection('pvp_challenges').doc(d.id);
          final s = await tx.get(ref);
          if (s.data()?['status']?.toString() != status) return;
          if (bet > 0) {
            tx.update(_db.collection('users').doc(uid),
                {'gold': FieldValue.increment(bet)});
            if (status == 'accepted' && toUid.isNotEmpty && toUid != uid) {
              tx.update(_db.collection('users').doc(toUid),
                  {'gold': FieldValue.increment(bet)});
            }
          }
          tx.update(ref, {'status': 'expired'});
        });
      }
    } catch (_) {}
  }

  // ─── НАГРАДЫ ПОСЛЕ БОЯ ───────────────────────────────────────────────

  /// Выдаёт награду за завершённый бой. ОДНА транзакция: пометка
  /// «получено», рейтинг, ставка, опыт/уровень — атомарно, двойная
  /// выдача и создание золота из воздуха невозможны.
  Future<String> grantRewards(String battleId) async {
    final player = PlayerRepository.instance;
    var pvpGold = 0;
    try {
      final myUid = player.uid ?? '';
      if (myUid.isEmpty) return 'no';
      final userRef = _db.collection('users').doc(myUid);
      final result = await _db.runTransaction<String>((tx) async {
        final userSnap = await tx.get(userRef);
        final user = userSnap.data() ?? const <String, dynamic>{};
        final claimed = Map<String, dynamic>.from(
            user['pvp_rewarded'] as Map<dynamic, dynamic>? ?? const {});
        if (claimed[battleId] == true) return 'already';
        final bSnap =
            await tx.get(_db.collection('pvp_battles').doc(battleId));
        final b = bSnap.data();
        if (b == null || b['status']?.toString() != 'finished') return 'no';
        final winner = b['winner']?.toString() ?? '';
        if (winner.isEmpty) return 'no';
        final ps = (b['ps'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        final foeUid = ps.firstWhere((u) => u != myUid, orElse: () => myUid);
        final combat = Map<String, dynamic>.from(
            b['combat'] as Map<dynamic, dynamic>? ?? const {});
        final foeStats = Map<String, dynamic>.from(
            combat[foeUid] as Map<dynamic, dynamic>? ?? const {});
        final foeLevel = (foeStats['level'] as num?)?.toInt() ?? 1;
        final bet = (b['bet'] as num?)?.toInt() ?? 0;
        final escrow = Map<String, dynamic>.from(
            b['escrow'] as Map<dynamic, dynamic>? ?? const {});
        final iWon = winner == myUid;

        final curRating = (user['rating'] as num?)?.toInt() ?? 1000;
        final newRating = curRating + (iWon ? ratingWin : -ratingLose);
        final levelBefore = (user['level'] as num?)?.toInt() ?? 1;
        final oldExp = (user['exp'] as num?)?.toInt() ?? 0;
        final exp = iWon ? 20 + foeLevel * 6 : 8 + foeLevel * 2;
        final newExp = oldExp + exp;
        final levelAfter = 1 + newExp ~/ kExpPerLevel;
        final statGain =
            levelAfter > levelBefore ? (levelAfter - levelBefore) * 3 : 0;

        // Ставка. Новые бои: обе стороны внесли ставку в эскроу заранее —
        // победитель забирает свою ставку назад + приз (2×bet).
        // У проигравшего золото списано при вызове/приёме вызова.
        var goldDelta = 0;
        if (bet > 0) {
          goldDelta = escrow.isNotEmpty
              ? (iWon ? bet * 2 : 0)
              : (iWon ? bet : -bet);
        }
        pvpGold = goldDelta;
        claimed[battleId] = true;
        final upd = <String, dynamic>{
          'rating': newRating,
          'gold': FieldValue.increment(goldDelta),
          'exp': newExp,
          'level': levelAfter,
          'stat_points': FieldValue.increment(statGain),
          'pvp_rewarded': claimed,
          'stats_pvp.pvp_wins': FieldValue.increment(iWon ? 1 : 0),
          'stats_pvp.earned': FieldValue.increment(iWon ? goldDelta : 0),
        };
        // Постоянное HP: остаток из снапшота боя пишется в той же
        // транзакции, что и награды (проигравший там уже с 0).
        final myStats = Map<String, dynamic>.from(
            combat[myUid] as Map<dynamic, dynamic>? ?? const {});
        if (myStats.isNotEmpty) {
          final myMax = (myStats['maxHp'] as num?)?.toInt() ?? 0;
          var myHp = (myStats['hp'] as num?)?.toInt() ?? 0;
          if (myHp < 0) myHp = 0;
          if (myMax > 0 && myHp > myMax) myHp = myMax;
          upd['hp'] = myHp;
          upd['hp_at'] = FieldValue.serverTimestamp();
        }
        tx.update(userRef, upd);
        return iWon ? 'win' : 'lose';
      });
      if (pvpGold > 0) {
        await PlayerRepository.logIncome(pvpGold, 'pvp');
      }
      final fresh = await userRef.get();
      player.applyData(fresh.data());
      return result;
    } catch (_) {
      return 'error';
    }
  }
}
