import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../stores/ota_store.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'ota_history_page.dart';

/// Full-screen OTA bookings: the hotel's OTAs (OYO, Goibibo…) and a simple
/// record of bookings from each — guest, booking ID, dates, nights, amount.
Future<void> showOtaBookingsDialog(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const _OtaBookingsPage()),
    );

/// Add or edit one OTA booking. True when it was saved or deleted.
Future<bool> openOtaBookingForm(
  BuildContext context, {
  OtaBooking? booking,
}) async {
  await OtaStore.load();
  if (!context.mounted || (booking == null && OtaStore.platforms.isEmpty)) {
    return false;
  }
  final changed = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => _BookingForm(
        booking: booking,
        platform: booking?.platform ?? OtaStore.platforms.first,
      ),
    ),
  );
  return changed == true;
}

/// Asks, then deletes the booking. True when deleted.
Future<bool> confirmDeleteOtaBooking(
  BuildContext context,
  OtaBooking b,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Delete booking?'),
      content: Text(
        'The ${b.platform} booking of '
        '${b.guestName.isEmpty ? 'this guest' : b.guestName} will be removed.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: CustomColors.error),
          onPressed: () => Navigator.pop(d, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  await OtaStore.deleteBooking(b.id);
  return true;
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
String _date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
String _money(int v) {
  if (v < 0) return '-${_money(-v)}';
  final s = v.toString();
  if (s.length <= 3) return '₹$s';
  final last = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '₹${parts.join(',')},$last';
}

/// Same date and money text for the OTA history page and its PDF.
String otaDate(DateTime d) => _date(d);
String otaMoney(int v) => _money(v);

const _palette = [
  Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFFFB8C00), Color(0xFF3949AB),
  Color(0xFF8E24AA), Color(0xFF00897B), Color(0xFF6D4C41), Color(0xFFD81B60),
];
Color _colorOf(String platform) {
  const fixed = {
    'oyo': Color(0xFFE53935),
    'goibibo': Color(0xFFFB8C00),
    'makemytrip': Color(0xFF1E88E5),
    'booking.com': Color(0xFF003580),
    'agoda': Color(0xFF8E24AA),
    'airbnb': Color(0xFFFF5A5F),
  };
  return fixed[platform.toLowerCase()] ??
      _palette[platform.codeUnits.fold<int>(0, (a, b) => a + b) %
          _palette.length];
}

String _pctText(double v) =>
    v == v.roundToDouble() ? '${v.toInt()}' : '$v';

class _OtaBookingsPage extends StatefulWidget {
  const _OtaBookingsPage();

  @override
  State<_OtaBookingsPage> createState() => _OtaBookingsPageState();
}

class _OtaBookingsPageState extends State<_OtaBookingsPage> {
  final _search = TextEditingController();
  bool _loading = true;
  String? _filter; // null = all
  bool _upcoming = false;
  int _view = 0; // 0 = bookings list, 1 = analytics

  @override
  void initState() {
    super.initState();
    OtaStore.load().then((_) {
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<OtaBooking> get _shown {
    final q = _search.text.trim().toLowerCase();
    final today = DateUtils.dateOnly(DateTime.now());
    final list = OtaStore.bookings.where((b) {
      if (_filter != null && b.platform != _filter) return false;
      if (_upcoming && b.checkOut.isBefore(today)) return false;
      if (q.isEmpty) return true;
      return b.guestName.toLowerCase().contains(q) ||
          b.bookingRef.toLowerCase().contains(q) ||
          b.rooms.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) => b.checkIn.compareTo(a.checkIn));
    return list;
  }

  Future<void> _addPlatform() async {
    final added = await showDialog<(String, double)>(
      context: context,
      builder: (_) => const _AddPlatformDialog(),
    );
    if (added == null || added.$1.trim().isEmpty) return;
    final name = added.$1.trim();
    await OtaStore.addPlatform(name);
    if (added.$2 > 0) await OtaStore.setCommission(name, added.$2);
    if (mounted) setState(() => _filter = name);
  }

  /// All OTAs with their commission %: add, edit, remove.
  Future<void> _manageOtas() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (sheet, refresh) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheet).size.height * .75,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(
                    'Your OTAs',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                if (OtaStore.platforms.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'No OTA added yet.',
                      style: TextStyle(color: CustomColors.muted),
                    ),
                  ),
                for (final p in List<String>.of(OtaStore.platforms))
                  ListTile(
                    leading: CircleAvatar(
                      radius: 8,
                      backgroundColor: _colorOf(p),
                    ),
                    title: Text(
                      p,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      OtaStore.commissionPct[p] == null
                          ? 'No commission set'
                          : 'Commission ${_pctText(OtaStore.commissionPct[p]!)}%',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () async {
                            await _platformMenu(p);
                            refresh(() {});
                          },
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: CustomColors.error,
                          ),
                          onPressed: () async {
                            await _removePlatform(p);
                            refresh(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await _addPlatform();
                      refresh(() {});
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add OTA'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _removePlatform(String platform) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete $platform?'),
        content: const Text(
          'It is removed from your OTA list. Its old bookings stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CustomColors.error),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await OtaStore.removePlatform(platform);
    if (mounted) {
      setState(() => _filter = _filter == platform ? null : _filter);
    }
  }

  Future<void> _platformMenu(String platform) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text('Rename $platform'),
              onTap: () => Navigator.pop(sheet, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.percent_rounded),
              title: const Text('Set commission %'),
              subtitle: Text(
                OtaStore.commissionPct[platform] == null
                    ? 'Fills the commission on new bookings'
                    : 'Now ${OtaStore.commissionPct[platform]}%',
              ),
              onTap: () => Navigator.pop(sheet, 'commission'),
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: CustomColors.error,
              ),
              title: Text('Delete $platform'),
              subtitle: const Text('Old bookings stay in the list'),
              onTap: () => Navigator.pop(sheet, 'remove'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'remove') {
      await _removePlatform(platform);
      return;
    }
    if (action == 'commission') {
      final current = OtaStore.commissionPct[platform];
      final pc = TextEditingController(
        text: current == null ? '' : _pctText(current),
      );
      final value = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('$platform commission'),
          content: TextField(
            controller: pc,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onSubmitted: (v) => Navigator.pop(d, v),
            decoration: const InputDecoration(
              labelText: 'Commission %',
              suffixText: '%',
              helperText: 'Leave empty for no commission',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, pc.text),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (value == null) return;
      final pct = double.tryParse(value.trim()) ?? 0;
      await OtaStore.setCommission(platform, pct.clamp(0, 100).toDouble());
      if (mounted) setState(() {});
      return;
    }
    final c = TextEditingController(text: platform);
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Rename OTA'),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || name.trim() == platform) return;
    await OtaStore.renamePlatform(platform, name);
    if (mounted) {
      setState(() => _filter = _filter == platform ? name.trim() : _filter);
    }
  }

  Future<void> _deleteBooking(OtaBooking b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete booking?'),
        content: Text(
          'The ${b.platform} booking of '
          '${b.guestName.isEmpty ? 'this guest' : b.guestName} will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CustomColors.error),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await OtaStore.deleteBooking(b.id);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Booking deleted')),
    );
  }

  Future<void> _edit([OtaBooking? booking]) async {
    if (OtaStore.platforms.isEmpty && booking == null) {
      await _addPlatform();
      if (OtaStore.platforms.isEmpty || !mounted) return;
    }
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _BookingForm(
          booking: booking,
          platform: _filter ?? OtaStore.platforms.first,
        ),
      ),
    );
    if (changed == true && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final shown = _loading ? const <OtaBooking>[] : _shown;
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        title: const Text(
          'OTA bookings',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: CustomColors.background,
        surfaceTintColor: CustomColors.transparent,
        actions: [
          if (!_loading)
            TextButton.icon(
              onPressed: _manageOtas,
              icon: const Icon(Icons.tune_rounded),
              label: const Text('Manage OTAs'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: _loading || _view == 1
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _edit(),
              backgroundColor: CustomColors.button,
              foregroundColor: CustomColors.onButton,
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                'Add booking',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(
                              value: 0,
                              icon: Icon(Icons.list_alt_rounded),
                              label: Text('Bookings'),
                            ),
                            ButtonSegment(
                              value: 1,
                              icon: Icon(Icons.insights_rounded),
                              label: Text('Analytics'),
                            ),
                          ],
                          selected: {_view},
                          onSelectionChanged: (v) =>
                              setState(() => _view = v.first),
                        ),
                      ),
                    ),
                    if (_view == 1)
                      const Expanded(child: OtaAnalyticsView())
                    else ...[
                    _platformBar(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _search,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                hintText: 'Search guest, booking ID or room',
                                prefixIcon: const Icon(Icons.search_rounded),
                                isDense: true,
                                filled: true,
                                fillColor: CustomColors.surface,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(
                                    color: CustomColors.border,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(
                                    color: CustomColors.border,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilterChip(
                            label: const Text('Upcoming'),
                            selected: _upcoming,
                            onSelected: (v) => setState(() => _upcoming = v),
                          ),
                        ],
                      ),
                    ),
                    _summary(shown),
                    Expanded(
                      child: shown.isEmpty
                          ? _empty()
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                4,
                                16,
                                96,
                              ),
                              itemCount: shown.length,
                              itemBuilder: (_, i) => _card(shown[i]),
                            ),
                    ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  Widget _platformBar() {
    int count(String? p) => p == null
        ? OtaStore.bookings.length
        : OtaStore.bookings.where((b) => b.platform == p).length;
    Widget chip(String? p) {
      final selected = _filter == p;
      final color = p == null ? CustomColors.text : _colorOf(p);
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: GestureDetector(
          onLongPress: p == null ? null : () => _platformMenu(p),
          child: ChoiceChip(
            selected: selected,
            onSelected: (_) => setState(() => _filter = p),
            showCheckmark: false,
            selectedColor: color,
            backgroundColor: CustomColors.surface,
            side: BorderSide(color: selected ? color : CustomColors.border),
            label: Text(
              '${p ?? 'All'} · ${count(p)}',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : CustomColors.text,
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        children: [
          chip(null),
          for (final p in OtaStore.platforms) chip(p),
          ActionChip(
            avatar: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add OTA'),
            onPressed: _addPlatform,
            backgroundColor: CustomColors.availableTint,
            side: const BorderSide(color: CustomColors.available),
          ),
        ],
      ),
    );
  }

  Widget _summary(List<OtaBooking> list) {
    final nights = list.fold<int>(0, (t, b) => t + b.days);
    final amount = list.fold<int>(0, (t, b) => t + b.earning);
    Widget cell(String value, String label) => Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: CustomColors.muted),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: CustomSurface(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            cell('${list.length}', 'Bookings'),
            cell('$nights', 'Nights'),
            cell(_money(amount), 'Earning'),
          ],
        ),
      ),
    );
  }

  Widget _empty() => ListView(
    padding: const EdgeInsets.all(30),
    children: [
      const Icon(Icons.travel_explore_rounded, size: 56, color: CustomColors.muted),
      const SizedBox(height: 12),
      Text(
        OtaStore.platforms.isEmpty
            ? 'Add the OTAs your hotel uses (OYO, Goibibo, MakeMyTrip…), then save their bookings here.'
            : 'No bookings yet. Tap Add booking to save one.',
        textAlign: TextAlign.center,
        style: const TextStyle(color: CustomColors.muted, height: 1.4),
      ),
      if (OtaStore.platforms.isEmpty) ...[
        const SizedBox(height: 16),
        Center(
          child: FilledButton.icon(
            onPressed: _addPlatform,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add OTA'),
          ),
        ),
      ],
    ],
  );

  Widget _card(OtaBooking b) => OtaBookingCard(
    booking: b,
    onEdit: () => _edit(b),
    onDelete: () => _deleteBooking(b),
    onChanged: () => setState(() {}),
  );
}

/// One OTA booking: OTA, guest, dates, rooms, earning, Edit / Delete.
class OtaBookingCard extends StatelessWidget {
  const OtaBookingCard({
    super.key,
    required this.booking,
    required this.onEdit,
    required this.onDelete,
    this.onChanged,
  });
  final OtaBooking booking;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  /// Called after the payout is marked received / pending.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final b = booking;
    final color = _colorOf(b.platform);
    final today = DateUtils.dateOnly(DateTime.now());
    final staying =
        !today.isBefore(DateUtils.dateOnly(b.checkIn)) &&
        today.isBefore(DateUtils.dateOnly(b.checkOut));
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => onEdit(),
        child: CustomSurface(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      b.platform,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  if (staying) ...[
                    const SizedBox(width: 6),
                    const CustomStatusBadge(
                      label: 'Staying now',
                      color: CustomColors.available,
                    ),
                  ],
                  const Spacer(),
                  if (b.amount > 0)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _money(b.earning),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            color: CustomColors.available,
                          ),
                        ),
                        if (b.commission > 0)
                          Text(
                            '${_money(b.amount)} − ${_money(b.commission)}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: CustomColors.muted,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                b.guestName.isEmpty ? 'Guest' : b.guestName,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (b.bookingRef.isNotEmpty)
                Text(
                  'Booking ID: ${b.bookingRef}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: CustomColors.muted,
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _info(
                    Icons.calendar_month_rounded,
                    '${_date(b.checkIn)} → ${_date(b.checkOut)}',
                  ),
                  _info(
                    Icons.nights_stay_outlined,
                    '${b.days} ${b.days == 1 ? 'night' : 'nights'}',
                  ),
                  if (b.rooms.isNotEmpty)
                    _info(Icons.meeting_room_outlined, 'Room ${b.rooms}'),
                  _info(
                    Icons.people_outline_rounded,
                    '${b.guests} ${b.guests == 1 ? 'guest' : 'guests'}',
                  ),
                ],
              ),
              if (b.amount > 0) ...[
                const SizedBox(height: 6),
                Text(
                  '${_money(b.ratePerDay)}/day · total ${_money(b.amount)} · '
                  'advance ${_money(b.otaAdvance)} · '
                  'guest pays ${_money(b.atHotel)}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (b.notes.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  b.notes,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: CustomColors.muted,
                  ),
                ),
              ],
              const Divider(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (b.payout != 0)
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () async {
                            await OtaStore.setReceived(b.id, !b.received);
                            onChanged?.call();
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: b.received
                                ? CustomColors.available
                                : CustomColors.cleaning,
                          ),
                          icon: Icon(
                            b.received
                                ? Icons.check_circle_rounded
                                : Icons.hourglass_top_rounded,
                            size: 18,
                          ),
                          label: Text(
                            b.payout < 0
                                ? '${b.received ? 'Paid' : 'To pay'} ${b.platform} ${_money(-b.payout)}'
                                : '${b.received ? 'Received' : 'To receive'} ${_money(b.payout)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  TextButton.icon(
                    onPressed: () => onEdit(),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                  const SizedBox(width: 4),
                  TextButton.icon(
                    onPressed: () => onDelete(),
                    style: TextButton.styleFrom(
                      foregroundColor: CustomColors.error,
                    ),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _info(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: CustomColors.muted),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 12.5)),
    ],
  );
}

