import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/room.dart';
import '../services/cloud_sync_service.dart';
import '../services/hotel_data_buffer.dart';
import '../stores/bill_store.dart';
import '../stores/hotel_settings_store.dart';
import '../stores/restaurant_bill_store.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_button.dart';
import '../widgets/hotel_ui.dart';

const _tomato = Color(0xFFDC7A5E);
const _saffron = Color(0xFFEDB47E);
const _leaf = Color(0xFF4C9473);
const _berry = Color(0xFFA35C72);
const _cream = Color(0xFFFFFAF5);
const _ink = Color(0xFF4A3329);

/// One sold food line, from a table bill or a room bill.
class _Sale {
  const _Sale(this.name, this.qty, this.amount, this.at, {required this.room});
  final String name;
  final int qty;
  final int amount;
  final DateTime at;
  final bool room;
}

/// Restaurant numbers for a date range: table sales (paid bills), room food
/// (food added to room bills, checked out or still staying) and items sold.
class RestaurantStats {
  RestaurantStats._(this.from, this.to);

  final DateTime from; // inclusive, start of day
  final DateTime to; // exclusive
  int tableSales = 0;
  int tableBills = 0;
  int roomSales = 0;
  int roomOrders = 0;
  int discount = 0;
  final Map<String, int> modes = {};
  final Map<String, int> tables = {};
  final Map<String, (int, int)> items = {}; // name -> (qty, amount)
  final Map<DateTime, (int, int)> days = {}; // day -> (table, room)

  int get total => tableSales + roomSales;
  int get avgTableBill => tableBills == 0 ? 0 : (tableSales / tableBills).round();

  /// Room food from the room list saved on this device (current stays).
  static List<Room> _rooms = [];

  /// Loads checked-out bills and current rooms. Call before [of].
  static Future<void> load() async {
    RestaurantBillStore.listen();
    await BillStore.loadBills();
    try {
      final prefs = await HotelDataBuffer.getInstance();
      final raw = prefs.getString(CloudSyncService.roomKey);
      _rooms = raw == null
          ? []
          : [
              for (final r in jsonDecode(raw) as List)
                Room.fromJson(Map<String, dynamic>.from(r as Map)),
            ];
    } catch (_) {
      _rooms = [];
    }
  }

  static DateTime? _date(dynamic v) =>
      v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

  static int _int(dynamic v) =>
      v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;

  factory RestaurantStats.of(DateTime from, DateTime to) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day).add(const Duration(days: 1));
    final s = RestaurantStats._(start, end);
    bool inRange(DateTime d) => !d.isBefore(start) && d.isBefore(end);
    final sales = <_Sale>[];

    for (final b in RestaurantBillStore.bills.value) {
      if (b.isOpen || !inRange(b.billedAt)) continue;
      s.tableSales += b.total;
      s.tableBills += 1;
      s.discount += b.discount;
      s.modes[b.paymentMode] = (s.modes[b.paymentMode] ?? 0) + b.total;
      s.tables[b.table] = (s.tables[b.table] ?? 0) + b.total;
      _addDay(s, b.billedAt, b.total, 0);
      for (final i in b.items) {
        sales.add(_Sale(i.name, i.quantity, i.amount, b.billedAt, room: false));
      }
    }

    void roomFood(List<Map<String, dynamic>> charges, DateTime? fallback) {
      for (final c in charges) {
        if (c['type'] != 'food') continue;
        final at = _date(c['addedAt']) ?? fallback;
        if (at == null || !inRange(at)) continue;
        final amount = _int(c['amount']);
        s.roomSales += amount;
        s.roomOrders += 1;
        _addDay(s, at, 0, amount);
        sales.add(
          _Sale(
            '${c['name'] ?? 'Food'}',
            math.max(1, _int(c['quantity'])),
            amount,
            at,
            room: true,
          ),
        );
      }
    }

    for (final bill in BillStore.bills) {
      roomFood(bill.charges, bill.checkoutTime);
    }
    for (final room in _rooms) {
      roomFood(room.charges, null);
    }

    for (final sale in sales) {
      final key = sale.name.trim().isEmpty ? 'Food' : sale.name.trim();
      final old = s.items[key] ?? (0, 0);
      s.items[key] = (old.$1 + sale.qty, old.$2 + sale.amount);
    }
    return s;
  }

  static void _addDay(RestaurantStats s, DateTime at, int table, int room) {
    final day = DateTime(at.year, at.month, at.day);
    final old = s.days[day] ?? (0, 0);
    s.days[day] = (old.$1 + table, old.$2 + room);
  }

  /// Items by quantity sold, most first.
  List<MapEntry<String, (int, int)>> get topItems =>
      items.entries.toList()..sort((a, b) {
        final q = b.value.$1.compareTo(a.value.$1);
        return q != 0 ? q : b.value.$2.compareTo(a.value.$2);
      });
}

