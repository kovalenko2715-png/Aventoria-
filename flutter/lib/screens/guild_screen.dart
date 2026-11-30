import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/guild_service.dart';
import '../services/player_repository.dart';
import '../widgets/module_window.dart';
import 'arena_screen.dart';
import 'hall_screen.dart';
import 'quests_screen.dart';
import 'storage_screen.dart';

class GuildScreen extends StatefulWidget {
  const GuildScreen({super.key});

  @override
  State<GuildScreen> createState() => _GuildScreenState();
}

class _GuildScreenState extends State<GuildScreen> {
  bool _busy = false;
  Map<String, dynamic>? _guild;
  bool _guildLoading = false;

  @override
  void initState() {
    super.initState();
    _loadGuild();
  }

  String? get _myGuildId =>
      (PlayerRepository.instance.data?['guild_id'] as String?)?.trim();

  bool get _hasGuild => _myGuildId != null && _myGuildId!.isNotEmpty;

  Future<void> _loadGuild() async {
    if (!_hasGuild) {
      if (mounted) setState(() => _guild = null);
      return;
    }
    if (mounted) setState(() => _guildLoading = true);
    final g = await GuildService.instance.myGuild();
    if (mounted) {
      setState(() {
        _guild = g;
        _guildLoading = false;
      });
    }
  }

