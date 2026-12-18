import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart';

/// Админ-экран: список игроков (поиск, золото, уровень),
/// бан/разбан, откат золота и топ дохода за сегодня (поиск
/// аномалий по журналу income_log: крупные суммы помечаются флагом).
class PlayersAdminScreen extends StatefulWidget {
  const PlayersAdminScreen({super.key});
  @override
  State<PlayersAdminScreen> createState() => _PlayersAdminScreenState();
}

class _PlayersAdminScreenState extends State<PlayersAdminScreen> {
  String _search = '';
  final Set<String> _flagged = {};
  final Map<String, int> _dayTotals = {};

  String _todayKey() {
    final n = DateTime.now();
    final m = n.month.toString().padLeft(2, '0');
    final d = n.day.toString().padLeft(2, '0');
    return '${n.year}$m$d';
  }

  Future<void> _rollbackGold(String uid, String name) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1b1b26),
        title: Text('Откат золота: ' + name,
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[-0-9]'))],
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Сколько забрать (например 5000, можно -100 чтобы ДОБАВИТЬ)',
            hintStyle: TextStyle(color: Colors.white38, fontSize: 12),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Применить')),
        ],
      ),
    );
    final delta = int.tryParse(ctrl.text.trim()) ?? 0;
    if (ok != true || delta == 0) return;
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).update(
          {'gold': FieldValue.increment(-delta)});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Готово')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Ошибка: ' + e.toString())));
      }
    }
  }

  Future<void> _toggleBan(String uid, String name, bool isBanned) async {
    if (isBanned) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: const Color(0xFF1b1b26),
          title: Text('Разбанить ' + name + '?',
              style: const TextStyle(color: Colors.white, fontSize: 16)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Разбанить')),
          ],
        ),
      );
      if (ok != true) return;
      await FirebaseFirestore.instance.collection('bans').doc(uid).delete();
      return;
    }
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1b1b26),
        title: Text('Бан: ' + name,
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'Причина',
              hintStyle: TextStyle(color: Colors.white38)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Забанить')),
        ],
      ),
    );
    if (ok != true) return;
    final reason = ctrl.text.trim().isEmpty ? 'нарушение правил' : ctrl.text.trim();
    await FirebaseFirestore.instance.collection('bans').doc(uid).set({
      'reason': reason,
      'name': name,
      'at': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _resolveReport(String docId) async {
    await FirebaseFirestore.instance.collection('reports').doc(docId).update(
      {'status': 'ok'});
  }

  @override
  Widget build(BuildContext context) {
    final today = _todayKey();
    return Scaffold(
      backgroundColor: const Color(0xFF101018),
      appBar: AppBar(
        backgroundColor: const Color(0xFF16161f),
        title: const Text('Игроки: список, бан, откат',
            style: TextStyle(color: kGoldColor, fontSize: 16)),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: 'Поиск по имени или почте',
              hintStyle: TextStyle(color: Colors.white38),
              prefixIcon: Icon(Icons.search, color: Colors.white38),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
          ),
        ),
        // Жалобы (авто-детект крупных начислений)
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('reports')
              .where('status', isEqualTo: 'new')
              .limit(20)
              .snapshots(),
          builder: (context, repSnap) {
            final reports = repSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
            if (reports.isEmpty) return const SizedBox.shrink();
            return Container(
              width: double.infinity,
              color: const Color(0xFF2a0f0f),
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('🚨 Подозрительные начисления (' + reports.length.toString() + ')',
                      style: const TextStyle(color: Colors.redAccent,
                          fontSize: 12, fontWeight: FontWeight.bold)),
                  for (final r in reports.take(5))
                    Row(children: [
                      Expanded(
                        child: Text(
                          (r.data()['name']?.toString() ?? '') + ' — ' +
                          (r.data()['reason']?.toString() ?? ''),
                          style: const TextStyle(color: Colors.redAccent, fontSize: 11),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _resolveReport(r.id),
                        child: const Text('Ок',
                            style: TextStyle(fontSize: 11))),
                    ]),
                ],
              ),
            );
          },
        ),
        // Топ дохода за сегодня (аномалии помечены флагом)
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('income_log')
              .where('day', isEqualTo: today)
              .limit(300)
              .snapshots(),
          builder: (context, incSnap) {
            final rows = <Map<String, dynamic>>[];
            for (final d in
                incSnap.data?.docs ??
                const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
              final e = d.data();
              rows.add({
                'uid': e['uid']?.toString() ?? '',
                'amount': (e['amount'] as num?)?.toInt() ?? 0,
                'source': e['source']?.toString() ?? '',
                'name': e['name']?.toString() ?? '',
              });
            }
            rows.sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
            final top = rows.take(15).toList();
            final totals = <String, int>{};
            for (final r in rows) {
              final u = r['uid'] as String;
              totals[u] = (totals[u] ?? 0) + (r['amount'] as int);
            }
            _flagged
              ..clear()
              ..addAll(totals.entries.where((e) => e.value > 20000).map((e) => e.key))
              ..addAll(rows.where((r) => (r['amount'] as int) > 100000).map((r) => r['uid'] as String));
            _dayTotals
              ..clear()
              ..addAll(totals);
            return Container(
              width: double.infinity,
              color: const Color(0xFF16161f),
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Топ дохода за сегодня (аномалии с флагом)',
                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                  const SizedBox(height: 4),
                  if (top.isEmpty)
                    const Text('Пока пусто',
                        style: TextStyle(color: Colors.white24, fontSize: 12)),
                  for (final r in top)
                    Text(
                      ((r['amount'] as int) > 100000 ? '  🚩 ' : '  • ') +
                      (r['name'] as String) +
                      '  +' + (r['amount'] as int).toString() +
                      '  (' + (r['source'] as String) + ')',
                      style: TextStyle(
                        fontSize: 12,
                        color: (r['amount'] as int) > 100000
                            ? Colors.redAccent
                            : Colors.white70,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        // Список игроков
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('users')
                .orderBy('gold', descending: true)
                .limit(100)
                .snapshots(),
            builder: (context, snap) {
              if (snap.hasError) {
                return Center(child: Text('Ошибка: ' + snap.error.toString(),
                    style: const TextStyle(color: Colors.redAccent)));
              }
              if (!snap.hasData) {
                return const Center(
                    child: CircularProgressIndicator(color: kGoldColor));
              }
              final docs = snap.data!.docs.where((d) {
                if (_search.isEmpty) return true;
                final e = d.data();
                final name = e['name']?.toString().toLowerCase() ?? '';
                final email = e['email']?.toString().toLowerCase() ?? '';
                return name.contains(_search) || email.contains(_search);
              }).toList();
              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (context, i) {
                  final d = docs[i];
                  final e = d.data();
                  final name = e['name']?.toString() ?? '(без имени)';
                  final email = e['email']?.toString() ?? '';
                  final gold = (e['gold'] as num?)?.toInt() ?? 0;
                  final level = (e['level'] as num?)?.toInt() ?? 1;
                  final uid = d.id;
                  return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    future: FirebaseFirestore.instance
                        .collection('bans')
                        .doc(uid)
                        .get(),
                    builder: (context, banSnap) {
                      final banned = banSnap.data?.exists == true;
                      final flag = _flagged.contains(uid);
                      return Card(
                        color: const Color(0xFF1b1b26),
                        margin: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (flag ? '🚩 ' : '') +
                                name +
                                '  •  ур. ' + level.toString() +
                                '  •  ' + gold.toString() + ' золота',
                                style: TextStyle(
                                  color: flag ? Colors.redAccent : kGoldColor,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (_dayTotals[uid] != null && _dayTotals[uid]! > 0)
                                Text('Доход за сегодня: +' + _dayTotals[uid].toString(),
                                    style: TextStyle(
                                        color: (_dayTotals[uid] ?? 0) > 20000
                                            ? Colors.redAccent
                                            : Colors.white54,
                                        fontSize: 11)),
                              if (email.isNotEmpty)
                                Text(email,
                                    style: const TextStyle(
                                        color: Colors.white38, fontSize: 11)),
                              if (banned)
                                const Text('ЗАБАНЕН',
                                    style: TextStyle(
                                        color: Colors.redAccent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              Row(children: [
                                TextButton(
                                  onPressed: () => _rollbackGold(uid, name),
                                  child: const Text('💰 Откат золота'),
                                ),
                                TextButton(
                                  onPressed: () => _toggleBan(uid, name, banned),
                                  child: Text(banned ? '✅ Разбанить' : '🔨 Бан',
                                      style: TextStyle(
                                          color: banned
                                              ? Colors.greenAccent
                                              : Colors.redAccent)),
                                ),
                              ]),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
