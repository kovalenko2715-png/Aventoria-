import 'items_catalog.dart';

/// Итоговые боевые характеристики бойца: база от статов + бонусы надетого шмота.
/// База как в профилях (100 + сила×2 и т.д.), поверх — сумма бонусов всех
/// надетых предметов (обе руки считаются). Один и тот же расчёт используется
/// боем, профилем и профилем чужого игрока — так билд собирается из стат +
/// шмота и везде считается одинаково.
class CombatStats {
  final int attack;
  final int defense;
  final int maxHp;
  final int maxMana;
  final int critChance; // %
  final int critDamage; // %
  final int evasion; // %
  final int magicFind; // %
  final bool hasMainWeapon;
  final bool hasOffWeapon;
  final bool twoHanded;

  const CombatStats({
    required this.attack,
    required this.defense,
    required this.maxHp,
    required this.maxMana,
    required this.critChance,
    required this.critDamage,
    required this.evasion,
    required this.magicFind,
    required this.hasMainWeapon,
    required this.hasOffWeapon,
    required this.twoHanded,
  });

  /// Два оружия в руках: основное + второе (не двуручное).
  bool get dualWield => hasMainWeapon && hasOffWeapon && !twoHanded;

  /// Сколько ударов за раунд: двуручный боец бьёт дважды (второй слабее).
  int get strikesPerRound => dualWield ? 2 : 1;

  /// Применяет активные баффы таверны (еда + песня) к боевым характеристикам.
  /// Семантика — как в Godot-профиле: attack/berserk/defense — проценты,
  /// strength — плоский плюс к атаке, max_hp/crit_chance/evasion — плоские добавки.
  /// exp/gold на статы боя не влияют (они — множители наград, см. ниже).
  CombatStats withTavernBuffs(List<Map<String, dynamic>> buffs) {
    var attackPct = 0;
    var defensePct = 0;
    var attackFlat = 0;
    var hpFlat = 0;
    var critFlat = 0;
    var evasionFlat = 0;
    for (final b in buffs) {
      final v = (b['value'] as num?)?.toInt() ?? 0;
      final type = b['type']?.toString() ?? '';
      if (type == 'attack' || type == 'berserk') {
        attackPct += v;
      } else if (type == 'defense') {
        defensePct += v;
      } else if (type == 'strength') {
        attackFlat += v;
      } else if (type == 'max_hp') {
        hpFlat += v;
      } else if (type == 'crit_chance') {
        critFlat += v;
      } else if (type == 'evasion') {
        evasionFlat += v;
      }
    }
    return CombatStats(
      attack: (attack * (1 + attackPct / 100)).toInt() + attackFlat,
      defense: (defense * (1 + defensePct / 100)).toInt(),
      maxHp: maxHp + hpFlat,
      maxMana: maxMana,
      critChance: critChance + critFlat,
      critDamage: critDamage,
      evasion: evasion + evasionFlat,
      magicFind: magicFind,
      hasMainWeapon: hasMainWeapon,
      hasOffWeapon: hasOffWeapon,
      twoHanded: twoHanded,
    );
  }
}

class CombatService {
  /// Информация о предмете из инстанса в слоте: сначала снапшот инстанса,
  /// затем каталог (id → карточка из Firestore/базы).
  static Map<String, dynamic> _infoOf(Map<String, dynamic> inst) {
    final id = inst['id']?.toString() ?? '';
    final cat = id.isNotEmpty
        ? ItemsCatalog.instance.itemById(id)
        : const <String, dynamic>{};
    if (cat.isNotEmpty) return cat;
    return inst;
  }

  static bool isTwoHanded(dynamic inst) {
    if (inst is! Map<String, dynamic>) return false;
    if (inst['two_handed'] != null) return inst['two_handed'] == true;
    return _infoOf(inst)['two_handed'] == true;
  }

  static bool hasItem(Map<String, dynamic>? equipment, String slot) =>
      equipment?[slot] is Map;

  /// Сумма бонуса по ключу со всего надетого шмота (расходники quick* и самой
  /// сумки тут нет — только экипировка в слотах).
  static int gearBonus(Map<String, dynamic>? equipment, String key) {
    if (equipment == null) return 0;
    var total = 0;
    equipment.forEach((slot, inst) {
      if (slot.startsWith('quick')) return;
      if (inst is! Map<String, dynamic>) return;
      final bonuses =
          (inst['bonuses'] as Map?)?.cast<String, dynamic>() ?? const {};
      final own = (bonuses[key] as num?)?.toInt() ?? 0;
      if (own != 0) {
        total += own;
        return;
      }
      // у старых инстансов бонусы могли не сохраниться — смотрим каталог
      final catBonuses =
          ((_infoOf(inst)['bonuses'] as Map?)?.cast<String, dynamic>() ??
              const {});
      total += (catBonuses[key] as num?)?.toInt() ?? 0;
    });
    return total;
  }

  static CombatStats compute({
    required Map<String, dynamic> stats,
    Map<String, dynamic>? equipment,
  }) {
    int s(String k) => (stats[k] as num?)?.toInt() ?? 0;
    final eq = equipment ?? const <String, dynamic>{};
    final hasMain = hasItem(eq, 'weapon');
    final hasOff = hasItem(eq, 'weapon2');
    final mainTwoHanded = isTwoHanded(eq['weapon']);
    return CombatStats(
      attack: 100 + s('strength') * 2 + gearBonus(eq, 'attack'),
      defense: 50 + s('endurance') + gearBonus(eq, 'defense'),
      maxHp: 200 + s('endurance') * 5 + gearBonus(eq, 'max_hp'),
      maxMana: 100 + s('wisdom') * 3 + gearBonus(eq, 'max_mana'),
      critChance: (5 + s('agility') * 0.5).toInt() + gearBonus(eq, 'crit_chance'),
      critDamage: 150 + s('intuition') + gearBonus(eq, 'crit_damage'),
      evasion: (5 + s('agility') * 0.5).toInt() + gearBonus(eq, 'evasion'),
      magicFind: (5 + s('intuition') * 0.3).toInt() + gearBonus(eq, 'magic_find'),
      hasMainWeapon: hasMain,
      hasOffWeapon: hasOff,
      twoHanded: mainTwoHanded,
    );
  }

  /// Активные баффы таверны из документа игрока, нормализованные к
  /// {name, type, value, expires_at}. Покупка пишет buff_type/buff_value,
  /// старые документы (Godot) — type/value: поддерживаются оба варианта.
  static List<Map<String, dynamic>> activeTavernBuffs(
      Map<String, dynamic>? data) {
    final raw = data?['tavern_buffs'];
    if (raw is! Map) return const [];
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final out = <Map<String, dynamic>>[];
    for (final key in const ['active_food_buff', 'active_song_buff']) {
      final b = raw[key];
      if (b is! Map) continue;
      final m = b.cast<String, dynamic>();
      final expires = (m['expires_at'] as num?)?.toInt() ?? 0;
      if (expires <= nowSec) continue;
      out.add({
        'name': m['name'],
        'type': (m['buff_type'] ?? m['type'] ?? '').toString(),
        'value': m['buff_value'] ?? m['value'] ?? 0,
        'expires_at': expires,
      });
    }
    return out;
  }

  /// Множитель наград от баффов таверны: exp -> опыт, gold -> золото.
  static double tavernRewardMultiplier(
      Map<String, dynamic>? data, String type) {
    var pct = 0;
    for (final b in activeTavernBuffs(data)) {
      if (b['type'] == type) pct += (b['value'] as num?)?.toInt() ?? 0;
    }
    return 1 + pct / 100;
  }
}
