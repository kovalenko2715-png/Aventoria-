import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/auction_service.dart';
import '../services/items_catalog.dart';
import '../services/player_repository.dart';
import '../widgets/game_image.dart';
import '../widgets/module_window.dart';

class AuctionScreen extends StatefulWidget {
  const AuctionScreen({super.key});

  @override
  State<AuctionScreen> createState() => _AuctionScreenState();
}

class _AuctionScreenState extends State<AuctionScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _search = TextEditingController();
  String _filter = 'all';
  String _sort = 'new';

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  CollectionReference<Map<String, dynamic>> get _lots =>
      FirebaseFirestore.instance.collection('auction');

  String get _myUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  // ---------- ПОКУПКА ----------

  Future<void> _buyLot(Map<String, dynamic> data, String lotId) async {
    final runePrice = (data['price_rune'] as num?)?.toInt() ?? 0;
    final goldPrice = (data['price'] as num?)?.toInt() ?? 0;
    final useRune = runePrice > 0;
    final price = useRune ? runePrice : goldPrice;
    final payout = useRune ? goldPrice : goldPrice - AuctionService.fee(goldPrice);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: Text('Купить «${data['name']}»?',
            style: const TextStyle(color: kGoldColor, fontSize: 16)),
        content: Text(
          'Цена: ${useRune ? '$price 🔮' : '$price 💰'}\n'
          'Продавец получит $payout 💰 (комиссия аукциона 5%).',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена',
                  style: TextStyle(color: Colors.white54))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Купить',
                  style: TextStyle(
                      color: kGoldColor, fontWeight: FontWeight.bold))),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final err = await AuctionService.instance.buyLot(lotId);
    if (!mounted) return;
    if (err == 'Недостаточно средств') {
      PlayerRepository.instance.reload();
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err ?? 'Куплено: ${data['name']} 🎉')));
  }

  // ---------- ПРОДАЖА ----------

  Future<void> _putLot(int index) async {
    final player = PlayerRepository.instance;
    final instance =
        player.inventory[index] as Map<String, dynamic>? ?? const {};
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: const Text('Выставить лот',
            style: TextStyle(color: kGoldColor, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${instance['name'] ?? ''}',
                style: const TextStyle(color: Colors.white, fontSize: 14)),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                  labelText: 'Цена в золоте',
                  labelStyle: TextStyle(color: Colors.white54)),
            ),
            const SizedBox(height: 6),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, v, _) {
                final p = int.tryParse(v.text) ?? 0;
                return Text(
                  'Комиссия аукциона 5%: ${AuctionService.fee(p)} 💰 — '
                  'ты получишь ${p - AuctionService.fee(p)} 💰',
                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                );
              },
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена',
                  style: TextStyle(color: Colors.white70))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Выставить',
                  style: TextStyle(
                      color: kGoldColor, fontWeight: FontWeight.bold))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final price = int.tryParse(controller.text) ?? 0;
    if (price <= 0) return;
    final uid = _myUid;
    if (uid.isEmpty) return;
    final fromDb =
        ItemsCatalog.instance.itemById(instance['id']?.toString() ?? '');
    final info = {...fromDb, ...instance};
    await _lots.add({
      'seller_uid': uid,
      'seller': player.name,
      'item_id': instance['id'],
      'name': info['name'],
      'icon': info['icon'] ?? '📦',
      'level': info['level'] ?? 1,
      'type': info['type'] ?? 'material',
      'slot': info['slot'],
      'description': info['description'] ?? '',
      'durability': info['durability'] ?? -1,
      'price': price,
      'price_rune': 0,
      'requirements': info['requirements'] ?? const {},
      'bonuses': info['bonuses'] ?? const {},
      'created_at': FieldValue.serverTimestamp(),
    });
    final inv = List<dynamic>.from(player.inventory)..removeAt(index);
    await player.replaceInventory(inv);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Лот выставлен за $price 💰')));
  }

  Future<void> _cancelLot(String lotId) async {
    final err = await AuctionService.instance.cancelLot(lotId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err ?? 'Лот снят, предмет вернулся в инвентарь')));
  }

  // ---------- ФИЛЬТРЫ ----------

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _apply(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final q = _search.text.trim().toLowerCase();
    var list = docs.where((d) {
      final data = d.data();
      if (q.isNotEmpty &&
          !(data['name']?.toString().toLowerCase().contains(q) ?? false)) {
        return false;
      }
      switch (_filter) {
        case 'equip':
          return data['type'] == 'equipment';
        case 'consumable':
          return data['type'] == 'consumable';
        case 'material':
          return data['type'] == 'material';
        case 'mine':
          return data['seller_uid']?.toString() == _myUid;
        default:
          return true;
      }
    }).toList();
    int price(QueryDocumentSnapshot<Map<String, dynamic>> d) =>
        ((d.data()['price_rune'] as num?)?.toInt() ?? 0) > 0
            ? (d.data()['price_rune'] as num?)?.toInt() ?? 0
            : (d.data()['price'] as num?)?.toInt() ?? 0;
    if (_sort == 'cheap') {
      list.sort((a, b) => price(a) - price(b));
    } else if (_sort == 'expensive') {
      list.sort((a, b) => price(b) - price(a));
    }
    return list;
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    return ModuleWindow(
      title: '⚖️ АУКЦИОН',
      maxWidth: 720,
      child: Column(
        children: [
          TabBar(
            controller: _tabs,
            labelColor: kGoldColor,
            unselectedLabelColor: Colors.white54,
            indicatorColor: kGoldColor,
            isScrollable: true,
            tabs: const [
              Tab(text: '🛒 ЛОТЫ'),
              Tab(text: '💰 ПРОДАТЬ'),
              Tab(text: '📋 МОИ ЛОТЫ'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _lotsTab(),
                _sellTab(),
                _myLotsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _lotsTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              prefixIcon:
                  const Icon(Icons.search, color: Colors.white38, size: 20),
              hintText: 'Поиск предмета...',
              hintStyle: const TextStyle(color: Colors.white24, fontSize: 12),
              isDense: true,
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0x33FFD700))),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: kGoldColor)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final (id, label) in const [
                ('all', 'ВСЕ'),
                ('equip', '⚔️ ЭКИПИРОВКА'),
                ('consumable', '🧪 РАСХОДНИКИ'),
                ('material', '📦 МАТЕРИАЛЫ'),
                ('mine', '⭐ МОИ ЛОТЫ'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(label,
                        style: TextStyle(
                            color: _filter == id
                                ? Colors.black
                                : const Color(0xFFCCCCCC),
                            fontSize: 11,
                            fontWeight: FontWeight.bold)),
                    selected: _filter == id,
                    selectedColor: kGoldColor,
                    backgroundColor: const Color(0xFF221D18),
                    side: const BorderSide(color: Color(0x33FFD700)),
                    onSelected: (_) => setState(() => _filter = id),
                  ),
                ),
              const VerticalDivider(width: 10),
              PopupMenuButton<String>(
                initialValue: _sort,
                onSelected: (v) => setState(() => _sort = v),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF221D18),
                    border: Border.all(color: const Color(0x33FFD700)),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _sort == 'new'
                        ? '🆕 НОВЫЕ'
                        : _sort == 'cheap'
                            ? '⬇️ ДЕШЕВЛЕ'
                            : '⬆️ ДОРОЖЕ',
                    style: const TextStyle(
                        color: kGoldColor,
                        fontSize: 11,
                        fontWeight: FontWeight.bold),
                  ),
                ),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'new', child: Text('Сначала новые')),
                  PopupMenuItem(
                      value: 'cheap', child: Text('Сначала дешёвые')),
                  PopupMenuItem(
                      value: 'expensive', child: Text('Сначала дорогие')),
                ],
              ),
            ]),
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _lots.orderBy('created_at', descending: true).snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = _apply(snap.data!.docs);
              if (docs.isEmpty) {
                return Center(
                    child: Text(
                        _search.text.isEmpty && _filter == 'all'
                            ? 'Лотов пока нет.\nСтань первым продавцом!'
                            : 'Ничего не найдено',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white38, fontSize: 14)));
              }
              return ListView(
                padding: const EdgeInsets.all(10),
                children: [for (final lot in docs) _lotCard(lot)],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _lotCard(QueryDocumentSnapshot<Map<String, dynamic>> lot) {
    final data = lot.data();
    final mine = data['seller_uid']?.toString() == _myUid;
    final runePrice = (data['price_rune'] as num?)?.toInt() ?? 0;
    final price = runePrice > 0
        ? '$runePrice 🔮'
        : '${(data['price'] as num?)?.toInt() ?? 0} 💰';
    final icon = data['icon']?.toString() ?? '📦';
    final isImage = icon.startsWith('images/') || icon.startsWith('http');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xE6221D18),
        border: Border.all(
            color: mine ? const Color(0x66FFD700) : const Color(0x33FFD700)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 42,
            height: 42,
            child: isImage
                ? GameImage(icon, fit: BoxFit.contain)
                : Text(icon, style: const TextStyle(fontSize: 26)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${data['name'] ?? '?'}  [Ур.${data['level'] ?? 1}]',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: kGoldColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
                Text(
                  mine
                      ? '⭐ Твой лот'
                      : 'Продавец: ${data['seller'] ?? 'Игрок'}',
                  style: TextStyle(
                      color: mine ? kGoldColor : Colors.white38,
                      fontSize: 11),
                ),
              ],
            ),
          ),
          Text(price,
              style: const TextStyle(
                  color: Color(0xFF80FF80),
                  fontSize: 14,
                  fontWeight: FontWeight.bold)),
          const SizedBox(width: 8),
          mine
              ? TextButton(
                  onPressed: () => _cancelLot(lot.id),
                  child: const Text('Снять',
                      style:
                          TextStyle(color: Color(0xFFFF8080), fontSize: 13)),
                )
              : TextButton(
                  onPressed: () => _buyLot(data, lot.id),
                  child: const Text('Купить',
                      style: TextStyle(
                          color: kGoldColor,
                          fontSize: 13,
                          fontWeight: FontWeight.bold)),
                ),
        ],
      ),
    );
  }

  /// Только мои лоты: что сейчас висит от моего имени. Без orderBy в запросе
  /// (сортировка на клиенте — не нужен составной индекс Firestore).
  Widget _myLotsTab() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _lots.where('seller_uid', isEqualTo: _myUid).snapshots(),
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: Text('Не удалось загрузить твои лоты',
                style: TextStyle(color: Colors.redAccent, fontSize: 12)),
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snap.data!.docs.toList()
          ..sort((a, b) {
            final ta = (a.data()['created_at'] as Timestamp?)?.millisecondsSinceEpoch ?? 0;
            final tb = (b.data()['created_at'] as Timestamp?)?.millisecondsSinceEpoch ?? 0;
            return tb.compareTo(ta);
          });
        if (docs.isEmpty) {
          return const Center(
            child: Text(
                'У тебя нет выставленных лотов.\n\nВкладка «💰 ПРОДАТЬ» — '
                'выставить предмет на аукцион.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 13)),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(10),
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('Твои лоты: покупатель купит их по твоей цене. '
                  '«Снять» — вернёт предмет в инвентарь.',
                  style: TextStyle(color: Colors.white54, fontSize: 12)),
            ),
            for (final lot in docs) _lotCard(lot),
          ],
        );
      },
    );
  }

  Widget _sellTab() {
    final player = PlayerRepository.instance;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final inv = player.inventory;
        if (inv.isEmpty) {
          return const Center(
              child: Text('Инвентарь пуст — продавать нечего',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, fontSize: 14)));
        }
        return ListView(
          padding: const EdgeInsets.all(10),
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                  'Комиссия аукциона — 5% с продажи. Предмет снимается с тебя, пока лот висит.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, fontSize: 11)),
            ),
            for (var i = 0; i < inv.length; i++) _sellRow(context, i),
          ],
        );
      },
    );
  }

  Widget _sellRow(BuildContext context, int index) {
    final player = PlayerRepository.instance;
    final instance =
        player.inventory[index] as Map<String, dynamic>? ?? const {};
    final fromDb =
        ItemsCatalog.instance.itemById(instance['id']?.toString() ?? '');
    final info = {...fromDb, ...instance};
    final icon = info['icon']?.toString() ?? '📦';
    final isImage = icon.startsWith('images/') || icon.startsWith('http');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xE6221D18),
        border: Border.all(color: const Color(0x33FFD700)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 38,
            height: 38,
            child: isImage
                ? GameImage(icon, fit: BoxFit.contain)
                : Text(icon, style: const TextStyle(fontSize: 24)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                '${info['name'] ?? ''}  ×${instance['quantity'] ?? 1}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14)),
          ),
          TextButton(
            onPressed: () => _putLot(index),
            child: const Text('Выставить',
                style: TextStyle(
                    color: kGoldColor,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}
