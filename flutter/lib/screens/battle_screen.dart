import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/game_data.dart';
import '../main.dart';
import '../services/audio_manager.dart';
import '../services/battle_engine.dart';
import '../services/combat_service.dart';
import '../services/items_catalog.dart';
import '../services/player_repository.dart';
import '../services/push_notify.dart';
import '../services/push_notify.dart';
import '../services/quest_service.dart';
import '../services/resource_service.dart';
import '../widgets/game_image.dart';
import '../widgets/doll_panel.dart';
import '../widgets/mob_art.dart';

class BattleScreen extends StatefulWidget {
  final MobDef mob;
  final bool allowAutoBattle;
  final double dropChanceScale;

  const BattleScreen({
    super.key,
    required this.mob,
    this.allowAutoBattle = false,
    this.dropChanceScale = 1.0,
  });

  @override
  State<BattleScreen> createState() => _BattleScreenState();
}

class _BattleScreenState extends State<BattleScreen> {
  late BattleEngine _engine;
  bool _rewardsGranted = false;
  bool _autoBattle = false;
  Timer? _autoTimer;

  // Итоговые статы игрока со шмотом — показываем на панели куклы.
  late final CombatStats _combat;

  @override
  void initState() {
    super.initState();
    _combat = _computeCombat();
    _engine = BattleEngine(
        player: _makePlayerFighter(_combat),
        mob: widget.mob,
        dualWield: _combat.dualWield,
        regenPerRound:
            CombatService.tavernRegenPerRound(
                PlayerRepository.instance.data));
    _engine.addListener(_onEngineChanged);
    AudioManager.instance.startBattleMusic();
    unawaited(PushNotify.instance.cancelHpFull());
    unawaited(PushNotify.instance.cancelHpFull());
    if (PlayerRepository.instance.currentHp <= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('Вы обессилены'),
            content: const Text(
                'HP закончилось. Подождите, пока оно восстановится, или выпейте зелье в инвентаре.'),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.pop(context);
                },
                child: const Text('Понятно'),
              ),
            ],
          ),
        );
      });
    }
  }

  @override
  void dispose() {
    _engine.removeListener(_onEngineChanged);
    _autoTimer?.cancel();
    AudioManager.instance.stopBattleMusic();
    super.dispose();
  }

  CombatStats _computeCombat() {
    final player = PlayerRepository.instance;
    final stats = player.data?['stats'] as Map<String, dynamic>? ?? const {};
    final equipment =
        (player.data?['equipment'] as Map<String, dynamic>?) ?? const {};
    return CombatService.compute(stats: stats, equipment: equipment)
        .withTavernBuffs(CombatService.activeTavernBuffs(player.data));
  }

  Fighter _makePlayerFighter(CombatStats combat) {
    final player = PlayerRepository.instance;
    final level = player.level;
    final fighter = Fighter(
      name: player.name,
      level: level,
      attack: combat.attack,
      defense: combat.defense,
      maxHp: combat.maxHp,
      critChance: combat.critChance,
      critDamage: combat.critDamage,
      evasion: combat.evasion,
    );
    // В бой выходим с текущим HP (реген вне боя), а не с полным.
    final cur = player.currentHp;
    fighter.hp = cur < combat.maxHp ? cur : combat.maxHp;
    return fighter;
  }

  void _onEngineChanged() {
    if (_engine.finished && !_rewardsGranted) {
      _rewardsGranted = true;
      _grantRewards();
    }
    if (_engine.finished) {
      _autoTimer?.cancel();
      _autoBattle = false;
    }
    if (mounted) setState(() {});
  }

  void _toggleAutoBattle() {
    if (_engine.finished) return;
    setState(() => _autoBattle = !_autoBattle);
    if (!_autoBattle) {
      _autoTimer?.cancel();
      return;
    }
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(milliseconds: 700), (_) {
      if (!mounted || !_autoBattle || _engine.finished) {
        _autoTimer?.cancel();
        return;
      }
      if (!_engine.readyToStrike) {
        final parts = attackParts.keys.toList();
        final rng = Random();
        _engine.selectAttack(parts[rng.nextInt(parts.length)]);
        if (_engine.dualWield) {
          _engine.selectAttack2(parts[rng.nextInt(parts.length)]);
        }
        final zones = List.of(parts)..shuffle(rng);
        for (final z in zones.take(2)) {
          if (!_engine.selectedDefense.contains(z)) {
            _engine.toggleDefense(z);
          }
        }
      }
      if (_engine.readyToStrike) _engine.strike();
    });
  }

  Map<String, dynamic>? get _bossDef {
    final id = widget.mob.id;
    if (!id.startsWith('boss_')) return null;
    final short = id.substring(5);
    for (final db in [bossesDungeon, bossesWorld, bossesEvent]) {
      final def = db[short] as Map<String, dynamic>?;
      if (def != null) return def;
    }
    return null;
  }

  Future<String?> _rollBossDrop() async {
    final boss = _bossDef;
    final player = PlayerRepository.instance;
    if (boss != null) {
      final pvp = Map<String, dynamic>.from(
          player.data?['stats_pvp'] as Map<String, dynamic>? ?? const {});
      pvp['bosses'] = ((pvp['bosses'] as num?)?.toInt() ?? 0) + 1;
      await player.replaceField('stats_pvp', pvp);
      for (final drop in (boss['drops'] as List<dynamic>? ?? const [])) {
        final chance =
            ((((drop as Map<String, dynamic>)['chance'] as num?)?.toDouble() ??
                    0) *
                widget.dropChanceScale)
            .round();
        if (Random().nextInt(100) < chance) {
          await player.addInventoryItem({
            'id': drop['item'],
            'icon': drop['icon'] ?? '🎁',
            'name': drop['name'],
            'level': boss['level'] ?? 1,
            'type': 'material',
            'description': 'Трофей босса ${boss['name']}.',
            'durability': 100,
            'price': chance * 10,
            'requirements': const {},
            'bonuses': const {},
          });
          return drop['name']?.toString();
        }
      }
    }
    return null;
  }

  Widget _quickSlotsRow() {
    final equipment =
        PlayerRepository.instance.data?['equipment'] as Map<String, dynamic>? ??
            const {};
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: GestureDetector(
              onTap: equipment['quick$i'] is Map
                  ? () => _useQuickSlot(i)
                  : null,
              child: Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border:
                      Border.all(color: kGoldColor.withOpacity(0.45)),
                  borderRadius: BorderRadius.circular(8),
                  color: const Color(0x33221D18),
                ),
                child: equipment['quick$i'] is Map
                    ? _quickIcon(equipment['quick$i'] as Map)
                    : const SizedBox.shrink(),
              ),
            ),
          ),
      ],
    );
  }

  Widget _quickIcon(Map raw) {
    final e = raw.cast<String, dynamic>();
    final icon = e['icon']?.toString() ?? '';
    if (icon.startsWith('http')) {
      return GameImage(icon, width: 30, height: 30, fit: BoxFit.contain);
    }
    return Text(icon.isEmpty ? '🧪' : icon,
        style: const TextStyle(fontSize: 18));
  }

  Future<void> _useQuickSlot(int qi) async {
    final player = PlayerRepository.instance;
    final equipment =
        Map<String, dynamic>.from(player.data?['equipment'] ?? const {});
    final raw = equipment['quick$qi'];
    if (raw is! Map) return;
    final entry = raw.cast<String, dynamic>();
    final info =
        ItemsCatalog.instance.itemById(entry['id']?.toString() ?? '');
    final bonuses = ((info['bonuses'] as Map?) ??
            (entry['bonuses'] as Map?) ??
            const {})
        .cast<String, dynamic>();
    final heal = (bonuses['hp_restore'] as num?)?.toInt() ?? 0;
    if (heal <= 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '«${info['name'] ?? entry['name'] ?? 'Предмет'}» используется вне боя')));
      return;
    }
    if (_engine.finished || !_engine.player.isAlive) return;
    final qty = (entry['quantity'] as num?)?.toInt() ?? 1;
    if (qty <= 1) {
      equipment.remove('quick$qi');
    } else {
      equipment['quick$qi'] = {...entry, 'quantity': qty - 1};
    }
    await player.replaceEquipment(equipment);
    final f = _engine.player;
    final newHp = f.hp + heal > f.maxHp ? f.maxHp : f.hp + heal;
    f.hp = newHp;
    // Зелье = ход: атака в этом раунде пропущена, враг бьёт по выбранной защите.
    _engine.skipAttackWithPotion();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('🧪 +$heal HP')));
  }

  Future<void> _grantRewards() async {
    final expBase =
        _engine.victory ? _engine.expReward : (_engine.expReward ~/ 5);
    final goldBase = _engine.victory ? _engine.goldReward : 0;
    final exp = (expBase *
            CombatService.tavernRewardMultiplier(
                PlayerRepository.instance.data, 'exp'))
        .round();
    final gold = (goldBase *
            CombatService.tavernRewardMultiplier(
                PlayerRepository.instance.data, 'gold'))
        .round();
    // Остаток HP после боя уходит в постоянное здоровье игрока
    // (поражение — 0), дальше работает реген вне боя.
    await PlayerRepository.instance.settleBattleHp(_engine.player.hp);
    if (_engine.victory) {
      final statsPvpBefore =
          PlayerRepository.instance.data?['stats_pvp']
              as Map<String, dynamic>?;
      final monstersBefore =
          (statsPvpBefore?['monsters'] as num?)?.toInt() ?? 0;
      if (monstersBefore == 0) {
        await PlayerRepository.logEvent('first_battle_win');
      }
    }
    final result = await PlayerRepository.instance
        .grantBattleRewards(gold: gold, exp: exp, victory: _engine.victory);
    await QuestState.instance.recordKillProgress(
        PlayerRepository.instance, widget.mob.id,
        kills: _engine.victory ? 1 : 0);
    if (widget.mob.id.startsWith('pvp_') && _engine.victory) {
      final pvpStats = Map<String, dynamic>.from(
          PlayerRepository.instance.data?['stats_pvp'] as Map<String, dynamic>? ??
              const {});
      pvpStats['pvp_wins'] =
          ((pvpStats['pvp_wins'] as num?)?.toInt() ?? 0) + 1;
      await PlayerRepository.instance.replaceField('stats_pvp', pvpStats);
    }
    final dropName = _engine.victory ? await _rollBossDrop() : null;
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: kPanelColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: _engine.victory ? Colors.green : Colors.red,
            width: 2,
          ),
        ),
        title: Text(
          _engine.victory ? '🏆 ПОБЕДА!' : '☠️ ПОРАЖЕНИЕ',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _engine.victory ? Colors.green : Colors.red,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dropName != null) ...[
              _rewardRow('🎁 Трофей: $dropName!'),
              const SizedBox(height: 4),
            ],
            if (_engine.victory) ...[
              _rewardRow('💰 Золото: +${result.goldGained}'),
              _rewardRow('⭐ Опыт: +${result.expGained}'),
            ] else
              _rewardRow('⭐ Опыт за мужество: +${result.expGained}'),
            if (result.leveledUp) ...[
              const SizedBox(height: 8),
              _rewardRow(
                  '🎉 Новый уровень: ${result.levelBefore} → ${result.levelAfter}!'),
              _rewardRow('● Очков статов: +${result.statPointsGained}'),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context);
            },
            child: const Text('К списку монстров'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              setState(() {
                final combat = _computeCombat();
                _engine = BattleEngine(
                    player: _makePlayerFighter(combat),
                    mob: widget.mob,
                    dualWield: combat.dualWield,
                    regenPerRound: CombatService.tavernRegenPerRound(
                        PlayerRepository.instance.data));
                _rewardsGranted = false;
              });
            },
            child: const Text('Бой снова'),
          ),
        ],
      ),
    );
  }

  Widget _rewardRow(String text) => Text(
        text,
        style: const TextStyle(color: kGoldColor, fontSize: 16),
      );

  Color _logColor(BattleLogKind kind) {
    switch (kind) {
      case BattleLogKind.damage:
        return const Color(0xFFFF9248); // оранжевый удар — как в БК
      case BattleLogKind.block:
        return const Color(0xFF80CCFF); // синий блок
      case BattleLogKind.dodge:
        return const Color(0xFFCCCCCC);
      case BattleLogKind.crit:
        return const Color(0xFFFFD700); // золото крита
      case BattleLogKind.result:
        return kGoldColor;
      case BattleLogKind.info:
        return const Color(0xFFB0B0B0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('⚔️ ${widget.mob.emoji} ${widget.mob.name}'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Column(
        children: [
          SizedBox(height: 330, child: _battlefield()),
          const Divider(height: 1, color: Colors.black26),
          Expanded(child: _logPanel()),
          _choicePanels(),
        ],
      ),
    );
  }

  // ─────────────────────────── КУКЛЫ БОЙЦОВ ───────────────────────────

  Widget _battlefield() {
    return Container(
      width: double.infinity,
      color: const Color(0x33000000),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          Expanded(child: _playerPanel()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('⚔️ ПОЕДИНОК',
                    style: TextStyle(
                        color: kGoldColor,
                        fontSize: 15,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('раунд ${_engine.round + 1}',
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 11)),
              ],
            ),
          ),
          Expanded(child: _enemyPanel()),
        ],
      ),
    );
  }

  Widget _fighterCaption(Fighter f, Color barColor) {
    final pct = (f.hp / f.maxHp).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          '${f.name} (ур. ${f.level})',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        const SizedBox(height: 4),
        Stack(
          children: [
            Container(
              height: 12,
              decoration: BoxDecoration(
                color: Colors.black45,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            FractionallySizedBox(
              widthFactor: pct,
              child: Container(
                height: 12,
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text('${f.hp}/${f.maxHp}',
            style: const TextStyle(fontSize: 10, color: Colors.white54)),
      ],
    );
  }

  /// Мини-слот шмота на кукле (только иконка, подпись по долгому тапу).
  Widget _gearSlot(Map<String, dynamic> equipment, String key, double size) {
    final inst = equipment[key];
    final has = inst is Map<String, dynamic>;
    final icon = has ? (inst['icon']?.toString() ?? '') : '';
    return Tooltip(
      message: key,
      triggerMode: TooltipTriggerMode.longPress,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          border: Border.all(
              color: has
                  ? kGoldColor
                  : kGoldColor.withOpacity(0.35),
              width: has ? 1.5 : 1),
          borderRadius: BorderRadius.circular(6),
          color: const Color(0x33221D18),
        ),
        child: Center(
          child: has && icon.startsWith('http')
              ? GameImage(icon, width: size * 0.7, height: size * 0.7,
                  fit: BoxFit.contain)
              : Text(icon,
                  style: TextStyle(
                      fontSize: has ? size * 0.55 : 8,
                      color: has ? Colors.white : Colors.white24)),
        ),
      ),
    );
  }

  Widget _gearColumn(Map<String, dynamic> equipment, List<String> keys,
      {double size = 26}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final k in keys)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: _gearSlot(equipment, k, size),
          ),
      ],
    );
  }

  Widget _miniStats(Fighter f, bool isPlayer) {
    final parts = <String>[
      '⚔️${f.attack}',
      '🛡️${f.defense}',
      '💨${f.evasion}%',
      '🎯${f.critChance}%',
      '💥${f.critDamage}%',
      if (isPlayer && _combat.dualWield) '✌️2×удар',
    ];
    return Text(
      parts.join('  '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 10, color: Colors.white70),
    );
  }

  Widget _playerPanel() {
    final player = PlayerRepository.instance;
    final equipment =
        (player.data?['equipment'] as Map<String, dynamic>?) ?? const {};
    final look = player.data?['look']?.toString() ?? '';
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _fighterCaption(_engine.player, const Color(0xFF2E7D32)),
        const SizedBox(height: 4),
        DollPanel(
          equipment: equipment,
          look: look,
          slotSize: 20,
          dollWidth: 92,
          dollHeight: 118,
        ),
        const SizedBox(height: 4),
        _quickSlotsRow(),
        const SizedBox(height: 4),
        _statsGrid(equipment),
      ],
    );
  }

  /// Статы под куклой: голые очки + прирост от шмота (как в профиле).
  Widget _statsGrid(Map<String, dynamic> equipment) {
    final stats = PlayerRepository.instance.statsMap;
    int eff(String k) =>
        ((stats[k] as num?)?.toInt() ?? 0) +
        CombatService.gearBonus(equipment, k);
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 10,
      runSpacing: 1,
      children: [
        for (final k in playerStatOrder)
          SizedBox(
            width: 96,
            child: Text(
              '${playerStatNames[k] ?? k}: ${eff(k)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 10),
            ),
          ),
      ],
    );
  }

  Widget _enemyPanel() {
    final gear = mobGear[widget.mob.id] ??
        mobGear[widget.mob.id.replaceFirst('boss_', '')] ??
        const {'weapon': '⚔️', 'armor': '🛡️'};
    final gearMap = <String, dynamic>{
      for (final en in gear.entries) en.key: {'icon': en.value},
    };
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _fighterCaption(_engine.enemy, const Color(0xFFB71C1C)),
        const SizedBox(height: 4),
        DollPanel(
          equipment: gearMap,
          look: 'images/mobs/${widget.mob.id}.png',
          fallbackIcon: widget.mob.emoji,
          slotSize: 20,
          dollWidth: 92,
          dollHeight: 118,
        ),
        const SizedBox(height: 4),
        _miniStats(_engine.enemy, false),
      ],
    );
  }

  /// Виртуальные слоты моба распределяем по двум колонкам вокруг куклы.
  Widget _mobGearColumn(Map<String, String> gear, {required bool front}) {
    final keys = gear.keys.toList();
    return _gearColumn(
      {
        for (final k in front ? keys.sublist(keys.length ~/ 2) : keys.take(keys.length ~/ 2))
          k: {'icon': gear[k]},
      },
      [
        for (final k in front ? keys.sublist(keys.length ~/ 2) : keys.take(keys.length ~/ 2))
          k,
      ],
    );
  }

  Widget _logPanel() {
    final log = _engine.log.reversed.toList();
    return Container(
      color: const Color(0xFF0D0D0D),
      child: ListView.builder(
        padding: const EdgeInsets.all(8),
        itemCount: log.length,
        itemBuilder: (context, i) {
          final entry = log[i];
          // Как в БК: время зелёным слева, текст строки — цветной по типу события.
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${logStamp(entry.time)} ',
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF4CD964)),
                  ),
                  TextSpan(
                    text: entry.text,
                    style: TextStyle(
                      fontSize: 12,
                      color: _logColor(entry.kind),
                    ),
                  ),
                ],
              ),
              style: const TextStyle(height: 1.3),
            ),
          );
        },
      ),
    );
  }

  // ─────────────────────────── ВЫБОР ЗОН ───────────────────────────

  /// Зоны — компактным рядом мелких кнопок (как в БК): атака сверху,
  /// защита под ней, всё по центру. Лог остаётся в центре экрана.
  Widget _zoneRows() {
    Widget zoneBtn(String part, Color accent, bool on, VoidCallback tap) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: SizedBox(
          width: 170,
          height: 26,
          child: OutlinedButton(
            onPressed: tap,
            style: OutlinedButton.styleFrom(
              backgroundColor: on ? accent : null,
              side: BorderSide(color: on ? Colors.white : accent),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 0),
            ),
            child: Text(
              attackPartNames[part]!,
              maxLines: 1,
              style: const TextStyle(fontSize: 11, color: Colors.white),
            ),
          ),
        ),
      );
    }

    Widget zoneChip(String part, Color accent, bool on, VoidCallback tap) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: SizedBox(
          width: 84,
          child: OutlinedButton(
            onPressed: tap,
            style: OutlinedButton.styleFrom(
              backgroundColor: on ? accent : null,
              side: BorderSide(color: on ? Colors.white : accent),
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              minimumSize: const Size(0, 0),
            ),
            child: Text(
              attackPartNames[part]!,
              maxLines: 1,
              style: const TextStyle(fontSize: 10, color: Colors.white),
            ),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _combat.dualWield ? 'АТАКА — оружие 1' : 'АТАКА',
                style: const TextStyle(
                    color: kGoldColor,
                    fontSize: 12,
                    fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              for (final part in attackParts.keys)
                zoneBtn(part, const Color(0xFFCC4D4D),
                    _engine.selectedAttack == part,
                    () => _engine.selectAttack(part)),
              if (_combat.dualWield) ...[
                const Padding(
                  padding: EdgeInsets.only(top: 4, bottom: 4),
                  child: Text('Оружие 2 (слабее):',
                      style: TextStyle(color: Colors.white70, fontSize: 10)),
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    for (final part in attackParts.keys)
                      zoneChip(part, const Color(0xFFCC7A4D),
                          _engine.selectedAttack2 == part,
                          () => _engine.selectAttack2(part)),
                  ],
                ),
              ],
            ],
          ),
        ),
        SizedBox(
          width: 200,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 28),
              SizedBox(
                width: 190,
                height: 48,
                child: FilledButton(
                  onPressed: _engine.readyToStrike ? _engine.strike : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFB71C1C),
                  ),
                  child: Text(
                    _engine.finished ? 'Бой окончен' : 'УДАРИТЬ!',
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              if (widget.allowAutoBattle) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: 190,
                  height: 40,
                  child: OutlinedButton(
                    onPressed: _engine.finished ? null : _toggleAutoBattle,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                          color: _autoBattle ? Colors.green : kGoldColor),
                      backgroundColor: const Color(0xFF221D18),
                    ),
                    child: Text(
                      _autoBattle ? '⏸ АВТО' : '⚡ АВТО',
                      style: const TextStyle(
                          color: kGoldColor,
                          fontSize: 13,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'ЗАЩИТА (${_engine.selectedDefense.length}/2)',
                style: const TextStyle(
                    color: kGoldColor,
                    fontSize: 12,
                    fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              for (final part in attackParts.keys)
                zoneBtn(part, const Color(0xFF4D6ECC),
                    _engine.selectedDefense.contains(part),
                    () => _engine.toggleDefense(part)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _choicePanels() {
    return Container(
      color: kPanelColor,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      child: _zoneRows(),
    );
  }
}
