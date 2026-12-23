import 'dart:convert';

import '../services/hotel_cloud_sync_service.dart';
import '../services/hotel_data_buffer.dart';
import '../services/hotel_record_ids.dart';

/// One booking that came from an OTA (OYO, Goibibo…). A simple record the
/// owner keeps for reference; it does not book a room.
class OtaBooking {
  OtaBooking({
    required this.id,
    required this.platform,
    required this.guestName,
    required this.checkIn,
    required this.days,
    this.bookingRef = '',
    this.rooms = '',
    this.guests = 1,
    this.amount = 0,
    this.perDay = 0,
    this.advance,
    this.commission = 0,
    this.notes = '',
    this.received = false,
    this.fromRoom = false,
  });

  final String id;
  String platform;
  String guestName;
  DateTime checkIn;
  int days;
  String bookingRef;
  String rooms;
  int guests;
  /// Total the OTA booking is worth (₹) for all days.
  int amount;

  /// Room rent per day (₹); 0 on older bookings, see [ratePerDay].
  int perDay;

  /// What the guest already paid the OTA (₹). Null on older bookings, where
  /// the whole amount was taken as paid to the OTA.
  int? advance;

  /// OTA commission on the total (₹). Earning = amount − commission.
  int commission;
  String notes;

  /// True once the [payout] is settled with the OTA.
  bool received;

  /// Made from Book room (source = this OTA), not added by hand.
  bool fromRoom;

  int get ratePerDay =>
      perDay > 0 ? perDay : (amount / (days < 1 ? 1 : days)).round();

  int get otaAdvance => advance ?? amount;

  /// What the hotel keeps from this booking.
  int get earning => amount - commission;

  /// What the OTA pays the hotel. Negative: the hotel owes the OTA, because
  /// its commission is more than the advance it collected.
  int get payout => otaAdvance - commission;

  /// What the guest still pays at the hotel.
  int get atHotel => amount > otaAdvance ? amount - otaAdvance : 0;

  DateTime get checkOut => checkIn.add(Duration(days: days < 1 ? 1 : days));

  Map<String, dynamic> toJson() => {
    'id': id,
    'platform': platform,
    'guestName': guestName,
    'checkIn': checkIn.toIso8601String(),
    'days': days,
    'bookingRef': bookingRef,
    'rooms': rooms,
    'guests': guests,
    'amount': amount,
    'perDay': perDay,
    if (advance != null) 'advance': advance,
    'commission': commission,
    'notes': notes,
    'received': received,
    'fromRoom': fromRoom,
  };

  static OtaBooking? fromJson(Map<String, dynamic> j) {
    final checkIn = DateTime.tryParse('${j['checkIn'] ?? ''}');
    if (checkIn == null) return null;
    int n(String k, int fallback) => (j[k] as num?)?.toInt() ?? fallback;
    return OtaBooking(
      id: '${j['id'] ?? HotelRecordIds.create('ota')}',
      platform: '${j['platform'] ?? ''}',
      guestName: '${j['guestName'] ?? ''}',
      checkIn: checkIn,
      days: n('days', 1),
      bookingRef: '${j['bookingRef'] ?? ''}',
      rooms: '${j['rooms'] ?? ''}',
      guests: n('guests', 1),
      amount: n('amount', 0),
      perDay: n('perDay', 0),
      advance: (j['advance'] as num?)?.toInt(),
      commission: n('commission', 0),
      notes: '${j['notes'] ?? ''}',
      received: j['received'] == true,
      fromRoom: j['fromRoom'] == true,
    );
  }
}

/// OTA names the hotel uses and their bookings. Saved with the hotel
/// settings, so it is backed up and shared by the app and the web app.
class OtaStore {
  OtaStore._();

  static const String storageKey = 'hotel_ota_bookings';

  /// Offered when adding an OTA; the owner can also type any name.
  static const List<String> suggestions = [
    'OYO',
    'Goibibo',
    'MakeMyTrip',
    'Booking.com',
    'Agoda',
    'Airbnb',
    'Cleartrip',
    'Yatra',
    'EaseMyTrip',
    'Expedia',
  ];

  static final List<String> platforms = [];

  /// Usual commission % of each OTA, used to fill new bookings.
  static final Map<String, double> commissionPct = {};
  static final List<OtaBooking> bookings = [];

  static Future<void> load() async {
    final prefs = await HotelDataBuffer.getInstance();
    final raw = prefs.getString(storageKey);
    platforms.clear();
    bookings.clear();
    commissionPct.clear();
    if (raw == null || raw.trim().isEmpty) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      for (final p in (data['platforms'] as List? ?? const [])) {
        final name = '$p'.trim();
        if (name.isNotEmpty && !platforms.contains(name)) platforms.add(name);
      }
      final pct = data['commissionPct'];
      if (pct is Map) {
        pct.forEach((k, v) {
          if (v is num) commissionPct['$k'] = v.toDouble();
        });
      }
      for (final b in (data['bookings'] as List? ?? const [])) {
        if (b is Map) {
          final booking = OtaBooking.fromJson(Map<String, dynamic>.from(b));
          if (booking != null) bookings.add(booking);
        }
      }
    } catch (_) {
      platforms.clear();
      bookings.clear();
    }
  }

  static Future<void> _save() async {
    final prefs = await HotelDataBuffer.getInstance();
    await prefs.setString(
      storageKey,
      jsonEncode({
        'platforms': platforms,
        'commissionPct': commissionPct,
        'bookings': bookings.map((b) => b.toJson()).toList(),
      }),
    );
    await HotelCloudSyncService.instance.notifyLocalChanged();
  }

  /// The OTA's usual commission (₹) on a booking [total]; 0 when no % is set.
  static int usualCommission(String? platform, int total) =>
      (total * (commissionPct[platform] ?? 0) / 100).round();

  static bool hasPlatform(String name) =>
      platforms.any((p) => p.toLowerCase() == name.trim().toLowerCase());

  static Future<void> addPlatform(String name) async {
    final n = name.trim();
    if (n.isEmpty || hasPlatform(n)) return;
    platforms.add(n);
    await _save();
  }

  /// Renames the OTA and its bookings.
  static Future<void> renamePlatform(String from, String to) async {
    final n = to.trim();
    final i = platforms.indexOf(from);
    if (i < 0 || n.isEmpty) return;
    platforms[i] = n;
    final pct = commissionPct.remove(from);
    if (pct != null) commissionPct[n] = pct;
    for (final b in bookings) {
      if (b.platform == from) b.platform = n;
    }
    await _save();
  }

  /// Removes the OTA from the list; its old bookings stay.
  static Future<void> removePlatform(String name) async {
    platforms.remove(name);
    await _save();
  }

  static Future<void> setCommission(String platform, double pct) async {
    if (pct <= 0) {
      commissionPct.remove(platform);
    } else {
      commissionPct[platform] = pct;
    }
    await _save();
  }

  static Future<void> saveBooking(OtaBooking booking) async {
    final i = bookings.indexWhere((b) => b.id == booking.id);
    if (i >= 0) {
      bookings[i] = booking;
    } else {
      bookings.add(booking);
    }
    await _save();
  }

  static Future<void> deleteBooking(String id) async {
    bookings.removeWhere((b) => b.id == id);
    await _save();
  }

  /// Marks the OTA payout of a booking as received (or not yet).
  static Future<void> setReceived(String id, bool received) async {
    for (final b in bookings) {
      if (b.id == id) b.received = received;
    }
    await _save();
  }

  static String newId() => HotelRecordIds.create('ota');
}
