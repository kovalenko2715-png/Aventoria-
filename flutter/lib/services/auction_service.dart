
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'player_repository.dart';

/// Аукцион: коллекция `auction` с лотами. Покупка и снятие лота —
/// одни транзакции: двойная покупка невозможна, деньги не теряются.
/// Комиссия аукциона — 5% с продажи.
class AuctionService {
  AuctionService._();
  static final AuctionService instance = AuctionService._();

  static const double feeRate = 0.05;

  CollectionReference<Map<String, dynamic>> get _lots =>
      FirebaseFirestore.instance.collection('auction');

  /// Комиссия с цены (округление вниз), минимум 0.
  static int fee(int price) => (price * feeRate).floor();

  static Map<String, dynamic> instanceFromLot(Map<String, dynamic> data) {
    return {
      'id': data['item_id'],
      'icon': data['icon'] ?? '📦',
      'name': data['name'],
      'level': data['level'] ?? 1,
      'type': data['type'] ?? 'material',
      'slot': data['slot'],
      'description': data['description'] ?? '',
      'durability': data['durability'] ?? -1,
      'price': (data['price'] as num?)?.toInt() ?? 0,
      'requirements': data['requirements'] ?? const {},
      'bonuses': data['bonuses'] ?? const {},
    };
  }

  /// Купить лот: атомарно — списание у покупателя, перевод продавцу
  /// (минус комиссия 5%), предмет в инвентарь, лот удаляется.
  /// Возвращает null при успехе, иначе текст ошибки.
  Future<String?> buyLot(String lotId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return 'Нужно войти в аккаунт';
    final lotRef = _lots.doc(lotId);
    final buyerRef = FirebaseFirestore.instance.collection('users').doc(uid);
    var payoutUid = '';
    var payoutName = '';
    var payoutAmount = 0;
    try {
      final result = await FirebaseFirestore.instance.runTransaction<String?>(
          (tx) async {
        final lotSnap = await tx.get(lotRef);
        if (!lotSnap.exists) return 'Лот уже купил кто-то другой';
        final data = lotSnap.data() ?? const {};
        final sellerUid = data['seller_uid']?.toString() ?? '';
        if (sellerUid == uid) return 'Это ваш собственный лот';
        if (sellerUid.isEmpty) return 'Лот повреждён: продавец не найден, покупка недоступна';
        final runePrice = (data['price_rune'] as num?)?.toInt() ?? 0;
        final useRune = runePrice > 0;
        final price =
            useRune ? runePrice : ((data['price'] as num?)?.toInt() ?? 0);
        final buyerSnap = await tx.get(buyerRef);
        final haveGold = (buyerSnap.data()?['gold'] as num?)?.toInt() ?? 0;
        final haveRune = (buyerSnap.data()?['rune'] as num?)?.toInt() ?? 0;
        if (useRune ? haveRune < price : haveGold < price) {
          return 'Недостаточно средств';
        }
        final inv = List<dynamic>.from(
            (buyerSnap.data()?['inventory'] as List<dynamic>?) ?? <dynamic>[]);
        inv.add(instanceFromLot(data));
        final buyerUpdate = <String, dynamic>{
          'inventory': inv,
          if (useRune) 'rune': FieldValue.increment(-price),
          if (!useRune) 'gold': FieldValue.increment(-price),
        };
        tx.update(buyerRef, buyerUpdate);
        if (sellerUid.isNotEmpty) {
          final payout = useRune ? 0 : price - fee(price);
          if (payout > 0) {
            tx.update(FirebaseFirestore.instance.collection('users').doc(sellerUid),
                {'gold': FieldValue.increment(payout)});
            payoutUid = sellerUid;
            payoutName = data['seller_name']?.toString() ?? '';
            payoutAmount = payout;
          }
        }
        tx.delete(lotRef);
        return null;
      });
      if (payoutUid.isNotEmpty && payoutAmount > 0) {
        await PlayerRepository.logIncome(payoutAmount, 'auction',
            uid: payoutUid, playerName: payoutName);
      }
      return result;
    } catch (e) {
      return 'Ошибка: $e';
    }
  }

  /// Снять свой лот с продажи — предмет возвращается в инвентарь.
  /// Возвращает null при успехе, иначе текст ошибки.
  Future<String?> cancelLot(String lotId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return 'Нужно войти в аккаунт';
    final lotRef = _lots.doc(lotId);
    final userRef = FirebaseFirestore.instance.collection('users').doc(uid);
    try {
      return await FirebaseFirestore.instance.runTransaction<String?>(
          (tx) async {
        final lotSnap = await tx.get(lotRef);
        if (!lotSnap.exists) return 'Лот уже не существует';
        final data = lotSnap.data() ?? const {};
        if (data['seller_uid']?.toString() != uid) {
          return 'Это не ваш лот';
        }
        final userSnap = await tx.get(userRef);
        final inv = List<dynamic>.from(
            (userSnap.data()?['inventory'] as List<dynamic>?) ?? <dynamic>[]);
        inv.add(instanceFromLot(data));
        tx.update(userRef, {'inventory': inv});
        tx.delete(lotRef);
        return null;
      });
    } catch (e) {
      return 'Ошибка: $e';
    }
  }
}