class _AddPlatformDialog extends StatefulWidget {
  const _AddPlatformDialog();

  @override
  State<_AddPlatformDialog> createState() => _AddPlatformDialogState();
}

class _AddPlatformDialogState extends State<_AddPlatformDialog> {
  final _name = TextEditingController();
  final _pct = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _pct.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(
    context,
    (_name.text.trim(), (double.tryParse(_pct.text.trim()) ?? 0).clamp(0, 100).toDouble()),
  );

  @override
  Widget build(BuildContext context) {
    final left = OtaStore.suggestions
        .where((s) => !OtaStore.hasPlatform(s))
        .toList();
    return AlertDialog(
      title: const Text('Add OTA'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (left.isNotEmpty) ...[
              const Text(
                'Tap one, or type a name',
                style: TextStyle(fontSize: 12.5, color: CustomColors.muted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in left)
                    ChoiceChip(
                      label: Text(s),
                      selected: _name.text.trim() == s,
                      onSelected: (_) => setState(() => _name.text = s),
                    ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'OTA name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pct,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onSubmitted: (_) => _done(),
              decoration: const InputDecoration(
                labelText: 'Commission %',
                suffixText: '%',
                helperText: 'Filled in its bookings automatically',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _name.text.trim().isEmpty ? null : _done,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _BookingForm extends StatefulWidget {
  const _BookingForm({this.booking, required this.platform});
  final OtaBooking? booking;
  final String platform;

  @override
  State<_BookingForm> createState() => _BookingFormState();
}

class _BookingFormState extends State<_BookingForm> {
  late String _platform = widget.booking?.platform ?? widget.platform;
  late DateTime _checkIn =
      widget.booking?.checkIn ?? DateUtils.dateOnly(DateTime.now());
  late final _guest = TextEditingController(text: widget.booking?.guestName);
  late final _ref = TextEditingController(text: widget.booking?.bookingRef);
  late final _days = TextEditingController(
    text: '${widget.booking?.days ?? 1}',
  );
  int get _nights => _int(_days);
  DateTime get _checkOut =>
      DateTime(_checkIn.year, _checkIn.month, _checkIn.day + _nights);
  static int _int(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;
  late final _rooms = TextEditingController(text: widget.booking?.rooms);
  late final _guests = TextEditingController(
    text: '${widget.booking?.guests ?? 1}',
  );
  late final _perDay = TextEditingController(
    text: widget.booking == null || widget.booking!.ratePerDay == 0
        ? ''
        : '${widget.booking!.ratePerDay}',
  );
  late final _advance = TextEditingController(
    text: widget.booking == null || widget.booking!.otaAdvance == 0
        ? ''
        : '${widget.booking!.otaAdvance}',
  );

  /// Per day × days. An older booking whose total does not divide evenly
  /// keeps its exact total until the rent or days change.
  int get _total {
    final b = widget.booking;
    if (b != null && _int(_perDay) == b.ratePerDay && _nights == b.days) {
      return b.amount;
    }
    return _int(_perDay) * _nights;
  }
  late final _commission = TextEditingController(
    text: widget.booking == null || widget.booking!.commission == 0
        ? ''
        : '${widget.booking!.commission}',
  );
  // A saved commission that differs from the OTA's usual % was typed by hand.
  late bool _commissionTyped =
      (widget.booking?.commission ?? 0) > 0 &&
      widget.booking!.commission !=
          OtaStore.usualCommission(
            widget.booking!.platform,
            widget.booking!.amount,
          );
  late final _notes = TextEditingController(text: widget.booking?.notes);

  /// Fills commission from the OTA's usual % until the owner types one.
  void _autoCommission() {
    if (_commissionTyped) return;
    final value = OtaStore.usualCommission(_platform, _total);
    _commission.text = value == 0 ? '' : '$value';
  }
  String? _error;

  @override
  void dispose() {
    for (final c in [
      _guest, _ref, _days, _rooms, _guests, _perDay, _advance, _commission,
      _notes,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate({required bool checkOut}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: checkOut && _nights > 0
          ? _checkOut
          : checkOut
          ? DateTime(_checkIn.year, _checkIn.month, _checkIn.day + 1)
          : _checkIn,
      firstDate: checkOut
          ? DateTime(_checkIn.year, _checkIn.month, _checkIn.day + 1)
          : DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (checkOut) {
        _days.text =
            '${(picked.difference(DateUtils.dateOnly(_checkIn)).inHours / 24).round()}';
        _autoCommission();
      } else {
        // Days stay the same; check-out moves with check-in.
        _checkIn = DateUtils.dateOnly(picked);
      }
    });
  }

  Widget _dateBox(String label, String value, IconData icon, VoidCallback onTap) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: Icon(icon),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      );

  Future<void> _save() async {
    final days = _nights;
    if (_guest.text.trim().isEmpty) {
      setState(() => _error = 'Enter the guest name.');
      return;
    }
    if (days < 1 || days > 365) {
      setState(() => _error = 'Enter days between 1 and 365.');
      return;
    }
    if (_total > 0 && _int(_advance) > _total) {
      setState(
        () => _error = 'Advance cannot be more than the total ${_money(_total)}.',
      );
      return;
    }
    final booking = OtaBooking(
      id: widget.booking?.id ?? OtaStore.newId(),
      platform: _platform,
      guestName: _guest.text.trim(),
      checkIn: _checkIn,
      days: days,
      bookingRef: _ref.text.trim(),
      rooms: _rooms.text.trim(),
      guests: int.tryParse(_guests.text.trim()) ?? 1,
      amount: _total,
      perDay: _int(_perDay),
      advance: _int(_advance),
      commission: _int(_commission),
      notes: _notes.text.trim(),
      received: widget.booking?.received ?? false,
      fromRoom: widget.booking?.fromRoom ?? false,
    );
    await OtaStore.saveBooking(booking);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete booking?'),
        content: Text(
          'The ${widget.booking!.platform} booking of '
          '${widget.booking!.guestName} will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CustomColors.error),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await OtaStore.deleteBooking(widget.booking!.id);
    if (mounted) Navigator.pop(context, true);
  }

  Widget _field(
    TextEditingController c,
    String label,
    IconData icon, {
    bool number = false,
    int lines = 1,
    TextCapitalization caps = TextCapitalization.none,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: c,
      maxLines: lines,
      textCapitalization: caps,
      keyboardType: number ? TextInputType.number : null,
      inputFormatters: number ? [FilteringTextInputFormatter.digitsOnly] : null,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );

  /// The bill: total for all days, less the advance, and the OTA's side.
  Widget _bill() {
    final total = _total;
    final advance = _int(_advance);
    final commission = _int(_commission);
    final left = total > advance ? total - advance : 0;
    final payout = advance - commission;
    Widget row(String label, String value, {Color? color, bool bold = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              Text(
                value,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 14),
      child: CustomSurface(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(
          children: [
            row(
              'Total (${_money(_int(_perDay))} × $_nights ${_nights == 1 ? 'day' : 'days'})',
              _money(total),
              bold: true,
            ),
            row('Advance paid to $_platform', '- ${_money(advance)}'),
            row(
              'Guest pays at hotel',
              _money(left),
              bold: true,
              color: CustomColors.cleaning,
            ),
            const Divider(height: 16),
            row(
              '$_platform commission',
              '- ${_money(commission)}',
              color: CustomColors.error,
            ),
            row(
              payout < 0 ? 'You pay $_platform' : '$_platform will pay you',
              _money(payout.abs()),
              color: payout < 0 ? CustomColors.error : null,
            ),
            row(
              'Your earning',
              _money(total - commission),
              bold: true,
              color: CustomColors.available,
            ),
          ],
        ),
      ),
    );
  }

  Widget _moneyField(
    TextEditingController c,
    String label,
    IconData icon,
    ValueChanged<String> onChanged, {
    String? helper,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      controller: c,
      onChanged: onChanged,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        helperText: helper,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final platforms = {
      ...OtaStore.platforms,
      _platform,
    }.toList();
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        title: Text(widget.booking == null ? 'Add OTA booking' : 'Edit booking'),
        backgroundColor: CustomColors.background,
        surfaceTintColor: CustomColors.transparent,
        actions: [
          if (widget.booking != null)
            IconButton(
              tooltip: 'Delete booking',
              onPressed: _delete,
              icon: const Icon(
                Icons.delete_outline_rounded,
                color: CustomColors.error,
              ),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
            children: [
              const Text(
                'OTA',
                style: TextStyle(fontSize: 12.5, color: CustomColors.muted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in platforms)
                    ChoiceChip(
                      label: Text(p),
                      selected: _platform == p,
                      showCheckmark: false,
                      selectedColor: _colorOf(p),
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: _platform == p ? Colors.white : CustomColors.text,
                      ),
                      onSelected: (_) => setState(() {
                        _platform = p;
                        _autoCommission();
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              _field(
                _guest,
                'Guest name',
                Icons.person_outline_rounded,
                caps: TextCapitalization.words,
              ),
              _field(_ref, 'OTA booking ID (optional)', Icons.tag_rounded),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _dateBox(
                      'Check-in',
                      _date(_checkIn),
                      Icons.login_rounded,
                      () => _pickDate(checkOut: false),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _moneyField(
                      _days,
                      'Days',
                      Icons.nights_stay_outlined,
                      (_) => setState(_autoCommission),
                    ),
                  ),
                ],
              ),
              _dateBox(
                'Check-out (optional)',
                _nights < 1 ? 'Filled from days' : _date(_checkOut),
                Icons.logout_rounded,
                () => _pickDate(checkOut: true),
              ),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      _rooms,
                      'Room no. (optional)',
                      Icons.meeting_room_outlined,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      _guests,
                      'Guests',
                      Icons.people_outline_rounded,
                      number: true,
                    ),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _moneyField(
                      _perDay,
                      'Amount per day ₹',
                      Icons.currency_rupee_rounded,
                      (_) => setState(_autoCommission),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _moneyField(
                      _advance,
                      'OTA advance ₹',
                      Icons.payments_outlined,
                      (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              _moneyField(
                _commission,
                'OTA commission ₹ (total)',
                Icons.percent_rounded,
                (_) => setState(() => _commissionTyped = true),
                helper: OtaStore.commissionPct[_platform] == null
                    ? null
                    : '${_pctText(OtaStore.commissionPct[_platform]!)}% of total amount',
              ),
              _bill(),
              _field(
                _notes,
                'Notes (optional)',
                Icons.notes_rounded,
                lines: 2,
                caps: TextCapitalization.sentences,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: CustomColors.error),
                  ),
                ),
              FilledButton(
                onPressed: _save,
                style: FilledButton.styleFrom(
                  backgroundColor: CustomColors.button,
                  foregroundColor: CustomColors.onButton,
                  padding: const EdgeInsets.symmetric(vertical: 17),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  'Save booking',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef OtaRow = ({
  String platform,
  int bookings,
  int nights,
  int amount,
  int commission,
  int toReceive,
  int received,
  int atHotel,
});

/// Bookings, nights, amount, commission and earning per OTA for check-ins
/// between [from] and [to] (null = all time).
class OtaStats {
  OtaStats(this.rows);
  final List<OtaRow> rows;

  int get bookings => rows.fold(0, (t, r) => t + r.bookings);
  int get nights => rows.fold(0, (t, r) => t + r.nights);
  int get amount => rows.fold(0, (t, r) => t + r.amount);
  int get commission => rows.fold(0, (t, r) => t + r.commission);
  int get earning => amount - commission;
  int get perNight => nights == 0 ? 0 : (earning / nights).round();

  /// OTA payouts still to come to the hotel, and already received.
  int toReceive = 0;
  int received = 0;

  static bool inRange(OtaBooking b, DateTime? from, DateTime? to) {
    final day = DateUtils.dateOnly(b.checkIn);
    if (from != null && day.isBefore(DateUtils.dateOnly(from))) return false;
    if (to != null && day.isAfter(DateUtils.dateOnly(to))) return false;
    return true;
  }

  static OtaStats of(DateTime? from, DateTime? to) {
    final map = <String, List<int>>{
      for (final p in OtaStore.platforms) p: [0, 0, 0, 0, 0, 0, 0],
    };
    for (final b in OtaStore.bookings) {
      if (!inRange(b, from, to)) continue;
      final r = map.putIfAbsent(b.platform, () => [0, 0, 0, 0, 0, 0, 0]);
      r[0]++;
      r[1] += b.days;
      r[2] += b.amount;
      r[3] += b.commission;
      r[b.received ? 5 : 4] += b.payout;
      r[6] += b.atHotel;
    }
    var toReceive = 0;
    var received = 0;
    for (final b in OtaStore.bookings) {
      if (!inRange(b, from, to)) continue;
      if (b.received) {
        received += b.payout;
      } else {
        toReceive += b.payout;
      }
    }
    final rows = <OtaRow>[
      for (final e in map.entries)
        (
          platform: e.key,
          bookings: e.value[0],
          nights: e.value[1],
          amount: e.value[2],
          commission: e.value[3],
          toReceive: e.value[4],
          received: e.value[5],
          atHotel: e.value[6],
        ),
    ]..sort((a, b) => (b.amount - b.commission).compareTo(a.amount - a.commission));
    return OtaStats(rows)
      ..toReceive = toReceive
      ..received = received;
  }

  /// Earning per month for the last [count] months, oldest first.
  static List<({String label, int earning, int bookings})> months(int count) {
    final now = DateTime.now();
    return [
      for (var i = count - 1; i >= 0; i--)
        () {
          final start = DateTime(now.year, now.month - i, 1);
          final end = DateTime(start.year, start.month + 1, 0);
          final s = OtaStats.of(start, end);
          return (
            label: _months[start.month - 1],
            earning: s.earning,
            bookings: s.bookings,
          );
        }(),
    ];
  }
}

/// Totals and per-OTA earning for [stats]; used by Reports and Analytics.
class OtaEarningCard extends StatelessWidget {
  const OtaEarningCard({super.key, required this.stats, this.from, this.to});
  final OtaStats stats;

  /// Dates of [stats] (null = all time); an OTA's history opens on them.
  final DateTime? from, to;

  @override
  Widget build(BuildContext context) {
    final rows = stats.rows.where((r) => r.bookings > 0).toList();
    final top = rows.isEmpty
        ? 0
        : rows.map((r) => r.amount - r.commission).reduce((a, b) => a > b ? a : b);
    return CustomSurface(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _OtaNumber('${stats.bookings}', 'Bookings'),
              _OtaNumber('${stats.nights}', 'Nights'),
              _OtaNumber(_money(stats.perNight), 'Per night'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _OtaNumber(_money(stats.amount), 'Booking amount'),
              _OtaNumber(
                _money(stats.commission),
                'Commission',
                color: CustomColors.error,
              ),
              _OtaNumber(
                _money(stats.earning),
                'Your earning',
                color: CustomColors.available,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: BoxDecoration(
              color: CustomColors.cleaningTint.withValues(alpha: .5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                _OtaNumber(
                  _money(stats.toReceive.abs()),
                  stats.toReceive < 0 ? 'To pay OTA' : 'To receive from OTA',
                  color: CustomColors.cleaning,
                ),
                _OtaNumber(
                  _money(stats.received.abs()),
                  stats.received < 0 ? 'Paid to OTA' : 'Received from OTA',
                  color: CustomColors.available,
                ),
              ],
            ),
          ),
          const Divider(height: 24),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(
                'No OTA check-ins in these dates.',
                style: TextStyle(fontSize: 12.5, color: CustomColors.muted),
              ),
            ),
          for (final r in rows) _OtaRowCard(row: r, top: top, from: from, to: to),
        ],
      ),
    );
  }
}

/// One OTA: bookings, amount, its commission, our share, still to come.
class _OtaRowCard extends StatelessWidget {
  const _OtaRowCard({
    required this.row,
    required this.top,
    this.from,
    this.to,
  });
  final DateTime? from, to;
  final OtaRow row;
  final int top;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final color = _colorOf(r.platform);
    Widget cell(String label, int value, Color? c) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _money(value),
              style: TextStyle(fontWeight: FontWeight.w800, color: c),
            ),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: CustomColors.muted),
          ),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  r.platform,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
              Text(
                '${r.bookings} ${r.bookings == 1 ? 'booking' : 'bookings'} · ${r.nights}N',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: CustomColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              cell('Booking amount', r.amount, null),
              cell('${r.platform} commission', r.commission, CustomColors.error),
              cell('Our share', r.amount - r.commission, CustomColors.available),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              cell(
                r.toReceive < 0 ? 'To pay OTA' : 'To receive',
                r.toReceive.abs(),
                CustomColors.cleaning,
              ),
              cell(
                r.received < 0 ? 'Paid to OTA' : 'Received',
                r.received.abs(),
                CustomColors.available,
              ),
              cell('Guest pays at hotel', r.atHotel, null),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: top <= 0
                  ? 0
                  : ((r.amount - r.commission) / top).clamp(0, 1).toDouble(),
              minHeight: 6,
              backgroundColor: CustomColors.border,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => showOtaHistory(
                context,
                platform: r.platform,
                from: from,
                to: to,
              ),
              icon: const Icon(Icons.history_rounded, size: 18),
              label: const Text('View history'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reports: OTA bookings and earning for the selected dates.
class OtaReportSection extends StatelessWidget {
  const OtaReportSection({super.key, required this.from, required this.to});
  final DateTime from, to;

  @override
  Widget build(BuildContext context) {
    if (OtaStore.platforms.isEmpty && OtaStore.bookings.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomSectionTitle(
          'OTA earning',
          trailing: CustomButton.text(
            onPressed: () => showOtaBookingsDialog(context),
            child: const Text('Open'),
          ),
        ),
        OtaEarningCard(stats: OtaStats.of(from, to), from: from, to: to),
      ],
    );
  }
}

/// OTA screen > Analytics: period, totals, per-OTA earning, last 6 months.
class OtaAnalyticsView extends StatefulWidget {
  const OtaAnalyticsView({super.key});

  @override
  State<OtaAnalyticsView> createState() => _OtaAnalyticsViewState();
}

class _OtaAnalyticsViewState extends State<OtaAnalyticsView> {
  int _period = 0;
  static const _periods = ['This month', 'Last month', 'This year', 'All time'];

  (DateTime?, DateTime?) _range() {
    final now = DateTime.now();
    return switch (_period) {
      0 => (DateTime(now.year, now.month, 1), DateTime(now.year, now.month + 1, 0)),
      1 => (DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0)),
      2 => (DateTime(now.year, 1, 1), DateTime(now.year, 12, 31)),
      _ => (null, null),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = _range();
    final stats = OtaStats.of(from, to);
    final months = OtaStats.months(6);
    final maxEarning = months.fold<int>(0, (m, x) => x.earning > m ? x.earning : m);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < _periods.length; i++)
              ChoiceChip(
                label: Text(_periods[i]),
                selected: _period == i,
                onSelected: (_) => setState(() => _period = i),
              ),
          ],
        ),
        const SizedBox(height: 12),
        OtaEarningCard(stats: stats, from: from, to: to),
        const CustomSectionTitle('Earning · last 6 months'),
        CustomSurface(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
          child: SizedBox(
            height: 170,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final m in months)
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          m.earning == 0 ? '' : _short(m.earning),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          height: maxEarning <= 0
                              ? 4
                              : 4 + 110 * (m.earning.clamp(0, maxEarning) / maxEarning),
                          margin: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            color: CustomColors.available,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          m.label,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: CustomColors.muted,
                          ),
                        ),
                        Text(
                          '${m.bookings}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: CustomColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _short(int v) {
    if (v >= 100000) return '₹${(v / 100000).toStringAsFixed(1)}L';
    if (v >= 1000) return '₹${(v / 1000).toStringAsFixed(1)}k';
    return '₹$v';
  }
}

class _OtaNumber extends StatelessWidget {
  const _OtaNumber(this.value, this.label, {this.color});
  final String value, label;
  final Color? color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11.5, color: CustomColors.muted),
        ),
      ],
    ),
  );
}
