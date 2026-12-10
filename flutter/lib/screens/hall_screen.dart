import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/player_repository.dart';
import '../widgets/module_window.dart';

class _TopEntry {
  final String name;
  final int level;
  final int pvpWins;
  final int monsters;
  final int gold;
  const _TopEntry(this.name,
      {required this.level,
      required this.pvpWins,
      required this.monsters,
      required this.gold});
}

/// Зал Славы — реальный рейтинг из Firestore (коллекция `users`).
class HallScreen extends StatefulWidget {
  const HallScreen({super.key});

  @override
  State<HallScreen> createState() => _HallScreenState();
}

class _HallScreenState extends State<HallScreen> {
  String _tab = 'level';
  List<_TopEntry> _all = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  List<_TopEntry> _sorted(String tab) {
    int value(_TopEntry p) {
      switch (tab) {
        case 'level':
          return p.level;
        case 'pvp':
          return p.pvpWins;
        case 'monsters':
          return p.monsters;
        default:
          return p.gold;
      }
    }

    final list = List<_TopEntry>.from(_all)..sort((a, b) => value(b) - value(a));
    return list;
  }

  Future<void> _refresh() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .limit(200)
          .get();
      final entries = <_TopEntry>[];
      for (final d in snap.docs) {
        final data = d.data();
        final name = (data['name'] as String? ?? '').trim();
        if (name.isEmpty || name == 'Герой') continue;
        final stats =
            data['stats_pvp'] as Map<String, dynamic>? ?? const {};
        entries.add(_TopEntry(
          name,
          level: (data['level'] as num?)?.toInt() ?? 1,
          pvpWins: (stats['pvp_wins'] as num?)?.toInt() ?? 0,
          monsters: (stats['monsters'] as num?)?.toInt() ?? 0,
          gold: (data['gold'] as num?)?.toInt() ?? 0,
        ));
      }
      if (!mounted) return;
      setState(() {
        _all = entries;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Не удалось загрузить рейтинг:\n$e';
      });
    }
  }

  String _rankPrefix(int index) {
    switch (index) {
      case 0:
        return '🥇 ';
      case 1:
        return '🥈 ';
      case 2:
        return '🥉 ';
      default:
        return '';
    }
  }

  String _formatNumber(int num) {
    if (num >= 1000000) return '${num ~/ 1000000}M';
    if (num >= 1000) return '${num ~/ 1000}K';
    return '$num';
  }

  int _value(_TopEntry p) {
    switch (_tab) {
      case 'level':
        return p.level;
      case 'pvp':
        return p.pvpWins;
      case 'monsters':
        return p.monsters;
      default:
        return p.gold;
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = _sorted(_tab);
    final playerName = PlayerRepository.instance.name;
    const tabs = [
      ('level', '🏆 УРОВЕНЬ'),
      ('pvp', '⚔️ PVP'),
      ('monsters', '👾 МОНСТРЫ'),
      ('gold', '💰 ЗОЛОТО'),
    ];
    return ModuleWindow(
      title: '🏆 ЗАЛ СЛАВЫ 🏆',
      actions: [
        IconButton(
          onPressed: _refresh,
          tooltip: 'Обновить',
          icon: const Icon(Icons.refresh, color: kGoldColor),
        ),
      ],
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final (id, label) in tabs)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: OutlinedButton(
                      onPressed: () => setState(() => _tab = id),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color: _tab == id
                                ? kGoldColor
                                : const Color(0x33FFD700)),
                        backgroundColor: _tab == id
                            ? const Color(0xFF2A2318)
                            : const Color(0xFF221D18),
                        minimumSize: const Size(140, 45),
                      ),
                      child: Text(label,
                          style: TextStyle(
                              color: _tab == id
                                  ? kGoldColor
                                  : const Color(0xFFCCCCCC),
                              fontSize: 13)),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(color: Color(0x4DFFD700)),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Text(_error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: Color(0xFFFF8080), fontSize: 14)))
                    : shown.isEmpty
                        ? const Center(
                            child: Text(
                                'Пока никто не попал в Зал Славы.\nНажми ОБНОВИТЬ',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: Color(0xFF999999), fontSize: 18)))
                        : ListView.builder(
                            padding: const EdgeInsets.all(10),
                            itemCount: shown.length,
                            itemBuilder: (context, i) {
                              final p = shown[i];
                              final top3 = i < 3;
                              final isMe = p.name == playerName;
                              final displayName = isMe
                                  ? '⭐ ${p.name} (ты)'
                                  : p.name;
                              final valueStr = _tab == 'gold'
                                  ? '${_formatNumber(_value(p))}💰'
                                  : '${_value(p)}';
                              return Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 5),
                                    child: Row(
                                      children: [
                                        Text(
                                          '${_rankPrefix(i)}${i + 1}.',
                                          style: TextStyle(
                                              color: top3
                                                  ? kGoldColor
                                                  : const Color(0xFFCCCCCC),
                                              fontSize: top3 ? 17 : 14),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(displayName,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                  color: isMe
                                                      ? kGoldColor
                                                      : const Color(
                                                          0xFFE5E5E5),
                                                  fontSize: 14)),
                                        ),
                                        Text('Ур. ${p.level}',
                                            style: const TextStyle(
                                                color: Color(0xFF999999),
                                                fontSize: 11)),
                                        const SizedBox(width: 10),
                                        Text(valueStr,
                                            style: TextStyle(
                                                color: top3
                                                    ? kGoldColor
                                                    : const Color(
                                                        0xFFCCCCCC),
                                                fontSize: 14,
                                                fontWeight:
                                                    FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                                  if (i < shown.length - 1)
                                    const Divider(
                                        color: Color(0x1AFFD700),
                                        height: 1),
                                ],
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
