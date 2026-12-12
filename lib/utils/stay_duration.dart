/// Fallback stay start for legacy records that predate a per-stay
/// `bookingTime`: the booking day at noon, matching the historical default
/// check-in time. Noon is stable across reloads, unlike `DateTime.now()`
/// which resets the timer on every restore, and it avoids the midnight of a
/// date-only `bookingDate` inflating the elapsed stay by half a day.
DateTime bookingStartFallback(DateTime? bookingDate, {DateTime? now}) {
  if (bookingDate == null) {
    return now ?? DateTime.now();
  }
  return DateTime(bookingDate.year, bookingDate.month, bookingDate.day, 12);
}

/// Timestamp-based elapsed stay. Checkout freezes the total across devices.
int? stayDurationMinutes(DateTime? start, {DateTime? checkout, DateTime? now}) {
  if (start == null) return null;
  final minutes = (checkout ?? now ?? DateTime.now())
      .difference(start)
      .inMinutes;
  return minutes < 0 ? 0 : minutes;
}

String stayDurationLabel(DateTime? start, {DateTime? checkout, DateTime? now}) {
  final minutes = stayDurationMinutes(start, checkout: checkout, now: now);
  if (minutes == null) return '-';
  return '${minutes ~/ 60} hr ${minutes % 60} min';
}

/// Parses "HH:mm" into minutes after midnight, or [fallback].
int parseClockMinutes(String? value, int fallback) {
  final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch((value ?? '').trim());
  if (match == null) return fallback;
  final h = int.parse(match.group(1)!), m = int.parse(match.group(2)!);
  if (h > 23 || m > 59) return fallback;
  return h * 60 + m;
}

/// Days to bill for a stay, counted by the hotel's daily check-out time:
/// every check-out time the guest stays past starts another day (minimum 1).
/// A guest arriving less than 6 hours before a check-out time (early
/// morning) is not charged for that night.
int billableStayDays(
  DateTime? start, {
  DateTime? end,
  required int checkoutMinutes,
  DateTime? now,
}) {
  if (start == null) return 1;
  final finish = end ?? now ?? DateTime.now();
  DateTime boundaryOn(DateTime day, int addDays) => DateTime(
    day.year,
    day.month,
    day.day + addDays,
    checkoutMinutes ~/ 60,
    checkoutMinutes % 60,
  );
  var offset = 0;
  var boundary = boundaryOn(start, offset);
  while (boundary.difference(start) < const Duration(hours: 6)) {
    boundary = boundaryOn(start, ++offset);
  }
  var days = 1;
  while (finish.isAfter(boundary)) {
    days++;
    boundary = boundaryOn(start, ++offset);
  }
  return days;
}
