import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../stores/hotel_settings_store.dart';
import '../models/room.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import '../widgets/hotel_room_card.dart';
import '../widgets/future_booking_badge.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../dialogs/reports_dialog.dart';
import '../dialogs/referral_dialog.dart';
import '../dialogs/ask_ai_dialog.dart';
import '../dialogs/ota_bookings_dialog.dart';
import '../stores/ota_store.dart';
import '../services/referral_service.dart';
import '../widgets/hotel_cloud_status_chip.dart';
import '../widgets/settings_footer.dart';

class HotelDashboardView extends StatefulWidget {
  const HotelDashboardView({
    super.key,
    required this.hotelName,
    required this.rooms,
    required this.onAction,
    required this.onOpenRoom,
    required this.onRefresh,
    this.membershipBanner,
    this.roomsLoading = false,
    this.onEditRoom,
    this.onDeleteRoom,
    this.onSettingsSaved,
  });
  final bool roomsLoading;
  final String hotelName;
  final List<Room> rooms;
  final ValueChanged<String> onAction;
  final ValueChanged<Room> onOpenRoom;
  final Future<void> Function() onRefresh;
  final Widget? membershipBanner;
  final Future<void> Function(Room)? onEditRoom, onDeleteRoom;
  final VoidCallback? onSettingsSaved;
  @override
  State<HotelDashboardView> createState() => _HotelDashboardViewState();
}

class _HotelDashboardViewState extends State<HotelDashboardView> {
  int _section = 0;
  bool _sidebarCollapsed = false;
  String? _status;
  int? _busyRoom;
  // Home OTA strip, above the room cards: null = all upcoming bookings,
  // else the bookings of that day.
  DateTime? _otaDay;