String _money(int v) {
  final s = v.abs().toString();
  // Indian grouping: 12,34,567
  if (s.length <= 3) return '${v < 0 ? '-' : ''}₹$s';
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${v < 0 ? '-' : ''}₹${parts.join(',')},$last3';
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

// -------------------------------------------------------------- Page

Future<void> showRestaurantReports(BuildContext context) async {
  await RestaurantStats.load();
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const RestaurantReportsPage()),
  );
}

/// Restaurant analytics: earnings from tables and rooms, top items, best
/// tables, payment modes and a day / month trend.
class RestaurantReportsPage extends StatefulWidget {
  const RestaurantReportsPage({super.key});

  @override
  State<RestaurantReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<RestaurantReportsPage> {
  int _period = 0;
  static const _periods = [
    'Today',
    'Yesterday',
    '7 days',
    'This month',
    'Last month',
    'This year',
    'All time',
  ];

  (DateTime, DateTime) _range() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return switch (_period) {
      0 => (today, today),
      1 => (
        today.subtract(const Duration(days: 1)),
        today.subtract(const Duration(days: 1)),
      ),
      2 => (today.subtract(const Duration(days: 6)), today),
      3 => (DateTime(now.year, now.month), today),
      4 => (
        DateTime(now.year, now.month - 1),
        DateTime(now.year, now.month, 0),
      ),
      5 => (DateTime(now.year), today),
      _ => (DateTime(2020), today),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFCE6DC),
        foregroundColor: _ink,
        surfaceTintColor: Colors.transparent,
        iconTheme: const IconThemeData(color: _ink),
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFFCE6DC), Color(0xFFFDF0DE)],
            ),
          ),
        ),
        title: const Text(
          'Restaurant reports',
          style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
        ),
      ),
      body: ValueListenableBuilder(
        valueListenable: RestaurantBillStore.bills,
        builder: (context, _, __) {
          final (from, to) = _range();
          final s = RestaurantStats.of(from, to);
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < _periods.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              showCheckmark: false,
                              selected: _period == i,
                              selectedColor: _tomato,
                              backgroundColor: Colors.white,
                              side: BorderSide(
                                color: _tomato.withValues(alpha: 0.3),
                              ),
                              labelStyle: TextStyle(
                                color: _period == i ? Colors.white : _tomato,
                                fontWeight: FontWeight.w700,
                              ),
                              label: Text(_periods[i]),
                              onSelected: (_) => setState(() => _period = i),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  RestaurantEarningCard(stats: s),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _Tile(
                          'Table bills',
                          '${s.tableBills}',
                          Icons.receipt_long_rounded,
                          _leaf,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Tile(
                          'Avg table bill',
                          _money(s.avgTableBill),
                          Icons.functions_rounded,
                          _saffron,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Tile(
                          'Room orders',
                          '${s.roomOrders}',
                          Icons.room_service_rounded,
                          _berry,
                        ),
                      ),
                    ],
                  ),
                  _TrendCard(stats: s),
                  _TopItemsCard(stats: s, limit: 15),
                  if (s.tables.isNotEmpty)
                    _RankCard(
                      title: 'Best tables',
                      icon: Icons.table_restaurant_rounded,
                      color: _leaf,
                      rows: s.tables,
                    ),
                  if (s.modes.isNotEmpty)
                    _RankCard(
                      title: 'Table payments',
                      icon: Icons.payments_rounded,
                      color: _saffron,
                      rows: s.modes,
                    ),
                  if (s.discount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'Discount given on table bills: ${_money(s.discount)}',
                        style: const TextStyle(color: CustomColors.muted),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Big earning card: total, split into tables and rooms.
class RestaurantEarningCard extends StatelessWidget {
  const RestaurantEarningCard({super.key, required this.stats});
  final RestaurantStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final tableShare = s.total == 0 ? 0.0 : s.tableSales / s.total;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [_tomato, _saffron],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: _tomato.withValues(alpha: 0.15),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Restaurant earning',
            style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
          ),
          Text(
            _money(s.total),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 32,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 10,
              child: s.total == 0
                  ? Container(color: Colors.white24)
                  : Row(
                      children: [
                        Expanded(
                          flex: math.max(1, (tableShare * 1000).round()),
                          child: Container(color: Colors.white),
                        ),
                        Expanded(
                          flex: math.max(1, ((1 - tableShare) * 1000).round()),
                          child: Container(color: const Color(0xFF8E4A38)),
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _split(
                  '🍽️  From tables',
                  s.tableSales,
                  '${s.tableBills} bill${s.tableBills == 1 ? '' : 's'}',
                ),
              ),
              Expanded(
                child: _split(
                  '🛏️  From rooms',
                  s.roomSales,
                  '${s.roomOrders} order${s.roomOrders == 1 ? '' : 's'}',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _split(String label, int amount, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
      Text(
        _money(amount),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
      Text(sub, style: const TextStyle(color: Colors.white70, fontSize: 11)),
    ],
  );
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, this.icon, this.color);
  final String label, value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: color.withValues(alpha: 0.25)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: CustomColors.muted),
        ),
      ],
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.icon, required this.color, required this.child});
  final String title;
  final IconData icon;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFF3E6D8)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 8),
            Text(
              title,
              style: TextStyle(
                color: color,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

/// Daily bars (up to 31 days) or monthly bars, tables and rooms stacked.
class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.stats});
  final RestaurantStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    if (s.total == 0) return const SizedBox.shrink();
    final spanDays = s.to.difference(s.from).inDays;
    if (spanDays <= 1) return const SizedBox.shrink();
    final bars = <(String, int, int)>[];
    if (spanDays <= 31) {
      for (var d = s.from; d.isBefore(s.to); d = DateTime(d.year, d.month, d.day + 1)) {
        final v = s.days[d] ?? (0, 0);
        bars.add(('${d.day}', v.$1, v.$2));
      }
    } else {
      // Months that have data, oldest first (last 12 at most).
      final byMonth = <DateTime, (int, int)>{};
      s.days.forEach((d, v) {
        final m = DateTime(d.year, d.month);
        final old = byMonth[m] ?? (0, 0);
        byMonth[m] = (old.$1 + v.$1, old.$2 + v.$2);
      });
      final months = byMonth.keys.toList()..sort();
      for (final m in months.skip(math.max(0, months.length - 12))) {
        bars.add((_months[m.month - 1], byMonth[m]!.$1, byMonth[m]!.$2));
      }
    }
    final maxV = bars.fold(1, (a, b) => math.max(a, b.$2 + b.$3));
    return _Card(
      title: spanDays <= 31 ? 'Day by day' : 'Month by month',
      icon: Icons.bar_chart_rounded,
      color: _tomato,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 150,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final b in bars)
                  Expanded(
                    child: Tooltip(
                      message: '${b.$1}: tables ${_money(b.$2)}, rooms ${_money(b.$3)}',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (b.$3 > 0)
                              Container(
                                height: 130 * b.$3 / maxV,
                                decoration: const BoxDecoration(
                                  color: _berry,
                                  borderRadius: BorderRadius.vertical(top: Radius.circular(3)),
                                ),
                              ),
                            if (b.$2 > 0)
                              Container(
                                height: 130 * b.$2 / maxV,
                                decoration: BoxDecoration(
                                  color: _leaf,
                                  borderRadius: b.$3 > 0
                                      ? null
                                      : const BorderRadius.vertical(top: Radius.circular(3)),
                                ),
                              ),
                            const SizedBox(height: 4),
                            Text(
                              b.$1,
                              maxLines: 1,
                              style: const TextStyle(fontSize: 9, color: CustomColors.muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Row(
            children: [
              _Legend(color: _leaf, text: 'Tables'),
              SizedBox(width: 14),
              _Legend(color: _berry, text: 'Rooms'),
            ],
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.text});
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 5),
      Text(text, style: const TextStyle(fontSize: 12, color: CustomColors.muted)),
    ],
  );
}