  Future<void> _showJoin() async {
    setState(() => _busy = true);
    final guilds = await GuildService.instance.listGuilds();
    if (!mounted) return;
    setState(() => _busy = false);
    if (guilds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Пока нет ни одной гильдии. Создай свою и стань лидером!')));
      return;
    }
    await showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1712),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text('🚪 Выбери гильдию',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: kGoldColor,
                      fontSize: 16,
                      fontWeight: FontWeight.bold)),
            ),
            for (final g in guilds)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF221D18),
                  border: Border.all(color: const Color(0x33FFD700)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Text('🏰', style: TextStyle(fontSize: 26)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(g['name']?.toString() ?? '',
                              style: const TextStyle(
                                  color: kGoldColor,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600)),
                          Text(
                              '👑 ${g['leader_name'] ?? '?'} • '
                              '👥 ${(g['member_count'] as num?)?.toInt() ?? 1}/${GuildService.maxMembers} • '
                              '🎖 ${(g['guild_points'] as num?)?.toInt() ?? 0} очк.',
                              style: const TextStyle(
                                  color: Color(0xFFB3B3B3), fontSize: 12)),
                          if ((g['description'] as String? ?? '').isNotEmpty)
                            Text(g['description'],
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Color(0xFF999999), fontSize: 11)),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => _join(g),
                      child: const Text('Вступить',
                          style: TextStyle(
                              color: Color(0xFF80FF80), fontSize: 13)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _join(Map<String, dynamic> g) async {
    final player = PlayerRepository.instance;
    final err = await GuildService.instance.joinGuild(
      guildId: g['id']?.toString() ?? '',
      playerName: player.name,
      playerLevel: player.level,
    );
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    player.applyData({
      ...?player.data,
      'guild_id': g['id'],
      'guild_name': g['name'],
      'guild_role': 'member',
    });
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text('Ты вступил в гильдию «${g['name']}»! Добро пожаловать 🏰')));
    _loadGuild();
    if (mounted) setState(() {});
  }

  Future<void> _showCreate() async {
    final nameCtl = TextEditingController();
    final descCtl = TextEditingController();
    final err = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1C1712),
        title: const Text('🛠 Создать гильдию',
            style: TextStyle(color: kGoldColor, fontSize: 17)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtl,
              maxLength: 20,
              decoration: const InputDecoration(
                labelText: 'Название (3–20 символов)',
                labelStyle: TextStyle(color: Color(0xFF999999)),
                enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Color(0x66FFD700))),
              ),
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: descCtl,
              maxLength: 100,
              decoration: const InputDecoration(
                labelText: 'Описание (необязательно)',
                labelStyle: TextStyle(color: Color(0xFF999999)),
                enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Color(0x66FFD700))),
              ),
              style: const TextStyle(color: Colors.white),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child:
                  const Text('Отмена', style: TextStyle(color: Colors.white54))),
          TextButton(
              onPressed: () =>
                  Navigator.of(ctx).pop(nameCtl.text + '|' + descCtl.text),
              child: const Text('Создать',
                  style: TextStyle(
                      color: Color(0xFF80FF80),
                      fontWeight: FontWeight.bold))),
        ],
      ),
    );
    if (err == null || !mounted) return;
    final sep = err.indexOf('|');
    final player = PlayerRepository.instance;
    final createErr = await GuildService.instance.createGuild(
      name: err.substring(0, sep),
      description: err.substring(sep + 1),
      playerName: player.name,
      playerLevel: player.level,
    );
    if (!mounted) return;
    if (createErr != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(createErr)));
      return;
    }
    player.applyData({
      ...?player.data,
      'guild_id': err.substring(0, sep).toLowerCase(),
      'guild_name': err.substring(0, sep),
      'guild_role': 'leader',
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Гильдия «${err.substring(0, sep)}» создана! Ты её лидер 👑')));
    _loadGuild();
    if (mounted) setState(() {});
  }

  Future<void> _leave() async {
    final err = await GuildService.instance.leaveGuild();
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    final player = PlayerRepository.instance;
    player.applyData({
      ...?player.data,
      'guild_id': null,
      'guild_name': null,
      'guild_role': null,
    });
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ты покинул гильдию. Дорога ждёт!')));
    if (mounted) setState(() => _guild = null);
  }

  // ---------- Интерфейс существующей гильдии ----------

  List<MapEntry<String, Map<String, dynamic>>> _members() {
    final raw = _guild?['members'] as Map<String, dynamic>? ?? const {};
    final list = <MapEntry<String, Map<String, dynamic>>>[];
    raw.forEach((k, v) {
      if (v is Map<String, dynamic>) list.add(MapEntry(k, v));
    });
    list.sort((a, b) {
      final ra = a.value['role'] == 'leader' ? 0 : 1;
      final rb = b.value['role'] == 'leader' ? 0 : 1;
      if (ra != rb) return ra - rb;
      final la = (a.value['lvl'] as num?)?.toInt() ?? 0;
      final lb = (b.value['lvl'] as num?)?.toInt() ?? 0;
      return lb - la;
    });
    return list;
  }

  Widget _guildView() {
    final player = PlayerRepository.instance;
    final g = _guild;
    final members = _members();
    final points = (g?['guild_points'] as num?)?.toInt() ?? 0;
    final count = (g?['member_count'] as num?)?.toInt() ?? members.length;
    final isLeader = g?['leader_uid'] == FirebaseAuth.instance.currentUser?.uid;
    final navButtons = [
      ('📋 ДОСКА ЗАДАНИЙ',
          () => pushModuleWindow(context, const QuestsScreen(board: true))),
      ('⚔️ АРЕНА', () => pushModuleWindow(context, const ArenaScreen())),
      ('🏆 ЗАЛ СЛАВЫ', () => pushModuleWindow(context, const HallScreen())),
      ('📦 ХРАНИЛИЩЕ', () => pushModuleWindow(context, const StorageScreen())),
    ];
    return ModuleWindow(
      title: '🏰 ${g?['name'] ?? 'ГИЛЬДИЯ'} 🏰',
      actions: [
        IconButton(
          onPressed: _loadGuild,
          tooltip: 'Обновить',
          icon: const Icon(Icons.refresh, color: kGoldColor),
        ),
      ],
      child: _guildLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if ((g?['description'] as String? ?? '').isNotEmpty)
                        Text(g!['description'],
                            style: const TextStyle(
                                color: Color(0xFFB3B3B3), fontSize: 12)),
                      const SizedBox(height: 4),
                      Text(
                        '👑 ${g?['leader_name'] ?? '?'} • 👥 $count/${GuildService.maxMembers} • 🎖 $points очк.',
                        style: const TextStyle(
                            color: kGoldColor, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      for (final (label, open) in navButtons)
                        OutlinedButton(
                          onPressed: open,
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(
                                color: Color(0x80FFD700), width: 1),
                            backgroundColor: const Color(0xFF221D18),
                            minimumSize: const Size(150, 42),
                          ),
                          child: Text(label,
                              style: const TextStyle(
                                  color: kGoldColor, fontSize: 12)),
                        ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('— СОСТАВ —',
                      style: TextStyle(color: Color(0xFF888888), fontSize: 12)),
                ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                    decoration: BoxDecoration(
                      color: const Color(0xE61F1A14),
                      border: Border.all(color: const Color(0x33FFD700)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ListView.builder(
                      padding: const EdgeInsets.all(8),
                      itemCount: members.length,
                      itemBuilder: (ctx, i) {
                        final m = members[i];
                        final leader = m.value['role'] == 'leader';
                        final isMe = m.key ==
                            FirebaseAuth.instance.currentUser?.uid;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Text(leader ? '👑' : '⚔️',
                                  style: const TextStyle(fontSize: 16)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${m.value['n'] ?? '?'}${isMe ? ' (ты)' : ''}',
                                  style: TextStyle(
                                      color: leader
                                          ? kGoldColor
                                          : const Color(0xFFE5E5E5),
                                      fontSize: 14),
                                ),
                              ),
                              Text('Ур. ${(m.value['lvl'] as num?)?.toInt() ?? 1}',
                                  style: const TextStyle(
                                      color: Color(0xFF999999), fontSize: 12)),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (isLeader)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 2),
                    child: Text('Ты лидер гильдии 👑 (управление скоро)',
                        style: TextStyle(
                            color: Color(0xFF888888), fontSize: 11)),
                  ),
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: TextButton(
                    onPressed: _busy ? null : _leave,
                    child: const Text('Покинуть гильдию',
                        style: TextStyle(
                            color: Color(0xFFFF8080), fontSize: 13)),
                  ),
                ),
              ],
            ),
    );
  }

  // ---------- Экран выбора: вступ / создать ----------

  Widget _chooseView() {
    final player = PlayerRepository.instance;
    final points =
        (player.data?['guild_quest_points'] as num?)?.toInt() ?? 0;
    return ModuleWindow(
      title: '🏰 ГИЛЬДИЯ АВАНТЮРИСТОВ 🏰',
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 18),
            child: Text('🏰', style: TextStyle(fontSize: 56)),
          ),
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text(
              'Мастер Альдрик:\n«Сила авантюриста — в его братьях по оружию.\nВступи в существующую гильдию\nили основай собственную!»',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFE5E5E5), fontSize: 14),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: _bigButton(
                    '🚪 ВСТУПИТЬ',
                    const Color(0xFF2A3A1E),
                    const Color(0x8080FF80),
                    _showJoin,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _bigButton(
                    '🛠 СОЗДАТЬ',
                    const Color(0xFF3A2E14),
                    const Color(0x80FFD700),
                    _showCreate,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.all(8),
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xE61F1A14),
                border: Border.all(color: const Color(0x33FFD700)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Center(
                child: Text(
                  '🏰 Что даёт гильдия:\n\n'
                  '📋 Гильдейские задания на Доске\n'
                  '⚔️ Арена и дуэли с другими игроками\n'
                  '🏆 Зал Славы — реальный рейтинг игроков\n'
                  '📦 Общее Хранилище\n'
                  '🎖 Очки заданий приносят славу гильдии',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFFB3B3B3), fontSize: 14),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('🎖 Твои очки заданий: $points',
                style: const TextStyle(color: kGoldColor, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _bigButton(String label, Color bg, Color border, VoidCallback onTap) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: _busy ? null : onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            border: Border.all(color: border, width: 2),
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(label,
              style: const TextStyle(
                  color: kGoldColor,
                  fontSize: 16,
                  fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_hasGuild) return _guildView();
    return _chooseView();
  }
}
