import 'package:flutter/material.dart';
import '../models/room.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';

Future<bool?> showCancelFutureBookingSheet(
  BuildContext context,
  Room room, {
  int index = 0,
}) {
  final entries = room.allFutureBookings;
  final entry = index < entries.length ? entries[index] : <String, dynamic>{};
  final date = Room.futureEntryDate(entry, 'date');
  final who = '${entry['guestName'] ?? ''}'.trim().isNotEmpty
      ? '${entry['guestName']}'.trim()
      : '${entry['mobile'] ?? ''}'.trim();
  final advance = Room.extraChargeInt(entry['advance']);
  final when = date == null
      ? ''
      : ' on ${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';
  return showCustomBottomSheet<bool>(
    context: context,
    builder: (context) => CustomDialog(
      title: Text('Cancel future booking · ${room.roomNumber}'),
      content: Text(
        'Remove the future booking$when${who.isEmpty ? '' : ' for $who'}?\n\n'
        '${room.status == 'EMPTY' ? 'The room stays available for other bookings.' : 'The current room status and ongoing stay will be kept.'}'
        '${advance > 0 ? '\n\nAdvance received: ₹$advance. Arrange any refund separately.' : ''}',
      ),
      actions: [
        CustomButton.text(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep booking'),
        ),
        CustomButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.event_busy_rounded),
          label: const Text('Cancel future booking'),
        ),
      ],
    ),
  );
}
