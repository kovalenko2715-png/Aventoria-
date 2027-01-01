import 'package:flutter/material.dart';

import '../data/game_data.dart';
import '../main.dart';
import '../services/combat_service.dart';
import '../services/items_catalog.dart';
import '../services/player_repository.dart';
import '../widgets/game_image.dart';
import '../widgets/doll_panel.dart';
import '../widgets/module_window.dart';

int _findIndex(List<dynamic> inv, dynamic instance, int fallback) {
  final idx = inv.indexOf(instance);
  if (idx >= 0) return idx;
  return (fallback >= 0 && fallback < inv.length) ? fallback : -1;
}

Map<String, dynamic> _asStringMap(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return v.cast<String, dynamic>();
  return const {};
}

Map<String, dynamic> _itemInfo(Map<String, dynamic> instance) {
  final id = instance['id']?.toString() ?? '';
  final fromDb = ItemsCatalog.instance.itemById(id);
  if (fromDb.isNotEmpty) return fromDb;
  return {
    'name': instance['name']?.toString() ?? id,
    'icon': instance['icon']?.toString() ?? '📤',
    'type': instance['type']?.toString() ?? 'material',
    'level': instance['level'] ?? 1,
    'description': instance['description']?.toString() ?? 'Трофей.',
    'durability': instance['durability'] ?? -1,
    'price': instance['price'] ?? 0,
    'requirements': _asStringMap(instance['requirements']),
    'bonuses': _asStringMap(instance['bonuses']),
  };
}

const Color _okColor = Color(0xFF00FF00);
const Color _badColor = Color(0xFFFF0000);
const Color _bonusColor = Color(0xFF80FF80);

const Map<String, String> _bonusNames = {
  'attack': 'Атака',
  'defense': 'Защита',
  'strength': 'Сила',
  'agility': 'Ловкость',
  'intuition': 'Интуиция',
  'endurance': 'Выносливость',
  'wisdom': 'Мудрость',
  'max_mana': 'Максимум маны',
  'hp_restore': 'Восстановление HP',
  'mana_restore': 'Восстановление маны',
  'max_hp': 'Максимум HP',
  'crit_chance': 'Шанс крита',
  'crit_damage': 'Крит. урон',
  'evasion': 'Уклонение',
  'magic_find': 'Маг. фаинд',
  'exp_bonus': 'Бонус опыта',
  'gold_bonus': 'Бонус золота',
};

Widget _itemIconW(String? icon, double fontSize, {double? box}) {
  final iconText = (icon == null || icon.isEmpty) ? '📦' : icon;
  if (iconText.startsWith('http')) {
    return GameImage(iconText,
        width: box ?? fontSize * 1.4,
        height: box ?? fontSize * 1.4,
        fit: BoxFit.contain);
  }
  return Text(iconText, style: TextStyle(fontSize: fontSize));
}

class InventoryScreen extends StatelessWidget {
  const InventoryScreen({super.key});

  static const Map<String, String> slotLabels = {
    'wings': 'Крылья',
    'bracelet': 'Браслет',
    'mask': 'Маска',
    'helmet': 'Шлем',
    'armor': 'Броня',
    'gloves': 'Перчатки',
    'weapon': 'Оружие',
    'weapon2': 'Оружие 2',
    'pants': 'Штаны',
    'boots': 'Обувь',
    'cloak': 'Плащ',
    'necklace': 'Ожерелье',
    'earring1': 'Серьга',
    'earring2': 'Серьга',
    'shield': 'Щит',
    'shirt': 'Рубаха',
    'belt': 'Пояс',
    'ring1': 'Кольцо',
    'ring2': 'Кольцо',
    'bag': 'Сумка',
    'rune': 'Руна',
  };

  bool _canEquip(Map<String, dynamic> info) {
    final player = PlayerRepository.instance;
    if ((info['type']?.toString() ?? '') != 'equipment') return false;
    final playerLevel =
        (player.data?['level'] as num?)?.toInt() ?? 1;
    final itemLevel = (info['level'] as num?)?.toInt() ?? 1;
    if (playerLevel < itemLevel) return false;
    final stats = player.statsMap;
    final reqs = _asStringMap(info['requirements']);
    for (final key in reqs.keys) {
      final need = (reqs[key] as num?)?.toInt() ?? 0;
      final have = (stats[key] as num?)?.toInt() ?? 0;
      if (have < need) return false;
    }
    return true;
  }

