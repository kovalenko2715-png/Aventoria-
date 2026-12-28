
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Гильдии: коллекция `guilds` (doc id = название в нижнем регистре),
/// у игрока в `users` поля `guild_id` / `guild_name` / `guild_role`.
/// Все операции изменения состава — транзакции, двойной вход невозможен.
class GuildService {
  GuildService._();
  static final GuildService instance = GuildService._();

  static const int maxMembers = 30;

  /// Цена создания гильдии (золото) — защита от спама гильдиями.
  static const int createCostGold = 5000;

  FirebaseFirestore get _db => FirebaseFirestore.instance;
  String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  /// Список гильдий для выбора «Вступить» (сильнейшие сверху).
  Future<List<Map<String, dynamic>>> listGuilds() async {
    try {
      final snap = await _db
          .collection('guilds')
          .orderBy('guild_points', descending: true)
          .limit(40)
          .get();
      return [
        for (final d in snap.docs) {'id': d.id, ...d.data()},
      ];
    } catch (_) {
      return [];
    }
  }

  /// Создать гильдию. Возвращает null при успехе, иначе текст ошибки.
  Future<String?> createGuild({
    required String name,
    required String description,
    required String playerName,
    required int playerLevel,
  }) async {
    final uid = _uid;
    if (uid == null) return 'Нужно войти в аккаунт';
    final clean = name.trim();
    if (clean.length < 3 || clean.length > 20) {
      return 'Название: от 3 до 20 символов';
    }
    final gid = clean.toLowerCase();
    final gRef = _db.collection('guilds').doc(gid);
    final userRef = _db.collection('users').doc(uid);
    try {
      return await _db.runTransaction<String?>((tx) async {
        final gSnap = await tx.get(gRef);
        if (gSnap.exists) return 'Гильдия с таким названием уже есть';
        final uSnap = await tx.get(userRef);
        final existing = uSnap.data()?['guild_id'] as String?;
        if (existing != null && existing.isNotEmpty) {
          return 'Ты уже состоишь в гильдии';
        }
        final gold = (uSnap.data()?['gold'] as num?)?.toInt() ?? 0;
        if (gold < createCostGold) {
          return 'Для создания гильдии нужно $createCostGold золота';
        }
        final now = DateTime.now().millisecondsSinceEpoch;
        tx.set(gRef, {
          'name': clean,
          'description': description.trim(),
          'leader_uid': uid,
          'leader_name': playerName,
          'members': {
            uid: {'n': playerName, 'lvl': playerLevel, 'role': 'leader', 'at': now},
          },
          'member_count': 1,
          'guild_points': 0,
          'created_at': now,
        });
        tx.update(userRef, {
          'guild_id': gid,
          'guild_name': clean,
          'guild_role': 'leader',
          'gold': FieldValue.increment(-createCostGold),
        });
        return null;
      });
    } catch (e) {
      return 'Ошибка: $e';
    }
  }

  /// Вступить в гильдию по id. Возвращает null при успехе, иначе текст ошибки.
  Future<String?> joinGuild({
    required String guildId,
    required String playerName,
    required int playerLevel,
  }) async {
    final uid = _uid;
    if (uid == null) return 'Нужно войти в аккаунт';
    final gRef = _db.collection('guilds').doc(guildId);
    final userRef = _db.collection('users').doc(uid);
    try {
      return await _db.runTransaction<String?>((tx) async {
        final gSnap = await tx.get(gRef);
        if (!gSnap.exists) return 'Гильдия уже распалась';
        final count = (gSnap.data()?['member_count'] as num?)?.toInt() ?? 0;
        if (count >= maxMembers) return 'В гильдии нет мест ($maxMembers макс.)';
        final members = Map<String, dynamic>.from(
            gSnap.data()?['members'] as Map<String, dynamic>? ?? {});
        if (members.containsKey(uid)) return 'Ты уже в этой гильдии';
        final uSnap = await tx.get(userRef);
        final existing = uSnap.data()?['guild_id'] as String?;
        if (existing != null && existing.isNotEmpty) {
          return 'Ты уже состоишь в гильдии';
        }
        members[uid] = {
          'n': playerName,
          'lvl': playerLevel,
          'role': 'member',
          'at': DateTime.now().millisecondsSinceEpoch,
        };
        tx.update(gRef, {'members': members, 'member_count': members.length});
        tx.update(userRef, {
          'guild_id': guildId,
          'guild_name': gSnap.data()?['name']?.toString() ?? guildId,
          'guild_role': 'member',
        });
        return null;
      });
    } catch (e) {
      return 'Ошибка: $e';
    }
  }

