import 'package:flutter/material.dart';
import '../models/room.dart';
import '../theme/custom_colors.dart';

const _months = [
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

/// "F - 05 Nov · 2 days", or null when the room has no future booking.
String? futureBookingLabel(Room room, {bool withYear = false}) {
  final date = room.futureBookingDate;
  if (!room.futureBooking || date == null) return null;
  final days = room.futureDays < 1 ? 1 : room.futureDays;
  final day = date.day.toString().padLeft(2, '0');
  final year = withYear ? ' ${date.year}' : '';
  final more = room.futureQueue.length;
  return 'F - $day ${_months[date.month - 1]}$year · $days ${days == 1 ? 'day' : 'days'}'
      '${more > 0 ? ' +$more' : ''}';
}

/// Future booking chip for room cards and room sheets.
class FutureBookingBadge extends StatelessWidget {
  const FutureBookingBadge(this.room, {super.key, this.compact = false});
  final Room room;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final label = futureBookingLabel(room, withYear: !compact);
    if (label == null) return const SizedBox.shrink();
    final guest = room.futureGuestName.trim();
    return Container(
      width: double.infinity,
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 6, vertical: 3)
          : const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: CustomColors.surface,
        borderRadius: BorderRadius.circular(compact ? 8 : 14),
        border: Border.all(color: CustomColors.border),
      ),
      child: Row(
        children: [
          if (!compact) ...[
            const Icon(
              Icons.event_available_rounded,
              size: 18,
              color: CustomColors.text,
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: compact
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: CustomColors.text,
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        guest.isEmpty
                            ? 'Future booking'
                            : 'Future booking · $guest',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: CustomColors.muted,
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

/// Closable notice listing a free room's future bookings, shown at the top
/// of its sheet. The room can still be booked for today below it.
class FutureBookingNotice extends StatefulWidget {
  const FutureBookingNotice(
    this.room, {
    super.key,
    required this.onView,
    required this.onCancel,
  });
  final Room room;

  /// View the booking at this index of [Room.allFutureBookings].
  final ValueChanged<int> onView;

  /// Cancel the booking at this index of [Room.allFutureBookings].
  final ValueChanged<int> onCancel;

  @override
  State<FutureBookingNotice> createState() => _FutureBookingNoticeState();
}

class _FutureBookingNoticeState extends State<FutureBookingNotice> {
  bool _hidden = false;

  static String _entryLabel(Map<String, dynamic> entry) {
    final date = Room.futureEntryDate(entry, 'date');
    final rawDays = Room.extraChargeInt(entry['days']);
    final days = rawDays < 1 ? 1 : rawDays;
    final when = date == null
        ? '-'
        : '${date.day.toString().padLeft(2, '0')} ${_months[date.month - 1]} ${date.year}';
    final who = [
      '${entry['guestName'] ?? ''}'.trim(),
      '${entry['mobile'] ?? ''}'.trim(),
    ].where((v) => v.isNotEmpty).join(' · ');
    return '$when · $days ${days == 1 ? 'day' : 'days'}'
        '${who.isEmpty ? '' : ' · $who'}';
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.room.allFutureBookings;
    if (_hidden || entries.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 6),
      decoration: BoxDecoration(
        color: CustomColors.button.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CustomColors.button.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.event_available_rounded,
                size: 18,
                color: CustomColors.button,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  entries.length == 1
                      ? 'Future booking'
                      : 'Future bookings (${entries.length})',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => setState(() => _hidden = true),
              ),
            ],
          ),
          for (var i = 0; i < entries.length; i++)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _entryLabel(entries[i]),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                IconButton(
                  tooltip: 'View',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.visibility_rounded, size: 18),
                  onPressed: () => widget.onView(i),
                ),
                IconButton(
                  tooltip: 'Cancel this booking',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.event_busy_rounded, size: 18),
                  onPressed: () => widget.onCancel(i),
                ),
              ],
            ),
          const Padding(
            padding: EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              'You can still book this room for today.',
              style: TextStyle(fontSize: 12, color: CustomColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}
