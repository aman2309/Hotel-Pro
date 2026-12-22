import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../services/hotel_cloud_sync_service.dart';
import '../services/hotel_data_buffer.dart';
import '../services/hotel_firestore_service.dart';

/// Dining tables of the restaurant (names like "T1", "Garden 2"). Saved with
/// the hotel settings, so the app and the web app share them.
class RestaurantTableStore {
  RestaurantTableStore._();

  static const String storageKey = 'hotel_restaurant_tables';
  static final List<String> tables = [];

  static Future<void> load() async {
    final prefs = await HotelDataBuffer.getInstance();
    final raw = prefs.getString(storageKey);
    tables.clear();
    if (raw == null || raw.trim().isEmpty) {
      // First open: ready tables T1–T6 the owner can rename or remove.
      tables.addAll([for (var i = 1; i <= 6; i++) 'T$i']);
      await _save();
      return;
    }
    try {
      tables.addAll([
        for (final t in jsonDecode(raw) as List)
          if ('$t'.trim().isNotEmpty) '$t'.trim(),
      ]);
    } catch (_) {
      tables.clear();
    }
  }

  static Future<void> _save() async {
    final prefs = await HotelDataBuffer.getInstance();
    await prefs.setString(storageKey, jsonEncode(tables));
    await HotelCloudSyncService.instance.notifyLocalChanged();
  }

  static bool exists(String name, {String? except}) => tables.any(
    (t) =>
        t.toLowerCase() == name.trim().toLowerCase() &&
        t.toLowerCase() != except?.toLowerCase(),
  );

  /// Next free numbered name: T7 after T1–T6.
  static String nextName() {
    var n = tables.length + 1;
    while (exists('T$n')) {
      n += 1;
    }
    return 'T$n';
  }

  static Future<void> add(String name) async {
    tables.add(name.trim());
    await _save();
  }

  static Future<void> rename(String oldName, String name) async {
    final i = tables.indexOf(oldName);
    if (i < 0) return;
    tables[i] = name.trim();
    await _save();
  }

  static Future<void> remove(String name) async {
    tables.remove(name);
    await _save();
  }
}

/// Restaurant bill taxes the owner sets once: GST and service charge, each
/// on/off with its %. New table bills start with these. Saved with the hotel
/// settings (synced to the web app and other phones).
class RestaurantTaxStore {
  RestaurantTaxStore._();

  static const String storageKey = 'hotel_restaurant_tax';
  static bool gstOn = false;
  static double gstRate = 5;
  static bool serviceOn = false;
  static double serviceRate = 10;

  static Future<void> load() async {
    final prefs = await HotelDataBuffer.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.trim().isEmpty) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      gstOn = j['gstOn'] == true;
      gstRate = (j['gstRate'] as num?)?.toDouble() ?? gstRate;
      serviceOn = j['serviceOn'] == true;
      serviceRate = (j['serviceRate'] as num?)?.toDouble() ?? serviceRate;
    } catch (_) {}
  }

  static Future<void> save({
    required bool gstOn,
    required double gstRate,
    required bool serviceOn,
    required double serviceRate,
  }) async {
    if (gstOn == RestaurantTaxStore.gstOn &&
        gstRate == RestaurantTaxStore.gstRate &&
        serviceOn == RestaurantTaxStore.serviceOn &&
        serviceRate == RestaurantTaxStore.serviceRate) {
      return;
    }
    RestaurantTaxStore.gstOn = gstOn;
    RestaurantTaxStore.gstRate = gstRate;
    RestaurantTaxStore.serviceOn = serviceOn;
    RestaurantTaxStore.serviceRate = serviceRate;
    final prefs = await HotelDataBuffer.getInstance();
    await prefs.setString(
      storageKey,
      jsonEncode({
        'gstOn': gstOn,
        'gstRate': gstRate,
        'serviceOn': serviceOn,
        'serviceRate': serviceRate,
      }),
    );
    await HotelCloudSyncService.instance.notifyLocalChanged();
  }
}

class RestaurantBillItem {
  RestaurantBillItem({
    required this.code,
    required this.name,
    required this.rate,
    required this.quantity,
  });

  final int code;
  final String name;
  final int rate;
  int quantity;

  int get amount => rate * quantity;

  Map<String, dynamic> toJson() => {
    'code': code,
    'name': name,
    'rate': rate,
    'quantity': quantity,
    'amount': amount,
  };

  factory RestaurantBillItem.fromJson(Map<String, dynamic> json) =>
      RestaurantBillItem(
        code: (json['code'] as num?)?.toInt() ?? 0,
        name: '${json['name'] ?? ''}',
        rate: (json['rate'] as num?)?.toInt() ?? 0,
        quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      );
}

/// A food bill of a dining table. Open while guests are eating; settled
/// (paid) when they pay. Room food is not here: it goes on the room bill.
class RestaurantBill {
  RestaurantBill({
    required this.id,
    required this.billNo,
    required this.table,
    required this.items,
    required this.createdAtMs,
    this.discount = 0,
    this.gstRate = 0,
    this.serviceRate = 0,
    this.paymentMode = 'Cash',
    this.status = 'open',
    this.guestName = '',
    this.mobile = '',
    this.paidAtMs,
  });

  final String id;
  final int billNo;
  String table;
  final List<RestaurantBillItem> items;
  final int createdAtMs;
  int discount;
  double gstRate;
  double serviceRate;
  String paymentMode;
  String status;
  String guestName;
  String mobile;
  int? paidAtMs;