  List<dynamic> _inventoryWithout(
      List<dynamic> inv, int index, int count, dynamic instance) {
    final resolved = _findIndex(inv, instance, index);
    if (resolved < 0) return inv;
    final entry =
        (inv[resolved] as Map<String, dynamic>? ?? const {}).cast<String, dynamic>();
    final qty = (entry['quantity'] as num?)?.toInt() ?? 1;
    final newInv = List<dynamic>.from(inv);
    if (qty - count <= 0) {
      newInv.removeAt(resolved);
    } else {
      newInv[resolved] = {...entry, 'quantity': qty - count};
    }
    return newInv;
  }

  Future<void> _consumeItem(BuildContext context, int index,
      Map<String, dynamic> info, dynamic instance) async {
    final player = PlayerRepository.instance;
    if (_findIndex(player.inventory, instance, index) < 0) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Предмета уже нет в инвентаре')));
      }
      return;
    }
    final inv = _inventoryWithout(player.inventory, index, 1, instance);
    await player.replaceInventory(inv);
    final bonuses = info['bonuses'] as Map<dynamic, dynamic>? ?? const {};
    final heal = (bonuses['hp_restore'] as num?)?.toInt() ?? 0;
    if (heal > 0) await player.healByHp(heal);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Использовано: ${info['name']}${heal > 0 ? ' (+$heal HP)' : ''}')));
    }
  }

  Future<void> _placeInQuickSlot(BuildContext context, int index,
      Map<String, dynamic> info, dynamic instance) async {
    final player = PlayerRepository.instance;
    final resolved = _findIndex(player.inventory, instance, index);
    if (resolved < 0) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Предмета уже нет в инвентаре')));
      }
      return;
    }
    final equipment =
        Map<String, dynamic>.from(player.data?['equipment'] ?? const {});
    final entry = (player.inventory[resolved] as Map<String, dynamic>? ?? const {})
        .cast<String, dynamic>();
    final id = entry['id']?.toString() ?? '';
    // Переносим по 1 штуке: сначала в слот с тем же предметом (стак до 10),
    // иначе в первый пустой. Инвентарь при этом уменьшается — без дублей.
    const maxStack = 10;
    String? target;
    var targetQty = 0;
    for (var i = 0; i < 4; i++) {
      final cur = equipment['quick$i'];
      if (cur is Map && cur['id']?.toString() == id) {
        final q = (cur['quantity'] as num?)?.toInt() ?? 1;
        if (q < maxStack) {
          target = 'quick$i';
          targetQty = q;
          break;
        }
      }
    }
    if (target == null) {
      for (var i = 0; i < 4; i++) {
        if (equipment['quick$i'] == null) {
          target = 'quick$i';
          break;
        }
      }
    }
    if (target == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Слоты расходников заняты')));
      }
      return;
    }
    if (targetQty > 0) {
      final cur = (equipment[target] as Map).cast<String, dynamic>();
      equipment[target] = {...cur, 'quantity': targetQty + 1};
    } else {
      equipment[target] = {
        'id': entry['id'],
        'quantity': 1,
        'icon': info['icon'],
        'name': info['name'],
      };
    }
    final newInv = _inventoryWithout(player.inventory, resolved, 1, instance);
    await player.replaceInventory(newInv);
    await player.replaceEquipment(equipment);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${info['name']} → в слот расходников')));
    }
  }

  Future<void> _equip(BuildContext context, int index,
      Map<String, dynamic> instance, Map<String, dynamic> info) async {
    final player = PlayerRepository.instance;
    var slot = info['slot']?.toString() ?? 'weapon';
    final equipment =
        Map<String, dynamic>.from(player.data?['equipment'] ?? const {});
    final newInv = List<dynamic>.from(player.inventory);
    final isTwo = info['two_handed'] == true;
    // Левая рука как в БК: либо щит, либо второе оружие. Двуручное занимает
    // обе руки — с ним ни щита, ни парного не бывает.
    if (slot == 'weapon') {
      if (isTwo) {
        for (final k in ['weapon2', 'shield']) {
          if (equipment[k] != null) {
            newInv.add(equipment[k]);
            equipment.remove(k);
          }
        }
      } else if (equipment['weapon'] != null) {
        final leftHandFree =
            equipment['weapon2'] == null && equipment['shield'] == null;
        if (leftHandFree) {
          newInv.add(equipment['weapon']);
          equipment.remove('weapon');
          slot = 'weapon2';
        }
      }
    } else if (slot == 'weapon2' || slot == 'shield') {
      final otherKey = slot == 'shield' ? 'weapon2' : 'shield';
      if (slot == 'weapon2' && isTwo) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Двуручное в левую руку нельзя')));
        }
        return;
      }
      if (CombatService.isTwoHanded(equipment['weapon'])) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Двуручное занимает обе руки — сними его')));
        }
        return;
      }
      if (equipment[otherKey] != null) {
        newInv.add(equipment[otherKey]);
        equipment.remove(otherKey);
      }
    }
    final previous = equipment[slot];
    final instanceSnapshot = {
      ...instance,
      'icon': info['icon'],
      'name': info['name'],
      'level': info['level'],
      'type': info['type'],
      'slot': info['slot'],
      'description': info['description'],
      'durability': info['durability'],
      'price': info['price'],
      'requirements': info['requirements'],
      'bonuses': info['bonuses'],
    };
    equipment[slot] = instanceSnapshot;
    if (previous != null && previous is Map<String, dynamic>) {
      newInv.add(previous);
    }
    // Индекс из диалога мог устареть — снимаем именно этот предмет.
    final removeIdx = _findIndex(newInv, instance, index);
    if (removeIdx >= 0) newInv.removeAt(removeIdx);
    await player.replaceInventory(newInv);
    await player.replaceEquipment(equipment);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Надето: ${info['name']} • $slot')));
    }
  }

  Future<void> _unequip(BuildContext context, String slot, dynamic equipped) async {
    final player = PlayerRepository.instance;
    if (equipped == null) return;
    final equipment =
        Map<String, dynamic>.from(player.data?['equipment'] ?? const {});
    equipment.remove(slot);
    final newInv = List<dynamic>.from(player.inventory)..add(equipped);
    await player.replaceInventory(newInv);
    await player.replaceEquipment(equipment);
  }

  Future<void> _drop(
      BuildContext context, int index, dynamic instance) async {
    final player = PlayerRepository.instance;
    if (_findIndex(player.inventory, instance, index) < 0) return;
    final inv = _inventoryWithout(player.inventory, index, 1, instance);
    await player.replaceInventory(inv);
  }

  void _showSlotPicker(BuildContext context, String slotKey) {
    final player = PlayerRepository.instance;
    final inv = player.inventory;
    final matches = <(int, Map<String, dynamic>, Map<String, dynamic>)>[];
    for (var i = 0; i < inv.length; i++) {
      final inst = inv[i] as Map<String, dynamic>? ?? const {};
      final info = _itemInfo(inst);
      final slot = info['slot']?.toString() ?? '';
      if (slot == slotKey || (slotKey == 'weapon2' && slot == 'weapon')) {
        matches.add((i, inst, info));
      }
    }
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          width: 440,
          constraints: const BoxConstraints(maxHeight: 430),
          decoration: BoxDecoration(
            color: const Color(0xFA1A1A1A),
            border: Border.all(color: kGoldColor.withOpacity(0.8), width: 2),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                            'Слот: ${slotLabels[slotKey] ?? slotKey}',
                            style: const TextStyle(
                                color: kGoldColor,
                                fontSize: 16,
                                fontWeight: FontWeight.w600)),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close, color: Colors.white70),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (matches.isEmpty)
                    const Text(
                        'В инвентаре нет предметов для этого слота',
                        style: TextStyle(color: Colors.white70, fontSize: 13))
                  else
                    for (final m in matches) ...[
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          _equip(context, m.$1, m.$2, m.$3);
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            border: Border.all(
                                color: kGoldColor.withOpacity(0.45)),
                            borderRadius: BorderRadius.circular(8),
                            color: const Color(0x33221D18),
                          ),
                          child: Row(
                            children: [
                              _itemIconW(m.$3['icon']?.toString(), 20,
                                  box: 28),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                    m.$3['name']?.toString() ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 13)),
                              ),
                              if (((m.$2['quantity'] as num?)?.toInt() ?? 1) > 1)
                                Text('x${(m.$2['quantity'] as num?)?.toInt() ?? 1}',
                                    style: const TextStyle(
                                        color: Colors.white70, fontSize: 12)),
                            ],
                          ),
                        ),
                      ),
                    ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showQuickSlotDetail(BuildContext context, int qi) {
    final player = PlayerRepository.instance;
    final equipment =
        Map<String, dynamic>.from(player.data?['equipment'] ?? const {});
    final raw = equipment['quick$qi'];
    if (raw is! Map) return;
    final entry = raw.cast<String, dynamic>();
    final info = _itemInfo(entry);
    final bonuses = info['bonuses'] as Map<dynamic, dynamic>? ?? const {};
    final heal = (bonuses['hp_restore'] as num?)?.toInt() ?? 0;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          width: 440,
          constraints: const BoxConstraints(maxHeight: 430),
          decoration: BoxDecoration(
            color: const Color(0xFA1A1A1A),
            border: Border.all(color: kGoldColor.withOpacity(0.8), width: 2),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _itemIconW(info['icon']?.toString(), 30, box: 40),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(info['name']?.toString() ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: kGoldColor,
                              fontSize: 18,
                              fontWeight: FontWeight.w600)),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close, color: Colors.white70),
                    ),
                  ],
                ),
                if (heal > 0) ...[
                  const SizedBox(height: 6),
                  Text('Восстановление HP: +$heal',
                      style: const TextStyle(
                          color: _bonusColor, fontSize: 14)),
                ],
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (heal > 0)
                      _detailButton('ИСПОЛЬЗОВАТЬ', () {
                        Navigator.pop(ctx);
                        () async {
                          final eq = Map<String, dynamic>.from(
                              player.data?['equipment'] ?? const {});
                          final cur =
                              eq['quick$qi'] as Map<dynamic, dynamic>?;
                          if (cur != null) {
                            final cm = cur.cast<String, dynamic>();
                            final q = (cm['quantity'] as num?)?.toInt() ?? 1;
                            if (q <= 1) {
                              eq.remove('quick$qi');
                            } else {
                              eq['quick$qi'] = {...cm, 'quantity': q - 1};
                            }
                            await player.replaceEquipment(eq);
                          }
                          await player.healByHp(heal);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                    content: Text(
                                        'Использовано: ${info['name']} (+$heal HP)')));
                          }
                        }();
                      }),
                    _detailButton('В ИНВЕНТАРЬ', () {
                      Navigator.pop(ctx);
                      () async {
                        final eq = Map<String, dynamic>.from(
                            player.data?['equipment'] ?? const {});
                        final cur = eq.remove('quick$qi');
                        await player.replaceEquipment(eq);
                        if (cur is Map) {
                          await player.addInventoryItem(
                              cur.cast<String, dynamic>());
                        }
                      }();
                    }),
                    const SizedBox(width: 10),
                    _detailButton('ОТМЕНА', () => Navigator.pop(ctx)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showItemDetail(
    BuildContext context, {
    required Map<String, dynamic> instance,
    required Map<String, dynamic> info,
    required bool equipped,
    dynamic equippedItem,
    int? index,
    String? slotKey,
  }) {
    final player = PlayerRepository.instance;
    final playerLevel = (player.data?['level'] as num?)?.toInt() ?? 1;
    final itemLevel = (info['level'] as num?)?.toInt() ?? 1;
    final reqs = _asStringMap(info['requirements']);
    final bonuses = _asStringMap(info['bonuses']);
    final stats = player.statsMap;
    final type = info['type']?.toString() ?? '';

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          width: 440,
          constraints: const BoxConstraints(maxHeight: 430),
          decoration: BoxDecoration(
            color: const Color(0xFA1A1A1A),
            border: Border.all(color: kGoldColor.withOpacity(0.8), width: 2),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _itemIconW(info['icon']?.toString(), 30,
                            box: 40),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(info['name']?.toString() ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: kGoldColor,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600)),
                        ),
                        // (иконка показана отдельно в слоте заголовка)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close, color: Colors.white70),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('Уровень предмета: $itemLevel',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 14)),
                    const SizedBox(height: 2),
                    Text('Ваш уровень: $playerLevel / $itemLevel',
                        style: TextStyle(
                            color: playerLevel >= itemLevel
                                ? _okColor
                                : _badColor,
                            fontSize: 14)),
                    if (slotKey == null &&
                        info['slot']?.toString() == 'weapon' &&
                        info['two_handed'] == true) ...[
                      const SizedBox(height: 2),
                      const Text('✌️ Двуручное — занимает обе руки',
                          style: TextStyle(color: kGoldColor, fontSize: 12)),
                    ] else if (slotKey == null &&
                        info['slot']?.toString() == 'weapon')
                      const Text('⚔️ Можно в обе руки (парное)',
                          style: TextStyle(
                              color: Colors.white54, fontSize: 12)),
                    if (reqs.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      const Text('Требования:',
                          style: TextStyle(
                              color: kGoldColor,
                              fontSize: 14,
                              fontWeight: FontWeight.w600)),
                      for (final key in reqs.keys)
                        () {
                          final need =
                              (reqs[key] as num?)?.toInt() ?? 0;
                          final have =
                              (stats[key] as num?)?.toInt() ?? 0;
                          final ok = have >= need;
                          return Text(
                              '${playerStatNames[key] ?? key}: $have / $need',
                              style: TextStyle(
                                  color: ok ? _okColor : _badColor,
                                  fontSize: 14));
                        }(),
                    ],
                    if (bonuses.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      const Text('Бонусы:',
                          style: TextStyle(
                              color: kGoldColor,
                              fontSize: 14,
                              fontWeight: FontWeight.w600)),
                      for (final key in bonuses.keys)
                        Text(
                            '${_bonusNames[key] ?? key}: +${bonuses[key]}',
                            style: const TextStyle(
                                color: _bonusColor, fontSize: 14)),
                    ],
                    const SizedBox(height: 6),
                    Text(info['description']?.toString() ?? '',
                        softWrap: true,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13)),
                    // Лор предмета — курсивная строка отдельным блоком.
                    if ((info['lore'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('📖 ${(info['lore'] ?? '').toString()}',
                          softWrap: true,
                          style: const TextStyle(
                              color: Color(0xFFCCB088),
                              fontSize: 12,
                              fontStyle: FontStyle.italic)),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        if (equipped)
                          _detailButton('СНЯТЬ', () {
                            Navigator.pop(ctx);
                            _unequip(
                                context, slotKey!, equippedItem ?? instance);
                          })
                        else ...[
                          if (type == 'equipment')
                            _detailButton(
                                'НАДЕТЬ',
                                index == null
                                    ? null
                                    : () {
                                        Navigator.pop(ctx);
                                        _equip(
                                            context, index, instance, info);
                                      },
                                disabled: !_canEquip(info)),
                          if (type == 'consumable' &&
                              bonuses.containsKey('hp_restore'))
                            _detailButton('ИСПОЛЬЗОВАТЬ', index == null
                                ? null
                                : () {
                                    Navigator.pop(ctx);
                                    _consumeItem(
                                        context, index, info, instance);
                                  }),
                          if (type == 'consumable')
                            _detailButton('В СЛОТ', index == null
                                ? null
                                : () {
                                    Navigator.pop(ctx);
                                    _placeInQuickSlot(
                                        context, index, info, instance);
                                  }),
                          _detailButton('ВЫБРОСИТЬ', index == null
                              ? null
                              : () {
                                  Navigator.pop(ctx);
                                  _drop(context, index, instance);
                                }),
                        ],
                        const SizedBox(width: 10),
                        _detailButton('ОТМЕНА', () => Navigator.pop(ctx)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    );
  }

  Widget _detailButton(String label, VoidCallback? onPressed,
      {bool disabled = false}) {
    final enabled = onPressed != null && !disabled;
    return SizedBox(
      height: 35,
      child: TextButton(
        onPressed: enabled ? onPressed : null,
        style: TextButton.styleFrom(
          backgroundColor:
              enabled ? const Color(0xFF2A2A2A) : Colors.transparent,
          side: BorderSide(
              color: enabled
                  ? kGoldColor.withOpacity(0.7)
                  : Colors.white24),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        child: Text(label,
            style: TextStyle(
                color: enabled ? Colors.white : Colors.white30,
                fontSize: 13,
                fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _itemCell(BuildContext context, int index,
      Map<String, dynamic> instance) {
    final info = _itemInfo(instance);
    final qty = (instance['quantity'] as num?)?.toInt() ?? 1;
    return InkWell(
      customBorder: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
      ),
      onTap: () => _showItemDetail(context,
          instance: instance,
          info: info,
          equipped: false,
          index: index),
      child: Container(
        width: 64,
        height: 76,
        decoration: BoxDecoration(
          border: Border.all(color: kGoldColor.withOpacity(0.55)),
          borderRadius: BorderRadius.circular(8),
          color: const Color(0x33221D18),
        ),
        padding: const EdgeInsets.all(3),
        child: Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Text(info['name']?.toString() ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 9)),
            ),
            Center(
              child: _itemIconW(info['icon']?.toString(), 22,
                  box: 30),
            ),
            if (qty > 1)
              Positioned(
                bottom: 0,
                right: 2,
                child: Text('x$qty',
                    style: const TextStyle(
                        color: Colors.white, fontSize: 11)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerRepository.instance;

    // Данные читаем внутри builder: иначе захватили бы списки на момент
    // первой сборки, и надевания/снятия не показывались без перезахода.
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final inventory = player.inventory;
        final equipment =
            (player.data?['equipment'] as Map<String, dynamic>?) ?? {};
        final look = player.data?['look']?.toString() ?? '';

        Widget equipColumn() {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DollPanel(
            equipment: equipment,
            look: look,
            onSlotTap: (slotKey) {
              final equipped = equipment[slotKey];
              if (equipped is Map<String, dynamic>) {
                _showItemDetail(
                    context,
                    instance: equipped,
                    info: _itemInfo(equipped),
                    equipped: true,
                    equippedItem: equipped,
                    slotKey: slotKey);
              } else {
                _showSlotPicker(context, slotKey);
              }
            },
          ),
          const SizedBox(height: 8),
          const Text('СЛОТЫ РАСХОДНИКОВ',
              style: TextStyle(
                  color: kGoldColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 4; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: GestureDetector(
                    onTap: equipment['quick$i'] is Map
                        ? () => _showQuickSlotDetail(context, i)
                        : null,
                    child: Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: kGoldColor.withOpacity(0.45)),
                        borderRadius: BorderRadius.circular(8),
                        color: const Color(0x33221D18),
                      ),
                      child: equipment['quick$i'] is Map
                          ? _itemIconW(
                              _itemInfo(equipment['quick$i']
                                  as Map<String, dynamic>)['icon']
                                  ?.toString(),
                              18,
                              box: 30)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    }

        return ModuleWindow(
          title: 'ИНВЕНТАРЬ',
      child: SingleChildScrollView(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 385, child: equipColumn()),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 520,
                    child: Column(
                      children: [
                        const Text('ИНВЕНТАРЬ',
                            style: TextStyle(
                                color: kGoldColor,
                                fontSize: 15,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        if (inventory.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: Text('Инвентарь пуст',
                                style: TextStyle(
                                    color: Colors.white54, fontSize: 13)),
                          )
                        else
                          // Wrap с фиксированными ячейками 64x76 — предметы
                          // всегда настоящегоразмера, тап по всей ячейке.
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (var i = 0; i < inventory.length; i++)
                                _itemCell(
                                    context,
                                    i,
                                    _asStringMap(inventory[i])),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
        ),
      },
    );
  }
}
