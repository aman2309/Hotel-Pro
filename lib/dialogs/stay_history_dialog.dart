import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/bill_record.dart';
import '../models/room.dart';
import '../stores/bill_store.dart';
import '../stores/hotel_settings_store.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';
import '../widgets/custom_dropdown.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/hotel_ui.dart';
import 'bill_preview_dialog.dart';

const List<String> _paymentModes = [
  "Cash",
  "UPI",
  "Card",
  "Bank Transfer",
  "OYO / Online",
];

String _date(DateTime? d) => d == null
    ? '-'
    : '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

String _dateTime(DateTime? d) {
  if (d == null) return '-';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${_date(d)} $h:${d.minute.toString().padLeft(2, '0')} '
      '${d.hour < 12 ? 'AM' : 'PM'}';
}

/// Checked-out stays (bills), newest first. The owner can view, edit the
/// whole bill or delete it.
Future<void> showStayHistoryDialog(BuildContext context) async {
  // Not disposed after the await: the sheet is still animating closed then, and
  // its search field would rebuild with a disposed controller and crash.
  final search = TextEditingController();
  await showCustomBottomSheet(
    context: context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheet) {
        final q = search.text.trim().toLowerCase();
        final list =
            BillStore.bills
                .where(
                  (b) =>
                      q.isEmpty ||
                      b.guestName.toLowerCase().contains(q) ||
                      b.mobile.contains(q) ||
                      '${b.roomNumber}' == q ||
                      b.billNumber.toLowerCase().contains(q),
                )
                .toList()
              ..sort(
                (a, b) => (b.checkoutTime ?? b.bookingTime ?? DateTime(2000))
                    .compareTo(
                      a.checkoutTime ?? a.bookingTime ?? DateTime(2000),
                    ),
              );

        Future<void> edit(BillRecord bill) async {
          final saved = await showEditBillDialog(sheetContext, bill);
          if (saved == true) setSheet(() {});
        }

        Future<void> share(BillRecord bill) async {
          try {
            await shareBillPdf(bill);
          } catch (e) {
            if (sheetContext.mounted) {
              ScaffoldMessenger.of(sheetContext).showSnackBar(
                SnackBar(content: Text('Could not share bill: $e')),
              );
            }
          }
        }

        Future<void> delete(BillRecord bill) async {
          final ok = await showCustomBottomSheet<bool>(
            context: sheetContext,
            builder: (c) => CustomDialog(
              title: const Text('Delete this stay?'),
              content: Text(
                '${bill.guestName.isEmpty ? 'Guest' : bill.guestName} · '
                'Room ${bill.roomNumber} · ₹${_grandTotal(bill)}\n\n'
                'The bill will be removed from History, Reports and the '
                "guest's stay history. This cannot be undone.",
              ),
              actions: [
                CustomButton.text(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('Cancel'),
                ),
                CustomButton.icon(
                  onPressed: () => Navigator.pop(c, true),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Delete'),
                ),
              ],
            ),
          );
          if (ok != true) return;
          await BillStore.deleteBill(bill);
          setSheet(() {});
          if (sheetContext.mounted) {
            ScaffoldMessenger.of(
              sheetContext,
            ).showSnackBar(const SnackBar(content: Text('Stay deleted.')));
          }
        }

        return CustomDialog(
          title: const Text('History'),
          content: SizedBox(
            width: 640,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CustomTextField(
                  controller: search,
                  label: 'Search name, mobile, room or bill',
                  icon: Icons.search_rounded,
                  onChanged: (_) => setSheet(() {}),
                ),
                if (list.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      'No checked-out stays yet.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: CustomColors.muted),
                    ),
                  ),
                for (final bill in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: CustomSurface(
                      padding: EdgeInsets.zero,
                      child: InkWell(
                        onTap: () => showBillPreviewDialog(
                          sheetContext,
                          bill,
                          applyGst: bill.applyGst,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${bill.guestName.isEmpty ? 'Guest' : bill.guestName}'
                                      ' · Room ${bill.roomNumber}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${bill.mobile} · ${_date(bill.bookingTime ?? bill.bookingDate)}'
                                      ' → ${_date(bill.checkoutTime)} · ₹${_grandTotal(bill)}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: CustomColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Share bill PDF',
                                icon: const Icon(Icons.share_rounded),
                                onPressed: () => share(bill),
                              ),
                              IconButton(
                                tooltip: 'Edit',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => edit(bill),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: CustomColors.error,
                                ),
                                onPressed: () => delete(bill),
                              ),
                            ],
                          ),
                        ),
                      ),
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

int _grandTotal(BillRecord b) {
  final taxable = b.totalBill - b.discount;
  final gst = b.applyGst
      ? HotelSettingsStore.taxOn(taxable < 0 ? 0 : taxable)
      : 0;
  return taxable + gst;
}

int _paid(BillRecord b) {
  var total = 0;
  for (final p in b.partPayments) {
    total += Room.extraChargeInt(p['amount']);
  }
  return total;
}

/// The whole checked-out bill as a form. Saving recalculates the totals.
Future<bool?> showEditBillDialog(BuildContext context, BillRecord bill) {
  TextEditingController tc(Object? v) =>
      TextEditingController(text: v == null ? '' : '$v');
  final name = tc(bill.guestName);
  final mobile = tc(bill.mobile);
  final gstin = tc(bill.customerGstNumber);
  final roomNo = tc(bill.roomNumber);
  final roomType = tc(bill.roomType);
  final rate = tc(bill.roomRate);
  final days = tc(bill.bookedDays);
  final discount = tc(bill.discount);
  final advance = tc(bill.advance);
  DateTime? checkIn = bill.bookingTime ?? bill.bookingDate;
  DateTime? checkOut = bill.checkoutTime;
  String paymentMode = bill.paymentMode;
  String advanceMode = bill.advancePaymentMode;
  bool applyGst = bill.applyGst;
  final charges = [
    for (final c in bill.charges)
      (
        source: Map<String, dynamic>.from(c),
        name: tc(c['name'] ?? ''),
        amount: tc(Room.extraChargeInt(c['amount'])),
      ),
  ];
  String? error;

  int n(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

  return showCustomBottomSheet<bool>(
    context: context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheet) {
        final roomBill = n(rate) * n(days);
        var extra = 0;
        for (final c in charges) {
          extra += n(c.amount);
        }
        final total = roomBill + extra;
        final int disc = n(discount) < 0
            ? 0
            : (n(discount) > total ? total : n(discount));
        final gst = applyGst ? HotelSettingsStore.taxOn(total - disc) : 0;
        final grand = total - disc + gst;
        final paid = _paid(bill);
        final int due = grand - n(advance) - paid;
        final int balance = due < 0 ? 0 : due;

        Future<DateTime?> pickDateTime(DateTime? current, String title) async {
          final base = current ?? DateTime.now();
          final day = await showCustomDateSheet(
            context: sheetContext,
            initialDate: DateTime(base.year, base.month, base.day),
            firstDate: DateTime(2020),
            lastDate: DateTime.now().add(const Duration(days: 365)),
          );
          if (day == null || !sheetContext.mounted) return null;
          final time = await showCustomTimeSheet(
            context: sheetContext,
            initialTime: TimeOfDay.fromDateTime(base),
            title: title,
          );
          if (time == null) return null;
          return DateTime(day.year, day.month, day.day, time.hour, time.minute);
        }

        Future<void> save() async {
          if (name.text.trim().isEmpty) {
            setSheet(() => error = 'Enter the guest name.');
            return;
          }
          final g = gstin.text.trim().toUpperCase();
          if (g.isNotEmpty && !RegExp(r'^[0-9A-Z]{15}$').hasMatch(g)) {
            setSheet(() => error = 'GSTIN must be 15 letters/digits.');
            return;
          }
          if (checkIn != null &&
              checkOut != null &&
              checkOut!.isBefore(checkIn!)) {
            setSheet(() => error = 'Check-out is before check-in.');
            return;
          }
          final updated = BillRecord(
            billNumber: bill.billNumber,
            customerId: bill.customerId,
            guestName: name.text.trim(),
            mobile: mobile.text.trim(),
            roomNumber: n(roomNo) > 0 ? n(roomNo) : bill.roomNumber,
            roomType: roomType.text.trim(),
            bookingDate: checkIn == null
                ? bill.bookingDate
                : DateTime(checkIn!.year, checkIn!.month, checkIn!.day),
            bookingTime: checkIn ?? bill.bookingTime,
            checkoutTime: checkOut ?? bill.checkoutTime,
            roomRate: n(rate),
            bookedDays: n(days),
            roomBill: roomBill,
            charges: [
              for (final c in charges)
                if (c.name.text.trim().isNotEmpty || n(c.amount) != 0)
                  _editedCharge(c.source, c.name.text.trim(), n(c.amount)),
            ],
            partPayments: bill.partPayments,
            extraCharges: extra,
            totalBill: total,
            discount: disc,
            advance: n(advance),
            advancePaymentMode: advanceMode,
            balance: balance,
            paymentMode: paymentMode,
            applyGst: applyGst,
            customerGstNumber: applyGst ? g : '',
          );
          try {
            await BillStore.updateBill(updated);
          } catch (e) {
            setSheet(() => error = 'Could not save: $e');
            return;
          }
          if (sheetContext.mounted) Navigator.pop(sheetContext, true);
        }

        Widget field(
          TextEditingController c,
          String label,
          IconData icon, {
          bool number = false,
        }) => CustomTextField(
          controller: c,
          label: label,
          icon: icon,
          keyboardType: number ? TextInputType.number : null,
          inputFormatters: number
              ? [FilteringTextInputFormatter.digitsOnly]
              : null,
          onChanged: number ? (_) => setSheet(() {}) : null,
        );

        Widget mode(String label, String value, ValueChanged<String> set) =>
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: CustomDropdown<String>(
                key: ValueKey('$label-$value'),
                initialValue: _paymentModes.contains(value) ? value : null,
                decoration: InputDecoration(labelText: label),
                items: [
                  for (final m in _paymentModes)
                    DropdownMenuItem(value: m, child: Text(m)),
                ],
                onChanged: (v) => setSheet(() => set(v ?? value)),
              ),
            );

        Widget timeTile(String label, DateTime? value, VoidCallback onTap) =>
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule_rounded),
              title: Text(label),
              subtitle: Text(_dateTime(value)),
              trailing: const Icon(Icons.edit_calendar_outlined),
              onTap: onTap,
            );

        return CustomDialog(
          title: const Text('Edit stay'),
          notice: error == null
              ? null
              : Text(error!, style: const TextStyle(color: CustomColors.error)),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const CustomSectionTitle('Guest'),
                  field(name, 'Guest name *', Icons.person_rounded),
                  field(mobile, 'Mobile number', Icons.phone_rounded),
                  const CustomSectionTitle('Room & stay'),
                  field(
                    roomNo,
                    'Room number',
                    Icons.meeting_room_outlined,
                    number: true,
                  ),
                  field(roomType, 'Room type', Icons.bed_outlined),
                  timeTile('Check-in', checkIn, () async {
                    final v = await pickDateTime(checkIn, 'Check-in time');
                    if (v != null) setSheet(() => checkIn = v);
                  }),
                  timeTile('Check-out', checkOut, () async {
                    final v = await pickDateTime(checkOut, 'Check-out time');
                    if (v != null) setSheet(() => checkOut = v);
                  }),
                  field(
                    rate,
                    'Room rate per day',
                    Icons.currency_rupee_rounded,
                    number: true,
                  ),
                  field(
                    days,
                    'Days billed',
                    Icons.nights_stay_rounded,
                    number: true,
                  ),
                  const CustomSectionTitle('Extra charges'),
                  for (var i = 0; i < charges.length; i++)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: field(
                            charges[i].name,
                            'Charge',
                            Icons.receipt_long_outlined,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: field(
                            charges[i].amount,
                            'Amount',
                            Icons.currency_rupee_rounded,
                            number: true,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove charge',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setSheet(() => charges.removeAt(i)),
                        ),
                      ],
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: CustomButton.text(
                      onPressed: () => setSheet(
                        () => charges.add((
                          source: <String, dynamic>{},
                          name: TextEditingController(),
                          amount: TextEditingController(),
                        )),
                      ),
                      child: const Text('+ Add charge'),
                    ),
                  ),
                  const CustomSectionTitle('Payment'),
                  field(
                    discount,
                    'Discount',
                    Icons.discount_outlined,
                    number: true,
                  ),
                  field(
                    advance,
                    'Advance',
                    Icons.savings_outlined,
                    number: true,
                  ),
                  mode(
                    'Advance payment mode',
                    advanceMode,
                    (v) => advanceMode = v,
                  ),
                  mode(
                    'Final payment mode',
                    paymentMode,
                    (v) => paymentMode = v,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Apply GST (${HotelSettingsStore.gstRateLabel()}%)',
                    ),
                    value: applyGst,
                    onChanged: (v) => setSheet(() => applyGst = v),
                  ),
                  if (applyGst)
                    field(
                      gstin,
                      'Customer GSTIN (optional)',
                      Icons.badge_outlined,
                    ),
                  const SizedBox(height: 6),
                  CustomDetailRow('Room bill', '₹$roomBill'),
                  CustomDetailRow('Extra charges', '₹$extra'),
                  if (disc > 0) CustomDetailRow('Discount', '- ₹$disc'),
                  if (applyGst) CustomDetailRow('GST', '₹$gst'),
                  CustomDetailRow('Final bill', '₹$grand'),
                  if (paid > 0) CustomDetailRow('Part payments', '₹$paid'),
                  CustomDetailRow('Received at checkout', '₹$balance'),
                ],
              ),
            ),
          ),
          actions: [
            CustomButton.text(
              onPressed: () => Navigator.pop(sheetContext, false),
              child: const Text('Cancel'),
            ),
            CustomButton.icon(
              onPressed: save,
              icon: const Icon(Icons.check_rounded),
              label: const Text('Save changes'),
            ),
          ],
        );
      },
    ),
  );
}

Map<String, dynamic> _editedCharge(
  Map<String, dynamic> source,
  String name,
  int amount,
) {
  final charge = Map<String, dynamic>.from(source)
    ..['name'] = name.isEmpty ? 'Charge' : name
    ..['amount'] = amount;
  final rate = Room.extraChargeInt(charge['rate']);
  final qty = Room.extraChargeInt(charge['quantity']);
  if (rate * qty != amount) {
    charge.remove('rate');
    charge.remove('quantity');
  }
  return charge;
}
