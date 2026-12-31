import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/player_repository.dart';
import '../services/world_boss_service.dart';
import '../widgets/module_window.dart';
import 'world_boss_battle_screen.dart';

/// Комната перед командным боем с боссом: все игроки ставят готовность,
/// создатель комнаты нажимает «В БОЙ» — дальше общий экран боя для всех.
class WorldBossRoomScreen extends StatefulWidget {
  final String roomId;
  const WorldBossRoomScreen({super.key, required this.roomId});

  @override
  State<WorldBossRoomScreen> createState() => _WorldBossRoomScreenState();
}

class _WorldBossRoomScreenState extends State<WorldBossRoomScreen> {
  StreamSubscription? _sub;
  Map<String, dynamic>? _room;
  String? _myUid;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _myUid = PlayerRepository.instance.uid;
    _sub = FirebaseFirestore.instance
        .collection('boss_rooms')
        .doc(widget.roomId)
        .snapshots()
        .listen((snap) {
      if (!snap.exists) return;
      final room = Map<String, dynamic>.from(snap.data()!);
      _room = room;
      if (room['status']?.toString() == 'active' && !_navigated) {
        _navigated = true;
        Navigator.of(context).pushReplacement(MaterialPageRoute(
            builder: (_) => WorldBossBattleScreen(roomId: widget.roomId)));
        return;
      }
      if (mounted) setState(() {});
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = _room;
    if (room == null) {
      return const ModuleWindow(
        title: '⚔️ КОМНАТА БОССА',
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final bossId = room['boss_id']?.toString() ?? '';
    final def = WorldBossService.instance.bossDefAny(bossId) ??
        const <String, dynamic>{};
    final players = Map<String, dynamic>.from(
        room['players'] as Map<dynamic, dynamic>? ?? const {});
    final lobbyReady = Map<String, dynamic>.from(
        room['lobby_ready'] as Map<dynamic, dynamic>? ?? const {});
    final isCreator = room['creator_uid']?.toString() == _myUid;
    final myReady = lobbyReady[_myUid] == true;
    final allReady = players.isNotEmpty &&
        players.keys.every((u) => lobbyReady[u] == true);
    return ModuleWindow(
      title: '⚔️ КОМНАТА БОССА',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(def['icon']?.toString() ?? '💀',
                    style: const TextStyle(fontSize: 34)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(room['boss_name']?.toString() ?? 'Босс',
                          style: const TextStyle(
                              color: kGoldColor,
                              fontSize: 17,
                              fontWeight: FontWeight.bold)),
                      Text(
                          '${def['location_name']?.toString() ?? ''} • Ур. ${def['level'] ?? '?'} • 👥 ${players.length}',
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('ИГРОКИ',
                style: TextStyle(
                    color: kGoldColor,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            for (final e in players.entries) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0x33221D18),
                  border: Border.all(color: kGoldColor.withOpacity(0.45)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                          '${(e.value as Map<dynamic, dynamic>?)?['name'] ?? 'Игрок'}${e.key == _myUid ? ' (вы)' : ''}${room['creator_uid']?.toString() == e.key ? ' 👑' : ''}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13)),
                    ),
                    Text(
                        lobbyReady[e.key] == true
                            ? '✅ Готов'
                            : '⏳ Ждёт',
                        style: TextStyle(
                            color: lobbyReady[e.key] == true
                                ? const Color(0xFF80FF80)
                                : Colors.white54,
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => WorldBossService.instance
                  .setLobbyReady(widget.roomId, !myReady),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0x80FFD700)),
                backgroundColor: const Color(0xFF221D18),
                minimumSize: const Size(double.infinity, 42),
              ),
              child: Text(
                myReady ? '✅ Готов — снять готовность' : 'Поставить готовность',
                style: const TextStyle(
                    color: kGoldColor,
                    fontSize: 13,
                    fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 10),
            if (isCreator)
              FilledButton(
                onPressed: allReady
                    ? () => WorldBossService.instance
                        .startBattle(widget.roomId)
                    : null,
                style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFB71C1C),
                    minimumSize: const Size(double.infinity, 46)),
                child: const Text('⚔️ В БОЙ',
                    style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              )
            else
              const Text('Ждём, пока создатель комнаты начнёт бой...',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 12)),
            if (isCreator && !allReady)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Кнопка боя — когда все игроки будут готовы.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 11)),
              ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () async {
                await WorldBossService.instance.leaveRoom(widget.roomId);
                if (mounted) Navigator.of(context).pop();
              },
              child: const Text('Покинуть комнату',
                  style: TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}