  @override
  void initState() {
    super.initState();
    ReferralService.instance.loadScheme().then((_) {
      if (mounted) setState(() {});
    });
    OtaStore.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  static const _states = [
    ('EMPTY', 'Available', CustomColors.available, CustomColors.availableTint),
    ('BOOKED', 'Booked', CustomColors.booked, CustomColors.bookedTint),
    ('CLEANING', 'Cleaning', CustomColors.cleaning, CustomColors.cleaningTint),
    ('CLOSED', 'Closed', CustomColors.closed, CustomColors.closedTint),
  ];
  static const _actions = [
    ('add', 'Add room', Icons.add_home_outlined),
    ('edit', 'Edit room', Icons.edit_outlined),
    ('customers', 'Guests', Icons.people_outline_rounded),
    ('reports', 'Reports', Icons.insights_rounded),
    ('history', 'History', Icons.history_rounded),
    ('restaurant', 'Restaurant', Icons.restaurant_menu_rounded),
    ('expenses', 'Expenses', Icons.account_balance_wallet_outlined),
    ('settings', 'Hotel settings', Icons.tune_rounded),
    ('delete', 'Delete room', Icons.delete_outline_rounded),
    ('contact', 'Contact us', Icons.support_agent_rounded),
    ('plans', 'Membership plans', Icons.workspace_premium_outlined),
    ('tutorials', 'Tutorials', Icons.smart_display_outlined),
    ('logout', 'Sign out', Icons.logout_rounded),
  ];
  Future<void> _options() async {
    final action = await showCustomBottomSheet<String>(
      context: context,
      builder: (context) => CustomDialog(
        title: const Text('Hotel options'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final a in _actions.where((a) => _shown(a.$1)))
              ListTile(
                leading: Icon(
                  a.$3,
                  color: a.$1 == 'logout'
                      ? CustomColors.error
                      : CustomColors.primary,
                ),
                title: Text(a.$2),
                onTap: () => Navigator.pop(context, a.$1),
              ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    _dispatch(action);
  }

  void _selectSection(int index) {
    FocusScope.of(context).unfocus();
    setState(() => _section = index);
  }

  void _dispatch(String action) {
    if (action == 'settings') {
      _selectSection(3);
    } else if (action == 'reports') {
      _selectSection(2);
    } else if (action == 'edit' || action == 'delete') {
      _selectSection(1);
    } else {
      widget.onAction(action);
    }
  }

  Future<void> _roomAction(Room room, bool delete) async {
    final action = delete ? widget.onDeleteRoom : widget.onEditRoom;
    if (_busyRoom != null || action == null) return;
    setState(() => _busyRoom = room.roomNumber);
    try {
      await action(room);
    } finally {
      if (mounted) setState(() => _busyRoom = null);
    }
  }

  List<Widget> _editRooms() => [
    SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      sliver: SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                const title = Text(
                  'Edit rooms',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
                );
                final add = CustomButton.outlineIcon(
                  onPressed: _busyRoom == null
                      ? () => widget.onAction('add')
                      : null,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add room'),
                );
                if (constraints.maxWidth < 420 &&
                    MediaQuery.textScalerOf(context).scale(1) > 1.3) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [title, const SizedBox(height: 10), add],
                  );
                }
                return Row(
                  children: [
                    const Expanded(child: title),
                    add,
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            Text(
              '${widget.rooms.length} rooms · Pull down to refresh',
              style: const TextStyle(color: CustomColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 6),
            const Text(
              'Rooms with an active or upcoming booking stay protected.',
              style: TextStyle(color: CustomColors.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
    if (widget.rooms.isEmpty)
      const SliverFillRemaining(
        hasScrollBody: false,
        child: CustomEmptyState(
          title: 'No rooms yet',
          message: 'Add your first room to manage it here.',
          icon: Icons.meeting_room_outlined,
        ),
      )
    else
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        sliver: SliverList.builder(
          itemCount: widget.rooms.length,
          itemBuilder: (context, index) {
            final room = widget.rooms[index];
            final available = room.status != 'BOOKED' && !room.futureBooking;
            final (label, color) = switch (room.status) {
              'EMPTY' => (
                room.futureBooking ? 'Upcoming booking' : 'Available',
                CustomColors.available,
              ),
              'BOOKED' => ('Booked', CustomColors.booked),
              'CLEANING' => ('Cleaning', CustomColors.cleaning),
              _ => ('Closed', CustomColors.closed),
            };
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: CustomSurface(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            room.cardTitle,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_busyRoom == room.roomNumber)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          CustomStatusBadge(label: label, color: color),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Text(
                      '${room.roomType} · ${room.normalRent > 0 ? '₹${room.normalRent} / day' : 'Rent not set'}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: CustomColors.muted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final stack =
                            constraints.maxWidth < 300 &&
                            MediaQuery.textScalerOf(context).scale(1) > 1.3;
                        final width = stack
                            ? constraints.maxWidth
                            : (constraints.maxWidth - 10) / 2;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            SizedBox(
                              width: width,
                              child: CustomButton.outlineIcon(
                                key: ValueKey('edit-room-${room.roomNumber}'),
                                onPressed:
                                    available &&
                                        _busyRoom == null &&
                                        widget.onEditRoom != null
                                    ? () => _roomAction(room, false)
                                    : null,
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                label: const Text('Edit'),
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: CustomButton.outlineIcon(
                                key: ValueKey('delete-room-${room.roomNumber}'),
                                onPressed:
                                    available &&
                                        _busyRoom == null &&
                                        widget.onDeleteRoom != null
                                    ? () => _roomAction(room, true)
                                    : null,
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                ),
                                label: const Text('Delete'),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
  ];

  Widget _statusTiles() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
    child: Row(
      spacing: 6,
      children: [
        for (final state in _states)
          Expanded(
            child: Semantics(
              button: true,
              selected: _status == state.$1,
              label:
                  '${state.$2}, ${widget.rooms.where((r) => r.status == state.$1).length} rooms',
              child: Material(
                color: state.$4,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: _status == state.$1
                        ? state.$3
                        : CustomColors.transparent,
                    width: 2,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => setState(
                    () => _status = _status == state.$1 ? null : state.$1,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 9,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${widget.rooms.where((r) => r.status == state.$1).length}',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                            color: state.$3,
                          ),
                        ),
                        const SizedBox(height: 5),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            state.$2,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: state.$3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  /// Restaurant appears only after it is turned on in hotel settings.
  bool _shown(String action) => switch (action) {
    'restaurant' => HotelSettingsStore.restaurantEnabled,
    'refer' => ReferralService.instance.scheme.value.enabled,
    // Prices and buying are on the website only (Google Play payments policy).
    'plans' => kIsWeb,
    _ => true,
  };

  /// Small coloured Restaurant shortcut for the home app bar / top bar.
  Widget _restaurantButton({bool label = false}) {
    final icon = Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: CustomColors.cleaningTint,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Icon(
        Icons.restaurant_menu_rounded,
        size: 19,
        color: CustomColors.cleaning,
      ),
    );
    return Tooltip(
      message: 'Restaurant',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => widget.onAction('restaurant'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: label
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    icon,
                    const SizedBox(width: 8),
                    const Text(
                      'Restaurant',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: CustomColors.cleaning,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                )
              : icon,
        ),
      ),
    );
  }

  /// Floating "Ask AI" button on the dashboard (app and web).
  Widget _aiFab() => Tooltip(
    message: 'Ask AI about your hotel',
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF7C4DFF), Color(0xFF00B0FF)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x557C4DFF),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: () => showAskAiDialog(context),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 15),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 21),
                SizedBox(width: 8),
                Text(
                  'Ask AI',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  /// Small OTA shortcut for the home app bar / top bar, shown once the
  /// hotel has added an OTA. A dot shows today's OTA check-ins.
  Widget _otaButton({bool label = false}) {
    final today = DateUtils.dateOnly(DateTime.now());
    final todayCount = OtaStore.bookings
        .where((b) => DateUtils.dateOnly(b.checkIn) == today)
        .length;
    final icon = Badge(
      isLabelVisible: todayCount > 0,
      label: Text('$todayCount'),
      backgroundColor: CustomColors.available,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: CustomColors.primary.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(
          Icons.travel_explore_rounded,
          size: 19,
          color: CustomColors.primary,
        ),
      ),
    );
    return Tooltip(
      message: todayCount > 0
          ? 'OTA bookings · $todayCount check-in today'
          : 'OTA bookings',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _openOta,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: label
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    icon,
                    const SizedBox(width: 8),
                    const Text(
                      'OTA',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: CustomColors.primary,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                )
              : icon,
        ),
      ),
    );
  }

  bool get _hasOta =>
      OtaStore.platforms.isNotEmpty || OtaStore.bookings.isNotEmpty;

  /// Opens OTA bookings; the top-bar badge refreshes after.
  Future<void> _openOta() async {
    await showOtaBookingsDialog(context);
    if (mounted) setState(() {});
  }

  /// Shown only while the super admin keeps the scheme on.
  Widget _referIfOn(Widget Function(ReferralScheme s) child) =>
      ValueListenableBuilder<ReferralScheme>(
        valueListenable: ReferralService.instance.scheme,
        builder: (_, s, __) => s.enabled ? child(s) : const SizedBox.shrink(),
      );

  /// Settings: Refer & earn, below Restaurant.
  Widget _referTile() => _referIfOn(
    (s) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: CustomSurface(
        padding: EdgeInsets.zero,
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(18, 5, 14, 5),
          leading: const Icon(
            Icons.card_giftcard_rounded,
            color: CustomColors.gold,
          ),
          title: const Text('Refer & earn', style: TextStyle(fontSize: 14)),
          subtitle: Text(
            'Refer ${s.hotelsLabel}, get ${s.rewardDays} days free',
            style: const TextStyle(fontSize: 12, color: CustomColors.muted),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => showReferralDialog(context),
        ),
      ),
    ),
  );

  /// Settings: Restaurant on/off, right below "Edit hotel information".
  Widget _restaurantToggle() {
    final on = HotelSettingsStore.restaurantEnabled;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: CustomSurface(
        padding: EdgeInsets.zero,
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(18, 5, 10, 5),
          leading: const Icon(
            Icons.restaurant_menu_rounded,
            color: CustomColors.primary,
          ),
          title: const Text('Restaurant', style: TextStyle(fontSize: 14)),
          subtitle: Text(
            on
                ? 'On · shown on the home screen'
                : 'Off · turn on to take food orders for rooms',
            style: const TextStyle(fontSize: 12, color: CustomColors.muted),
          ),
          trailing: Switch(
            value: on,
            thumbColor: const WidgetStatePropertyAll(Colors.white),
            trackColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? CustomColors.available
                  : CustomColors.muted,
            ),
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
            onChanged: (value) async {
              await HotelSettingsStore.setRestaurantEnabled(value);
              if (mounted) setState(() {});
            },
          ),
          onTap: () async {
            await HotelSettingsStore.setRestaurantEnabled(!on);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  /// Home OTA strip above the room cards: day chips (Yesterday, Today,
  /// Tomorrow, pick a date) and that day's OTA bookings as small cards.
  /// Tap a booking to edit or delete it.
  Widget _otaStrip(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = _otaDay;
    final upcoming = day == null;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    String label(DateTime d) => '${d.day} ${months[d.month - 1]}';
    int countOn(DateTime d) => OtaStore.bookings
        .where((b) => DateUtils.dateOnly(b.checkIn) == d)
        .length;

    // (booking, tag) for the day: check-in, staying or check-out.
    final items = <(OtaBooking, String, Color)>[];
    for (final b in OtaStore.bookings) {
      final inD = DateUtils.dateOnly(b.checkIn);
      final outD = DateUtils.dateOnly(b.checkOut);
      if (upcoming) {
        // Every booking still to arrive (today or later), soonest first.
        if (!inD.isBefore(today)) {
          items.add((
            b,
            inD == today ? 'Today' : label(inD),
            CustomColors.available,
          ));
        }
      } else if (inD == day) {
        items.add((b, 'Check-in', CustomColors.available));
      } else if (outD == day) {
        items.add((b, 'Check-out', CustomColors.booked));
      } else if (inD.isBefore(day) && outD.isAfter(day)) {
        items.add((b, 'Staying', CustomColors.cleaning));
      }
    }
    const order = {'Check-in': 0, 'Staying': 1, 'Check-out': 2};
    if (upcoming) {
      items.sort((a, b) => a.$1.checkIn.compareTo(b.$1.checkIn));
    } else {
      items.sort((a, b) => order[a.$2]!.compareTo(order[b.$2]!));
    }
    final upcomingCount = OtaStore.bookings
        .where((b) => !DateUtils.dateOnly(b.checkIn).isBefore(today))
        .length;

    Future<void> refresh() async {
      await OtaStore.load();
      if (mounted) setState(() {});
    }

    final isCustom = day != null &&
        day != today &&
        day != today.add(const Duration(days: 1)) &&
        day != today.subtract(const Duration(days: 1));

    Widget chip(String text, bool selected, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        visualDensity: VisualDensity.compact,
        showCheckmark: false,
        selected: selected,
        selectedColor: CustomColors.primary,
        backgroundColor: CustomColors.surface,
        side: const BorderSide(color: CustomColors.border),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: selected ? Colors.white : CustomColors.text,
        ),
        label: Text(text),
        onSelected: (_) => onTap(),
      ),
    );

    String dayText(String name, DateTime d) {
      final n = countOn(d);
      return n == 0 ? name : '$name · $n';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: CustomSurface(
        padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.travel_explore_rounded,
                  size: 18,
                  color: CustomColors.primary,
                ),
                const SizedBox(width: 6),
                const Text(
                  'OTA bookings',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Add OTA booking',
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    if (await openOtaBookingForm(context)) await refresh();
                  },
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                ),
                IconButton(
                  tooltip: 'All OTA bookings',
                  visualDensity: VisualDensity.compact,
                  onPressed: _openOta,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                ),
                const SizedBox(width: 4),
              ],
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  chip(
                    upcomingCount == 0 ? 'Upcoming' : 'Upcoming · $upcomingCount',
                    upcoming,
                    () => setState(() => _otaDay = null),
                  ),
                  chip(
                    dayText('Yesterday', today.subtract(const Duration(days: 1))),
                    day == today.subtract(const Duration(days: 1)),
                    () => setState(
                      () => _otaDay = today.subtract(const Duration(days: 1)),
                    ),
                  ),
                  chip(
                    dayText('Today', today),
                    day == today,
                    () => setState(() => _otaDay = today),
                  ),
                  chip(
                    dayText('Tomorrow', today.add(const Duration(days: 1))),
                    day == today.add(const Duration(days: 1)),
                    () => setState(
                      () => _otaDay = today.add(const Duration(days: 1)),
                    ),
                  ),
                  chip(isCustom ? '📅 ${label(day!)}' : '📅 Date', isCustom, () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: day ?? today,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null && mounted) {
                      setState(() => _otaDay = DateUtils.dateOnly(picked));
                    }
                  }),
                  const SizedBox(width: 6),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 2, bottom: 2),
                child: Text(
                  upcoming
                      ? 'No upcoming OTA booking.'
                      : 'No OTA booking on ${label(day!)}.',
                  style: const TextStyle(fontSize: 12.5, color: CustomColors.muted),
                ),
              )
            else
              SizedBox(
                height: 84,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(right: 12),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final (b, tag, color) = items[i];
                    return Material(
                      color: color.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () async {
                          if (await openOtaBookingForm(context, booking: b)) {
                            await refresh();
                          }
                        },
                        child: Container(
                          width: 170,
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: color.withValues(alpha: .25)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      b.platform,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: CustomColors.primary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    tag,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: color,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                b.guestName.isEmpty ? 'Guest' : b.guestName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${label(b.checkIn)} → ${label(b.checkOut)}'
                                '${b.rooms.isEmpty ? '' : ' · R ${b.rooms}'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: CustomColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _home(BuildContext context, {bool web = false}) {
    final visible = widget.rooms
        .where((r) => _status == null || r.status == _status)
        .toList();
    return [
      SliverToBoxAdapter(child: web ? _kpiCards() : _statusTiles()),
      if (_hasOta) SliverToBoxAdapter(child: _otaStrip(context)),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 3, 8, 3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _status == null
                      ? 'All rooms · ${widget.rooms.length}'
                      : '${visible.length} rooms shown',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_status != null)
                CustomButton.text(
                  onPressed: () => setState(() => _status = null),
                  child: const Text('Show all'),
                ),
            ],
          ),
        ),
      ),
      if (visible.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: CustomEmptyState(
            title: widget.rooms.isEmpty
                ? 'Add your first room'
                : 'No rooms with this status',
            message: widget.rooms.isEmpty
                ? 'Add a room number, type and rent to get started.'
                : 'Tap the selected status again or show all rooms.',
            icon: Icons.meeting_room_outlined,
            action: CustomButton.icon(
              onPressed: () {
                if (widget.rooms.isEmpty) {
                  widget.onAction('add');
                } else {
                  setState(() => _status = null);
                }
              },
              icon: Icon(
                widget.rooms.isEmpty
                    ? Icons.add_rounded
                    : Icons.grid_view_rounded,
              ),
              label: Text(widget.rooms.isEmpty ? 'Add room' : 'Show all rooms'),
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
          sliver: SliverLayoutBuilder(
            builder: (context, constraints) => SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount:
                    (constraints.crossAxisExtent / (web ? 150 : 106))
                        .floor()
                        .clamp(2, web ? 10 : 8),
                crossAxisSpacing: web ? 14 : 8,
                mainAxisSpacing: web ? 14 : 8,
                mainAxisExtent:
                    128 +
                    (visible.any((r) => futureBookingLabel(r) != null)
                        ? 20
                        : 0) +
                    (MediaQuery.textScalerOf(context).scale(20) - 20) * 3,
              ),
              delegate: SliverChildBuilderDelegate((context, i) {
                final room = visible[i];
                return HotelRoomCard(
                  room: room,
                  onTap: () => widget.onOpenRoom(room),
                  timeLabel: room.bookingTime?.toString() ?? '',
                );
              }, childCount: visible.length),
            ),
          ),
        ),
    ];
  }

  List<Widget> _reports() => [
    const SliverPadding(
      padding: EdgeInsets.fromLTRB(18, 18, 18, 14),
      sliver: SliverToBoxAdapter(
        child: Text(
          'Reports',
          style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
        ),
      ),
    ),
    SliverPadding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      sliver: SliverToBoxAdapter(
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: const ReportsPanel(),
          ),
        ),
      ),
    ),
  ];

  Widget _settingsTile(
    String action,
    String label,
    IconData icon, {
    String? subtitle,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: CustomSurface(
      padding: EdgeInsets.zero,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
        leading: Icon(
          icon,
          color: action == 'logout' || action == 'deleteAccount'
              ? CustomColors.error
              : CustomColors.primary,
        ),
        title: Text(label, style: const TextStyle(fontSize: 14)),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: CustomColors.muted),
              ),
        trailing: const Icon(Icons.chevron_right_rounded, size: 18),
        onTap: () => widget.onAction(action),
      ),
    ),
  );

  List<Widget> _settings() => [
    const SliverPadding(
      padding: EdgeInsets.fromLTRB(18, 18, 18, 12),
      sliver: SliverToBoxAdapter(
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Settings',
                style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
              ),
            ),
            HotelCloudStatusChip(),
          ],
        ),
      ),
    ),
    SliverToBoxAdapter(
      child: widget.membershipBanner ?? const SizedBox.shrink(),
    ),
    SliverPadding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      sliver: SliverToBoxAdapter(
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CustomSectionTitle(
                  'Hotel',
                  padding: EdgeInsets.fromLTRB(2, 4, 2, 10),
                ),
                _settingsTile(
                  'settings',
                  'Edit hotel information',
                  Icons.storefront_outlined,
                  subtitle: widget.hotelName,
                ),
                _restaurantToggle(),
                _referTile(),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: CustomSurface(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(18, 5, 14, 5),
                      leading: const Icon(
                        Icons.travel_explore_rounded,
                        color: CustomColors.primary,
                      ),
                      title: const Text(
                        'OTA bookings',
                        style: TextStyle(fontSize: 14),
                      ),
                      subtitle: const Text(
                        'OYO, Goibibo, MakeMyTrip… bookings record',
                        style: TextStyle(
                          fontSize: 12,
                          color: CustomColors.muted,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _openOta,
                    ),
                  ),
                ),
                const CustomSectionTitle('Hotel tools'),
                for (final a in _actions.where(
                  (a) =>
                      [
                        'customers',
                        'history',
                        'restaurant',
                        'expenses',
                        'plans',
                        'tutorials',
                        'contact',
                        'logout',
                      ].contains(a.$1) &&
                      _shown(a.$1),
                ))
                  _settingsTile(a.$1, a.$2, a.$3),
                const CustomSectionTitle('Privacy'),
                _settingsTile(
                  'privacy',
                  'Privacy policy',
                  Icons.privacy_tip_outlined,
                ),
                _settingsTile(
                  'deleteAccount',
                  'Delete account',
                  Icons.delete_forever_outlined,
                  subtitle: 'Remove your hotel, data and login',
                ),
                const SizedBox(height: 8),
                const UseOnLaptopCard(),
                const AppCreditFooter(),
              ],
            ),
          ),
        ),
      ),
    ),
  ];

  static const Color _webCanvas = Color(0xFFF2F3F7);
  static const _webNav = [
    (
      'Dashboard',
      Icons.space_dashboard_outlined,
      Icons.space_dashboard_rounded,
    ),
    ('Rooms', Icons.meeting_room_outlined, Icons.meeting_room_rounded),
    ('Reports', Icons.insights_outlined, Icons.insights_rounded),
    ('Settings', Icons.settings_outlined, Icons.settings_rounded),
  ];
  static const _webQuick = [
    ('customers', 'Guests', Icons.people_outline_rounded),
    ('history', 'History', Icons.history_rounded),
    ('restaurant', 'Restaurant', Icons.restaurant_menu_rounded),
    ('refer', 'Refer & earn', Icons.card_giftcard_rounded),
    ('expenses', 'Expenses', Icons.account_balance_wallet_outlined),
    ('plans', 'Membership plans', Icons.workspace_premium_outlined),
    ('tutorials', 'Tutorials', Icons.smart_display_outlined),
    ('contact', 'Contact us', Icons.support_agent_rounded),
  ];

  /// Premium overview cards for the web dashboard (tap to filter).
  Widget _kpiCards() {
    final int total = widget.rooms.length;
    Widget card({
      required String label,
      required int count,
      required IconData icon,
      required Color color,
      required Color tint,
      String? status,
    }) {
      final bool selected = status != null && _status == status;
      final String share = total == 0
          ? '—'
          : '${(count * 100 / total).round()}% of rooms';
      return Expanded(
        child: Material(
          color: CustomColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: selected ? color : CustomColors.border,
              width: selected ? 1.6 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => setState(
              () =>
                  _status = status == null || _status == status ? null : status,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: tint,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(icon, color: color, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            letterSpacing: 1.1,
                            fontWeight: FontWeight.w600,
                            color: CustomColors.muted,
                          ),
                        ),
                        Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 26,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            color: status == null ? CustomColors.text : color,
                          ),
                        ),
                        Text(
                          status == null ? 'Tap a card to filter' : share,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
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
        ),
      );
    }

    int count(String status) =>
        widget.rooms.where((r) => r.status == status).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
      child: Row(
        spacing: 14,
        children: [
          card(
            label: 'Total rooms',
            count: total,
            icon: Icons.apartment_rounded,
            color: CustomColors.primary,
            tint: CustomColors.neutralTint,
          ),
          card(
            label: 'Available',
            count: count('EMPTY'),
            icon: Icons.check_circle_outline_rounded,
            color: CustomColors.available,
            tint: CustomColors.availableTint,
            status: 'EMPTY',
          ),
          card(
            label: 'Booked',
            count: count('BOOKED'),
            icon: Icons.bed_rounded,
            color: CustomColors.booked,
            tint: CustomColors.bookedTint,
            status: 'BOOKED',
          ),
          card(
            label: 'Cleaning',
            count: count('CLEANING'),
            icon: Icons.cleaning_services_outlined,
            color: CustomColors.cleaning,
            tint: CustomColors.cleaningTint,
            status: 'CLEANING',
          ),
          card(
            label: 'Closed',
            count: count('CLOSED'),
            icon: Icons.block_rounded,
            color: CustomColors.closed,
            tint: CustomColors.closedTint,
            status: 'CLOSED',
          ),
        ],
      ),
    );
  }

  Widget _webNavItem({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    Color? color,
  }) {
    final Color tone =
        color ?? (selected ? CustomColors.onButton : const Color(0xB3FFFFFF));
    if (_sidebarCollapsed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Tooltip(
          message: label,
          preferBelow: false,
          child: Material(
            color: selected
                ? const Color(0x1FFFFFFF)
                : CustomColors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: SizedBox(
                height: 44,
                child: Center(child: Icon(icon, size: 21, color: tone)),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      child: Material(
        color: selected ? const Color(0x1FFFFFFF) : CustomColors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color:
                      color ??
                      (selected
                          ? CustomColors.onButton
                          : const Color(0xB3FFFFFF)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color:
                          color ??
                          (selected
                              ? CustomColors.onButton
                              : const Color(0xB3FFFFFF)),
                    ),
                  ),
                ),
                if (selected)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: CustomColors.onButton,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _webSidebarLabel(String text) => _sidebarCollapsed
      ? const Padding(
          padding: EdgeInsets.fromLTRB(22, 14, 22, 8),
          child: Divider(height: 1, color: Color(0x1FFFFFFF)),
        )
      : Padding(
          padding: const EdgeInsets.fromLTRB(28, 18, 20, 8),
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 10,
              letterSpacing: 1.6,
              fontWeight: FontWeight.w600,
              color: Color(0x80FFFFFF),
            ),
          ),
        );

  Widget _webSidebar() => AnimatedContainer(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    width: _sidebarCollapsed ? 76 : 252,
    clipBehavior: Clip.hardEdge,
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [CustomColors.splashStart, Color(0xFF26282E)],
      ),
    ),
    child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_sidebarCollapsed)
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 28, 18, 10),
              child: AppIcon(
                size: 40,
                radius: 11,
                color: CustomColors.onButton,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 20, 10),
              child: Row(
                children: [
                  const AppIcon(
                    size: 40,
                    radius: 11,
                    color: CustomColors.onButton,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.hotelName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CustomColors.onButton,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Hotel Pro',
                          style: TextStyle(
                            color: Color(0x99FFFFFF),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                _webSidebarLabel('MAIN'),
                for (var i = 0; i < _webNav.length; i++)
                  _webNavItem(
                    label: _webNav[i].$1,
                    icon: _section == i ? _webNav[i].$3 : _webNav[i].$2,
                    selected: _section == i,
                    onTap: () => _selectSection(i),
                  ),
                _webSidebarLabel('QUICK ACCESS'),
                for (final q in _webQuick.where((q) => _shown(q.$1)))
                  _webNavItem(
                    label: q.$2,
                    icon: q.$3,
                    selected: false,
                    onTap: () => q.$1 == 'refer'
                        ? showReferralDialog(context)
                        : widget.onAction(q.$1),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0x1FFFFFFF)),
          _webNavItem(
            label: 'Sign out',
            icon: Icons.logout_rounded,
            selected: false,
            color: const Color(0xFFF4A3B5),
            onTap: () => widget.onAction('logout'),
          ),
          const SizedBox(height: 14),
        ],
      ),
    ),
  );

  Widget _webTopBar() {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final now = DateTime.now();
    final String initial = widget.hotelName.trim().isEmpty
        ? 'H'
        : widget.hotelName.trim()[0].toUpperCase();
    return Container(
      height: 76,
      padding: const EdgeInsets.fromLTRB(16, 0, 28, 0),
      decoration: const BoxDecoration(
        color: CustomColors.surface,
        border: Border(bottom: BorderSide(color: CustomColors.border)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: _sidebarCollapsed ? 'Expand menu' : 'Collapse menu',
            onPressed: () =>
                setState(() => _sidebarCollapsed = !_sidebarCollapsed),
            icon: const Icon(Icons.menu_rounded),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _webNav[_section].$1,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.3,
                  ),
                ),
                Text(
                  '${days[now.weekday - 1]}, ${now.day} ${months[now.month - 1]} ${now.year}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: CustomColors.muted,
                  ),
                ),
              ],
            ),
          ),
          const HotelCloudStatusChip(),
          const SizedBox(width: 8),
          if (_hasOta) ...[
            _otaButton(label: true),
            const SizedBox(width: 4),
          ],
          if (HotelSettingsStore.restaurantEnabled) ...[
            _restaurantButton(label: true),
            const SizedBox(width: 4),
          ],
          IconButton(
            tooltip: 'Refresh',
            onPressed: widget.onRefresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 14),
          Container(
            height: 40,
            padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
            decoration: BoxDecoration(
              color: CustomColors.fieldBackground,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: CustomColors.primary,
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: CustomColors.onButton,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: Text(
                    widget.hotelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: CustomColors.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _webLayout(BuildContext context) => Scaffold(
    backgroundColor: _webCanvas,
    floatingActionButton: _aiFab(),
    body: Row(
      children: [
        _webSidebar(),
        Expanded(
          child: Column(
            children: [
              _webTopBar(),
              Expanded(
                child: IndexedStack(
                  index: _section,
                  children: [
                    for (final section in [0, 1, 2, 3])
                      RefreshIndicator(
                        onRefresh: widget.onRefresh,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1360),
                            child: CustomScrollView(
                              key: PageStorageKey('hotel-web-section-$section'),
                              physics: const AlwaysScrollableScrollPhysics(),
                              slivers: [
                                const SliverToBoxAdapter(
                                  child: SizedBox(height: 16),
                                ),
                                ...(widget.roomsLoading && section < 2
                                    ? const [
                                        SliverFillRemaining(
                                          hasScrollBody: false,
                                          child: Center(
                                            child: CircularProgressIndicator(),
                                          ),
                                        ),
                                      ]
                                    : section == 0
                                    ? _home(context, web: true)
                                    : section == 1
                                    ? _editRooms()
                                    : section == 2
                                    ? _reports()
                                    : _settings()),
                              ],
                            ),
                          ),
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

  @override
  Widget build(BuildContext context) =>
      kIsWeb && MediaQuery.sizeOf(context).width >= 1000
      ? _webLayout(context)
      : _mobileLayout(context);

  Widget _mobileLayout(BuildContext context) => Scaffold(
    floatingActionButton: _aiFab(),
    appBar: AppBar(
      backgroundColor: CustomColors.background,
      foregroundColor: CustomColors.text,
      leading: const Padding(
        padding: EdgeInsets.all(10),
        child: AppIcon(size: 36, radius: 8, color: CustomColors.button),
      ),
      titleSpacing: 0,
      title: Text(
        widget.hotelName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.2,
          color: CustomColors.text,
        ),
      ),
      actions: [
        if (_hasOta) _otaButton(),
        if (HotelSettingsStore.restaurantEnabled) _restaurantButton(),
        IconButton(
          tooltip: 'Hotel options',
          onPressed: _options,
          icon: const Icon(Icons.more_vert_rounded),
        ),
      ],
    ),
    body: IndexedStack(
      index: _section,
      children: [
        for (final section in [0, 1, 2, 3])
          RefreshIndicator(
            onRefresh: widget.onRefresh,
            child: CustomScrollView(
              key: PageStorageKey('hotel-section-$section'),
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: widget.roomsLoading && section < 2
                  ? const [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 16),
                              Text('Loading your rooms…'),
                            ],
                          ),
                        ),
                      ),
                    ]
                  : section == 0
                  ? _home(context)
                  : section == 1
                  ? _editRooms()
                  : section == 2
                  ? _reports()
                  : _settings(),
            ),
          ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: CustomColors.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: CustomColors.border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: NavigationBar(
              backgroundColor: CustomColors.surface,
              surfaceTintColor: CustomColors.transparent,
              indicatorColor: CustomColors.neutralTint,
              height: 68,
              labelPadding: const EdgeInsets.symmetric(horizontal: 2),
              labelTextStyle: const WidgetStatePropertyAll(
                TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              selectedIndex: _section,
              onDestinationSelected: _selectSection,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home_rounded),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.edit_note_outlined),
                  selectedIcon: Icon(Icons.edit_note_rounded),
                  label: 'Edit rooms',
                ),
                NavigationDestination(
                  icon: Icon(Icons.insights_outlined),
                  selectedIcon: Icon(Icons.insights_rounded),
                  label: 'Reports',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded),
                  label: 'Settings',
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