  /// Покинуть гильдию. Если ушёл лидер — гильдию наследует старейший член,
  /// а если он был последним — гильдия удаляется.
  Future<String?> leaveGuild() async {
    final uid = _uid;
    if (uid == null) return 'Нужно войти в аккаунт';
    final userRef = _db.collection('users').doc(uid);
    try {
      return await _db.runTransaction<String?>((tx) async {
        final uSnap = await tx.get(userRef);
        final guildId = uSnap.data()?['guild_id'] as String?;
        if (guildId == null || guildId.isEmpty) return 'Ты не в гильдии';
        final gRef = _db.collection('guilds').doc(guildId);
        final gSnap = await tx.get(gRef);
        if (!gSnap.exists) {
          tx.update(userRef,
              {'guild_id': null, 'guild_name': null, 'guild_role': null});
          return null;
        }
        final members = Map<String, dynamic>.from(
            gSnap.data()?['members'] as Map<String, dynamic>? ?? {});
        members.remove(uid);
        final data = <String, dynamic>{
          'members': members,
          'member_count': members.length,
        };
        if (gSnap.data()?['leader_uid'] == uid) {
          if (members.isEmpty) {
            tx.delete(gRef);
            tx.update(userRef,
                {'guild_id': null, 'guild_name': null, 'guild_role': null});
            return null;
          }
          String? next;
          int best = 0;
          members.forEach((k, v) {
            final at =
                (v is Map && v['at'] is num) ? (v['at'] as num).toInt() : 0;
            if (next == null || at < best) {
              next = k;
              best = at;
            }
          });
          final nm = members[next] as Map<String, dynamic>?;
          if (nm != null) {
            nm['role'] = 'leader';
            members[next!] = nm;
            data['leader_uid'] = next;
            data['leader_name'] = nm['n']?.toString() ?? '';
          }
        }
        tx.update(gRef, data);
        tx.update(userRef,
            {'guild_id': null, 'guild_name': null, 'guild_role': null});
        return null;
      });
    } catch (e) {
      return 'Ошибка: $e';
    }
  }

  /// Свежие данные моей гильдии (состав, очки).
  Future<Map<String, dynamic>?> myGuild() async {
    final uid = _uid;
    if (uid == null) return null;
    try {
      final uSnap = await _db.collection('users').doc(uid).get();
      final gid = uSnap.data()?['guild_id'] as String?;
      if (gid == null || gid.isEmpty) return null;
      final gSnap = await _db.collection('guilds').doc(gid).get();
      if (!gSnap.exists) return null;
      return {'id': gid, ...gSnap.data()!};
    } catch (_) {
      return null;
    }
  }

  /// Начислить очки задания гильдии игрока (после выполнения задания).
  Future<void> addGuildPoints(int points) async {
    final uid = _uid;
    if (uid == null || points <= 0) return;
    try {
      final uSnap = await _db.collection('users').doc(uid).get();
      final gid = uSnap.data()?['guild_id'] as String?;
      if (gid == null || gid.isEmpty) return;
      await _db
          .collection('guilds')
          .doc(gid)
          .update({'guild_points': FieldValue.increment(points)});
    } catch (_) {
      // очки гильдии не критичны — молча пропускаем
    }
  }
}