  bool get isOpen => status != 'paid';
  int get subtotal => items.fold(0, (a, i) => a + i.amount);
  int get taxable => subtotal > discount ? subtotal - discount : 0;
  int get service => (taxable * serviceRate / 100).round();
  // GST is charged on food and service charge together.
  int get gst => ((taxable + service) * gstRate / 100).round();
  int get total => taxable + service + gst;
  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(createdAtMs);
  DateTime get billedAt =>
      DateTime.fromMillisecondsSinceEpoch(paidAtMs ?? createdAtMs);

  Map<String, dynamic> toJson() => {
    'billNo': billNo,
    'table': table,
    'items': items.map((i) => i.toJson()).toList(),
    'discount': discount,
    'gstRate': gstRate,
    'serviceRate': serviceRate,
    'service': service,
    'subtotal': subtotal,
    'gst': gst,
    'total': total,
    'paymentMode': paymentMode,
    'status': status,
    'guestName': guestName,
    'mobile': mobile,
    'createdAtMs': createdAtMs,
    'paidAtMs': paidAtMs,
    'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
    'schemaVersion': 3,
  };

  factory RestaurantBill.fromJson(String id, Map<String, dynamic> json) =>
      RestaurantBill(
        id: id,
        billNo: (json['billNo'] as num?)?.toInt() ?? 0,
        table: '${json['table'] ?? ''}',
        items: [
          for (final i in (json['items'] as List? ?? const []))
            RestaurantBillItem.fromJson(Map<String, dynamic>.from(i as Map)),
        ],
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
        discount: (json['discount'] as num?)?.toInt() ?? 0,
        gstRate: (json['gstRate'] as num?)?.toDouble() ?? 0,
        serviceRate: (json['serviceRate'] as num?)?.toDouble() ?? 0,
        paymentMode: '${json['paymentMode'] ?? 'Cash'}',
        status: '${json['status'] ?? 'open'}',
        guestName: '${json['guestName'] ?? ''}',
        mobile: '${json['mobile'] ?? ''}',
        paidAtMs: (json['paidAtMs'] as num?)?.toInt(),
      );
}

/// Restaurant table bills in Firestore:
/// businesses/{businessId}/restaurantBills/{billId}.
/// Kept live, so every phone and the web app see the same open tables.
class RestaurantBillStore {
  RestaurantBillStore._();

  static final ValueNotifier<List<RestaurantBill>> bills = ValueNotifier([]);
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;
  static String? _listeningFor;

  static CollectionReference<Map<String, dynamic>> _col() {
    final businessId = HotelFirestoreService.instance.businessId;
    if (businessId == null || businessId.isEmpty) {
      throw StateError('Sign in again to use restaurant bills.');
    }
    return FirebaseFirestore.instance
        .collection(HotelFirestorePaths.businesses)
        .doc(businessId)
        .collection('restaurantBills');
  }

  /// Starts the live list (latest 1000 bills). Safe to call many times.
  static void listen() {
    final businessId = HotelFirestoreService.instance.businessId;
    if (businessId == null || businessId.isEmpty) return;
    if (_sub != null && _listeningFor == businessId) return;
    _sub?.cancel();
    _listeningFor = businessId;
    _sub = _col()
        .orderBy('createdAtMs', descending: true)
        .limit(1000)
        .snapshots()
        .listen(
          (snap) => bills.value = [
            for (final d in snap.docs) RestaurantBill.fromJson(d.id, d.data()),
          ],
          onError: (Object e) => debugPrint('[RestaurantBills] $e'),
        );
  }

  static List<RestaurantBill> get openBills =>
      bills.value.where((b) => b.isOpen).toList();

  static RestaurantBill? openBillFor(String table) {
    for (final b in bills.value) {
      if (b.isOpen && b.table.toLowerCase() == table.toLowerCase()) return b;
    }
    return null;
  }

  static RestaurantBill? byId(String id) {
    for (final b in bills.value) {
      if (b.id == id) return b;
    }
    return null;
  }

  static int _nextBillNo() {
    var max = 0;
    for (final b in bills.value) {
      if (b.billNo > max) max = b.billNo;
    }
    return max + 1;
  }

  /// Adds food to the table's open bill, or opens a new bill for it.
  static Future<RestaurantBill> addToTable(
    String table,
    List<RestaurantBillItem> food,
  ) async {
    var bill = openBillFor(table);
    if (bill == null) {
      final now = DateTime.now().millisecondsSinceEpoch;
      bill = RestaurantBill(
        id: 'rb_$now',
        billNo: _nextBillNo(),
        table: table,
        items: [],
        createdAtMs: now,
        gstRate: RestaurantTaxStore.gstOn ? RestaurantTaxStore.gstRate : 0,
        serviceRate: RestaurantTaxStore.serviceOn
            ? RestaurantTaxStore.serviceRate
            : 0,
      );
    }
    for (final f in food) {
      final same = bill.items.where((i) => i.code == f.code && i.rate == f.rate);
      if (same.isNotEmpty) {
        same.first.quantity += f.quantity;
      } else {
        bill.items.add(f);
      }
    }
    await save(bill);
    return bill;
  }

  static Future<void> save(RestaurantBill bill) => _write(
    _col().doc(bill.id).set(bill.toJson()),
  );

  static Future<void> delete(RestaurantBill bill) =>
      _write(_col().doc(bill.id).delete());

  /// Waits for the server, but not forever: offline writes stay queued by
  /// Firestore and reach the cloud when the internet is back.
  static Future<void> _write(Future<void> write) async {
    try {
      await write.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      return;
    }
  }
}