/// Best-selling items with quantity bars.
class _TopItemsCard extends StatelessWidget {
  const _TopItemsCard({required this.stats, required this.limit});
  final RestaurantStats stats;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final top = stats.topItems.take(limit).toList();
    if (top.isEmpty) {
      return const _Card(
        title: 'Top selling items',
        icon: Icons.local_fire_department_rounded,
        color: _tomato,
        child: Text(
          'No food sold in this period.',
          style: TextStyle(color: CustomColors.muted),
        ),
      );
    }
    final maxQty = top.first.value.$1;
    return _Card(
      title: 'Top selling items',
      icon: Icons.local_fire_department_rounded,
      color: _tomato,
      child: Column(
        children: [
          for (var i = 0; i < top.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == 0
                          ? _saffron
                          : i < 3
                          ? _tomato.withValues(alpha: 0.15)
                          : const Color(0xFFF3EEE8),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      i == 0 ? '🏆' : '${i + 1}',
                      style: TextStyle(
                        fontSize: i == 0 ? 13 : 12,
                        fontWeight: FontWeight.w800,
                        color: i < 3 ? _tomato : CustomColors.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                top[i].key,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text(
                              '${top[i].value.$1} sold · ${_money(top[i].value.$2)}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: CustomColors.muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: top[i].value.$1 / maxQty,
                            minHeight: 6,
                            backgroundColor: const Color(0xFFF7EDE3),
                            color: i < 3 ? _tomato : _saffron,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Ranked amounts (tables, payment modes).
class _RankCard extends StatelessWidget {
  const _RankCard({
    required this.title,
    required this.icon,
    required this.color,
    required this.rows,
  });
  final String title;
  final IconData icon;
  final Color color;
  final Map<String, int> rows;

  @override
  Widget build(BuildContext context) {
    final list = rows.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final maxV = list.isEmpty ? 1 : math.max(1, list.first.value);
    return _Card(
      title: title,
      icon: icon,
      color: color,
      child: Column(
        children: [
          for (final e in list.take(10))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 80,
                    child: Text(
                      e.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: e.value / maxV,
                        minHeight: 8,
                        backgroundColor: color.withValues(alpha: 0.12),
                        color: color,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _money(e.value),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------- Section for the Reports tab

/// Restaurant earning for the Reports date range (shown when the
/// restaurant is on).
class RestaurantReportSection extends StatefulWidget {
  const RestaurantReportSection({super.key, required this.from, required this.to});
  final DateTime from, to;

  @override
  State<RestaurantReportSection> createState() => _SectionState();
}

class _SectionState extends State<RestaurantReportSection> {
  @override
  void initState() {
    super.initState();
    if (HotelSettingsStore.restaurantEnabled) {
      RestaurantStats.load().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!HotelSettingsStore.restaurantEnabled) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: RestaurantBillStore.bills,
      builder: (context, _, __) {
        final s = RestaurantStats.of(widget.from, widget.to);
        final top = s.topItems.take(3).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CustomSectionTitle(
              'Restaurant earning',
              trailing: CustomButton.text(
                onPressed: () => showRestaurantReports(context),
                child: const Text('Open'),
              ),
            ),
            RestaurantEarningCard(stats: s),
            if (top.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 2),
                child: Text(
                  'Top: ${top.map((e) => '${e.key} (${e.value.$1})').join(', ')}',
                  style: const TextStyle(fontSize: 12, color: CustomColors.muted),
                ),
              ),
          ],
        );
      },
    );
  }
}
