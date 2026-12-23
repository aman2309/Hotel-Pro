import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../services/document_output.dart';
import '../services/pdf_text.dart';
import '../models/room.dart';
import '../stores/hotel_settings_store.dart';
import '../stores/restaurant_bill_store.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';
import '../widgets/custom_text_field.dart';

const _paymentModes = ['Cash', 'UPI', 'Card', 'Other'];

String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year}';
String _time(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${_two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

String _gstLabel(double rate) =>
    rate == rate.roundToDouble() ? '${rate.toInt()}' : '$rate';

void _snack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async {
  final ok = await showCustomBottomSheet<bool>(
    context: context,
    builder: (sheet) => CustomDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        CustomButton.text(
          onPressed: () => Navigator.pop(sheet, false),
          child: const Text('Cancel'),
        ),
        CustomButton(
          onPressed: () => Navigator.pop(sheet, true),
          style: FilledButton.styleFrom(backgroundColor: CustomColors.error),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

Future<bool> _deleteBill(BuildContext context, RestaurantBill bill) async {
  final ok = await _confirm(
    context,
    title: 'Delete bill #${bill.billNo}?',
    message:
        '${bill.table} · ₹${bill.total}. This bill will be removed from '
        'history. This cannot be undone.',
    action: 'Delete',
  );
  if (!ok || !context.mounted) return false;
  try {
    await RestaurantBillStore.delete(bill);
    if (context.mounted) _snack(context, 'Bill #${bill.billNo} deleted.');
    return true;
  } catch (e) {
    if (context.mounted) _snack(context, 'Could not delete: $e');
    return false;
  }
}

// ---------------------------------------------------------------- PDF

Future<Uint8List> restaurantBillPdf(
  RestaurantBill bill, {
  bool roomFood = false,
}) async {
  final theme = await PdfText.theme();
  final pdf = pw.Document(theme: theme);
  final names = <int, pw.Widget>{};
  for (var i = 0; i < bill.items.length; i++) {
    names[i] = await PdfText.text(bill.items[i].name, fontSize: 8, maxWidth: 110);
  }
  final hotel = await PdfText.text(
    HotelSettingsStore.hotelName.toUpperCase(),
    fontSize: 13,
    bold: true,
    align: pw.TextAlign.center,
    maxWidth: 200,
  );
  final address = HotelSettingsStore.hotelAddress.trim().isEmpty
      ? null
      : await PdfText.text(
          HotelSettingsStore.hotelAddress,
          fontSize: 7,
          align: pw.TextAlign.center,
          maxWidth: 200,
        );
  final guest = bill.guestName.trim().isEmpty
      ? null
      : await PdfText.text('Guest: ${bill.guestName}', fontSize: 8);

  const small = pw.TextStyle(fontSize: 8);
  final bold = pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold);
  pw.Widget line() => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 4),
    child: pw.Divider(height: 1, thickness: 0.5, borderStyle: pw.BorderStyle.dashed),
  );
  pw.Widget row(String a, String b, {bool strong = false}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1),
    child: pw.Row(
      children: [
        pw.Expanded(child: pw.Text(a, style: strong ? bold : small)),
        pw.Text(b, style: strong ? bold : small),
      ],
    ),
  );
  final billed = bill.billedAt;

  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.roll80.copyWith(
        marginLeft: 10,
        marginRight: 10,
        marginTop: 12,
        marginBottom: 12,
      ),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Center(child: hotel),
          if (address != null) ...[pw.SizedBox(height: 2), pw.Center(child: address)],
          if (HotelSettingsStore.hotelMobile.isNotEmpty)
            pw.Center(
              child: pw.Text('Mobile: ${HotelSettingsStore.hotelMobile}', style: small),
            ),
          if (HotelSettingsStore.gstNumber.isNotEmpty)
            pw.Center(
              child: pw.Text('GSTIN: ${HotelSettingsStore.gstNumber}', style: small),
            ),
          pw.SizedBox(height: 4),
          pw.Center(
            child: pw.Text(
              roomFood
                  ? 'ROOM FOOD BILL'
                  : bill.isOpen
                  ? 'RESTAURANT BILL (UNPAID)'
                  : 'RESTAURANT BILL',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
            ),
          ),
          line(),
          roomFood
              ? row(bill.table, '')
              : row('Bill No: ${bill.billNo}', 'Table: ${bill.table}'),
          row(_date(billed), _time(billed)),
          if (guest != null) guest,
          if (bill.mobile.trim().isNotEmpty)
            pw.Text('Mobile: ${bill.mobile}', style: small),
          line(),
          pw.Row(
            children: [
              pw.Expanded(child: pw.Text('Item', style: bold)),
              pw.SizedBox(width: 28, child: pw.Text('Qty', style: bold, textAlign: pw.TextAlign.center)),
              pw.SizedBox(width: 34, child: pw.Text('Rate', style: bold, textAlign: pw.TextAlign.right)),
              pw.SizedBox(width: 42, child: pw.Text('Amt', style: bold, textAlign: pw.TextAlign.right)),
            ],
          ),
          pw.SizedBox(height: 3),
          for (var i = 0; i < bill.items.length; i++)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(child: names[i]!),
                  pw.SizedBox(width: 28, child: pw.Text('${bill.items[i].quantity}', style: small, textAlign: pw.TextAlign.center)),
                  pw.SizedBox(width: 34, child: pw.Text('${bill.items[i].rate}', style: small, textAlign: pw.TextAlign.right)),
                  pw.SizedBox(width: 42, child: pw.Text('${bill.items[i].amount}', style: small, textAlign: pw.TextAlign.right)),
                ],
              ),
            ),
          line(),
          row('Subtotal', 'Rs. ${bill.subtotal}'),
          if (bill.discount > 0) row('Discount', '- Rs. ${bill.discount}'),
          if (bill.service > 0)
            row('Service charge ${_gstLabel(bill.serviceRate)}%', 'Rs. ${bill.service}'),
          if (bill.gst > 0) ...[
            row('CGST ${_gstLabel(bill.gstRate / 2)}%', 'Rs. ${(bill.gst / 2).toStringAsFixed(2)}'),
            row('SGST ${_gstLabel(bill.gstRate / 2)}%', 'Rs. ${(bill.gst / 2).toStringAsFixed(2)}'),
          ],
          line(),
          pw.Row(
            children: [
              pw.Expanded(
                child: pw.Text('TOTAL', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
              ),
              pw.Text('Rs. ${bill.total}', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            ],
          ),
          if (!bill.isOpen) row('Paid by', bill.paymentMode),
          if (roomFood) ...[
            pw.SizedBox(height: 6),
            pw.Center(
              child: pw.Text(
                'Included in the room bill. Pay at checkout.',
                style: small,
              ),
            ),
          ],
          pw.SizedBox(height: 8),
          pw.Center(child: pw.Text('Thank you! Visit again.', style: small)),
        ],
      ),
    ),
  );
  return pdf.save();
}

Future<void> printRestaurantBill(BuildContext context, RestaurantBill bill) async {
  try {
    await DocumentOutput.printPdf(
      await restaurantBillPdf(bill),
      name: 'Restaurant_Bill_${bill.billNo}.pdf',
    );
  } catch (e) {
    if (context.mounted) _snack(context, 'Could not print: $e');
  }
}

Future<void> shareRestaurantBill(BuildContext context, RestaurantBill bill) async {
  try {
    await DocumentOutput.sharePdf(
      await restaurantBillPdf(bill),
      filename: 'Restaurant_Bill_${bill.billNo}.pdf',
    );
  } catch (e) {
    if (context.mounted) _snack(context, 'Could not share: $e');
  }
}

// ---------------------------------------------------- Room food bill

/// Restaurant food on a room's bill.
List<Map<String, dynamic>> roomFoodOf(Room room) => [
  for (final c in room.charges)
    if (c['type'] == 'food') c,
];

int roomFoodTotal(Room room) => roomFoodOf(
  room,
).fold(0, (t, c) => t + Room.extraChargeInt(c['amount']));

/// The room's food as a printable bill: same items joined, no GST or service
/// charge, so it matches what the room bill has.
RestaurantBill _roomFoodBill(Room room) {
  final items = <RestaurantBillItem>[];
  for (final c in roomFoodOf(room)) {
    final amount = Room.extraChargeInt(c['amount']);
    var qty = Room.extraChargeInt(c['quantity']);
    var rate = Room.extraChargeInt(c['rate']);
    if (qty < 1 || rate * qty != amount) {
      qty = 1;
      rate = amount;
    }
    final name = '${c['name'] ?? 'Food'}';
    final same = items.where((i) => i.name == name && i.rate == rate);
    if (same.isEmpty) {
      items.add(
        RestaurantBillItem(
          code: Room.extraChargeInt(c['code']),
          name: name,
          rate: rate,
          quantity: qty,
        ),
      );
    } else {
      same.first.quantity += qty;
    }
  }
  return RestaurantBill(
    id: '',
    billNo: 0,
    table: 'Room ${room.roomNumber}',
    items: items,
    createdAtMs: DateTime.now().millisecondsSinceEpoch,
    guestName: room.guestName,
    mobile: room.mobile,
  );
}

/// View, print or share the food served to a booked room. The food is paid
/// with the room bill, so there is nothing to settle here.
class RoomFoodBillPage extends StatelessWidget {
  const RoomFoodBillPage({super.key, required this.room});
  final Room room;

  Future<void> _output(BuildContext context, {required bool share}) async {
    try {
      final bytes = await restaurantBillPdf(_roomFoodBill(room), roomFood: true);
      final name = 'Room_${room.roomNumber}_Food_Bill.pdf';
      share
          ? await DocumentOutput.sharePdf(bytes, filename: name)
          : await DocumentOutput.printPdf(bytes, name: name);
    } catch (e) {
      if (context.mounted) _snack(context, 'Could not make the bill: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final food = roomFoodOf(room);
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        backgroundColor: CustomColors.background,
        foregroundColor: CustomColors.text,
        title: Text(
          'Room ${room.roomNumber} · food bill',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      bottomNavigationBar: food.isEmpty
          ? null
          : SafeArea(
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: CustomButton.outlineIcon(
                            onPressed: () => _output(context, share: true),
                            icon: const Icon(Icons.share_rounded),
                            label: const Text('Share'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: CustomButton.icon(
                            onPressed: () => _output(context, share: false),
                            icon: const Icon(Icons.print_rounded),
                            label: const Text('Print'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      body: food.isEmpty
          ? const Center(child: Text('No food added to this room yet.'))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  children: [
                    Text(
                      '${room.guestName.trim().isEmpty ? 'Guest' : room.guestName}'
                      ' · paid with the room bill at checkout',
                      style: const TextStyle(color: CustomColors.muted),
                    ),
                    const SizedBox(height: 10),
                    for (final c in food)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${c['name'] ?? 'Food'}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          [
                            '₹${Room.extraChargeInt(c['rate'])} × ${Room.extraChargeInt(c['quantity'])}',
                            if (DateTime.tryParse('${c['addedAt']}')
                                case final at?)
                              '${_date(at)} ${_time(at)}',
                          ].join(' · '),
                        ),
                        trailing: Text(
                          '₹${Room.extraChargeInt(c['amount'])}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    const Divider(height: 24),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Total',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          '₹${roomFoodTotal(room)}',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

// ---------------------------------------------------------- Bill page

/// One table bill: change items, discount, GST, payment mode; settle it;
/// print, share or delete it. Used for open tables and for history bills.
class RestaurantBillPage extends StatefulWidget {
  const RestaurantBillPage({super.key, required this.billId});
  final String billId;

  @override
  State<RestaurantBillPage> createState() => _RestaurantBillPageState();
}

class _RestaurantBillPageState extends State<RestaurantBillPage> {
  RestaurantBill? _bill;
  final _discount = TextEditingController();
  final _gst = TextEditingController();
  final _service = TextEditingController();
  bool _gstOn = false;
  bool _serviceOn = false;
  final _guest = TextEditingController();
  final _mobile = TextEditingController();
  String _mode = 'Cash';
  bool _dirty = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
    RestaurantBillStore.bills.addListener(_onBills);
  }

  void _load() {
    final b = RestaurantBillStore.byId(widget.billId);
    if (b == null) return;
    // Work on a copy so nothing changes until the user saves.
    _bill = RestaurantBill.fromJson(b.id, b.toJson());
    _discount.text = b.discount == 0 ? '' : '${b.discount}';
    _gstOn = b.gstRate > 0;
    _serviceOn = b.serviceRate > 0;
    _gst.text = _gstLabel(_gstOn ? b.gstRate : RestaurantTaxStore.gstRate);
    _service.text = _gstLabel(
      _serviceOn ? b.serviceRate : RestaurantTaxStore.serviceRate,
    );
    _guest.text = b.guestName;
    _mobile.text = b.mobile;
    _mode = _paymentModes.contains(b.paymentMode) ? b.paymentMode : 'Other';
  }

  void _onBills() {
    if (!mounted || _dirty || _saving) return;
    setState(_load);
  }

  @override
  void dispose() {
    RestaurantBillStore.bills.removeListener(_onBills);
    _discount.dispose();
    _gst.dispose();
    _service.dispose();
    _guest.dispose();
    _mobile.dispose();
    super.dispose();
  }

  void _changed() => setState(() {
    _dirty = true;
    final b = _bill!;
    b.discount = int.tryParse(_discount.text.trim()) ?? 0;
    b.gstRate = _gstOn ? double.tryParse(_gst.text.trim()) ?? 0 : 0;
    b.serviceRate = _serviceOn ? double.tryParse(_service.text.trim()) ?? 0 : 0;
    b.guestName = _guest.text.trim();
    b.mobile = _mobile.text.trim();
    b.paymentMode = _mode;
  });

  /// GST / service charge changed: update the bill and remember the
  /// choice for the next bills.
  void _taxChanged() {
    _changed();
    RestaurantTaxStore.save(
      gstOn: _gstOn,
      gstRate: double.tryParse(_gst.text.trim()) ?? RestaurantTaxStore.gstRate,
      serviceOn: _serviceOn,
      serviceRate:
          double.tryParse(_service.text.trim()) ?? RestaurantTaxStore.serviceRate,
    );
  }

  Widget _taxRow(
    String label,
    bool on,
    ValueChanged<bool> onToggle,
    TextEditingController percent,
    String? amount,
  ) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
    decoration: BoxDecoration(
      color: CustomColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: on ? CustomColors.primary : CustomColors.border),
    ),
    child: Row(
      children: [
        Checkbox(
          value: on,
          activeColor: CustomColors.primary,
          onChanged: (v) => onToggle(v ?? false),
        ),
        Expanded(
          child: GestureDetector(
            onTap: () => onToggle(!on),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (amount != null)
                  Text(
                    amount,
                    style: const TextStyle(fontSize: 12, color: CustomColors.muted),
                  ),
              ],
            ),
          ),
        ),
        SizedBox(
          width: 86,
          child: TextField(
            controller: percent,
            enabled: on,
            textAlign: TextAlign.right,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            onChanged: (_) => _taxChanged(),
            decoration: InputDecoration(
              isDense: true,
              suffixText: '%',
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
      ],
    ),
  );

  Future<bool> _save({bool settle = false}) async {
    final b = _bill!;
    if (b.items.isEmpty) {
      _snack(context, 'Add at least one item, or delete the bill.');
      return false;
    }
    if (b.discount > b.subtotal) {
      _snack(context, 'Discount cannot be more than ₹${b.subtotal}.');
      return false;
    }
    setState(() => _saving = true);
    if (settle) {
      b
        ..status = 'paid'
        ..paidAtMs = DateTime.now().millisecondsSinceEpoch;
    }
    try {
      await RestaurantBillStore.save(b);
    } catch (e) {
      if (settle) b.status = 'open';
      if (mounted) {
        setState(() => _saving = false);
        _snack(context, 'Could not save: $e');
      }
      return false;
    }
    if (!mounted) return true;
    setState(() {
      _saving = false;
      _dirty = false;
    });
    return true;
  }

  Future<void> _settle() async {
    if (!await _save(settle: true) || !mounted) return;
    final b = _bill!;
    final next = await showCustomBottomSheet<String>(
      context: context,
      builder: (sheet) => CustomDialog(
        title: Text('Bill #${b.billNo} paid · ₹${b.total}'),
        content: Text('${b.table} is free now. Print or share the bill?'),
        actions: [
          CustomButton.text(
            onPressed: () => Navigator.pop(sheet, 'done'),
            child: const Text('Done'),
          ),
          CustomButton.outlineIcon(
            onPressed: () => Navigator.pop(sheet, 'share'),
            icon: const Icon(Icons.share_rounded),
            label: const Text('Share'),
          ),
          CustomButton.icon(
            onPressed: () => Navigator.pop(sheet, 'print'),
            icon: const Icon(Icons.print_rounded),
            label: const Text('Print'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (next == 'print') await printRestaurantBill(context, b);
    if (next == 'share' && mounted) await shareRestaurantBill(context, b);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _output(bool share) async {
    if (_dirty && !await _save()) return;
    if (!mounted) return;
    share
        ? await shareRestaurantBill(context, _bill!)
        : await printRestaurantBill(context, _bill!);
  }

  @override
  Widget build(BuildContext context) {
    final b = _bill;
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        backgroundColor: CustomColors.background,
        foregroundColor: CustomColors.text,
        title: Text(
          b == null ? 'Bill' : 'Bill #${b.billNo} · ${b.table}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: b == null
            ? null
            : [
                IconButton(
                  tooltip: 'Print',
                  onPressed: _saving ? null : () => _output(false),
                  icon: const Icon(Icons.print_rounded),
                ),
                IconButton(
                  tooltip: 'Share',
                  onPressed: _saving ? null : () => _output(true),
                  icon: const Icon(Icons.share_rounded),
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: _saving
                      ? null
                      : () async {
                          if (await _deleteBill(context, b) && mounted) {
                            Navigator.pop(context);
                          }
                        },
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
                const SizedBox(width: 6),
              ],
      ),
      body: b == null
          ? const Center(child: Text('This bill was deleted.'))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
                  children: [
                    _statusCard(b),
                    const SizedBox(height: 14),
                    const _Label('Items'),
                    for (final item in List.of(b.items))
                      _itemRow(b, item),
                    if (b.isOpen)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'To add more food, go back, pick items and choose ${b.table}.',
                          style: const TextStyle(fontSize: 12, color: CustomColors.muted),
                        ),
                      ),
                    const SizedBox(height: 16),
                    const _Label('Bill details'),
                    _taxRow(
                      'GST',
                      _gstOn,
                      (v) {
                        _gstOn = v;
                        _taxChanged();
                      },
                      _gst,
                      b.gst > 0 ? '₹${b.gst} (CGST + SGST)' : null,
                    ),
                    _taxRow(
                      'Service charge',
                      _serviceOn,
                      (v) {
                        _serviceOn = v;
                        _taxChanged();
                      },
                      _service,
                      b.service > 0 ? '₹${b.service}' : null,
                    ),
                    const SizedBox(height: 4),
                    CustomTextField(
                      controller: _discount,
                      label: 'Discount ₹',
                      icon: Icons.discount_outlined,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => _changed(),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: CustomTextField(
                            controller: _guest,
                            label: 'Guest name (optional)',
                            icon: Icons.person_outline_rounded,
                            textCapitalization: TextCapitalization.words,
                            onChanged: (_) => _changed(),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: CustomTextField(
                            controller: _mobile,
                            label: 'Mobile (optional)',
                            icon: Icons.phone_outlined,
                            keyboardType: TextInputType.phone,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            maxLength: 10,
                            onChanged: (_) => _changed(),
                          ),
                        ),
                      ],
                    ),
                    const _Label('Payment mode'),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final m in _paymentModes)
                          ChoiceChip(
                            showCheckmark: false,
                            selected: _mode == m,
                            selectedColor: CustomColors.button,
                            backgroundColor: CustomColors.surface,
                            side: const BorderSide(color: CustomColors.border),
                            labelStyle: TextStyle(
                              color: _mode == m ? CustomColors.onButton : CustomColors.text,
                              fontWeight: FontWeight.w600,
                            ),
                            label: Text(m),
                            onSelected: (_) {
                              _mode = m;
                              _changed();
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _totals(b),
                  ],
                ),
              ),
            ),
      bottomNavigationBar: b == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Row(
                      children: [
                        if (b.isOpen && _dirty) ...[
                          Expanded(
                            child: CustomButton.outline(
                              onPressed: _saving ? null : () => _save(),
                              child: const Text('Save'),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          flex: 2,
                          child: b.isOpen
                              ? CustomButton.icon(
                                  onPressed: _saving ? null : _settle,
                                  icon: const Icon(Icons.check_circle_rounded),
                                  label: Text('Settle bill · ₹${b.total}'),
                                )
                              : CustomButton.icon(
                                  onPressed: _saving || !_dirty
                                      ? null
                                      : () async {
                                          if (await _save() && mounted) {
                                            _snack(context, 'Bill #${b.billNo} updated.');
                                          }
                                        },
                                  icon: const Icon(Icons.save_rounded),
                                  label: Text(_dirty ? 'Save changes' : 'Saved'),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _statusCard(RestaurantBill b) {
    final open = b.isOpen;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: open ? CustomColors.cleaningTint : CustomColors.availableTint,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Icon(
            open ? Icons.table_restaurant_rounded : Icons.verified_rounded,
            color: open ? CustomColors.cleaning : CustomColors.available,
            size: 30,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  open ? '${b.table} · running' : 'Paid · ${b.paymentMode}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: open ? CustomColors.cleaning : CustomColors.available,
                  ),
                ),
                Text(
                  open
                      ? 'Opened ${_time(b.createdAt)}, ${_date(b.createdAt)}'
                      : 'Paid ${_time(b.billedAt)}, ${_date(b.billedAt)}',
                  style: const TextStyle(fontSize: 12, color: CustomColors.text),
                ),
              ],
            ),
          ),
          Text(
            '₹${b.total}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget _itemRow(RestaurantBill b, RestaurantBillItem item) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
    decoration: BoxDecoration(
      color: CustomColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: CustomColors.border),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                '₹${item.rate} × ${item.quantity} = ₹${item.amount}',
                style: const TextStyle(fontSize: 12, color: CustomColors.muted),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: item.quantity == 1 ? 'Remove' : 'Less',
          onPressed: () => setState(() {
            _dirty = true;
            if (item.quantity <= 1) {
              b.items.remove(item);
            } else {
              item.quantity -= 1;
            }
          }),
          icon: Icon(
            item.quantity == 1 ? Icons.delete_outline_rounded : Icons.remove_rounded,
            size: 20,
          ),
        ),
        Text('${item.quantity}', style: const TextStyle(fontWeight: FontWeight.w800)),
        IconButton(
          tooltip: 'More',
          onPressed: () => setState(() {
            _dirty = true;
            item.quantity += 1;
          }),
          icon: const Icon(Icons.add_rounded, size: 20),
        ),
      ],
    ),
  );

  Widget _totals(RestaurantBill b) {
    Widget row(String a, String v, {bool big = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              a,
              style: TextStyle(
                fontSize: big ? 17 : 14,
                fontWeight: big ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            v,
            style: TextStyle(
              fontSize: big ? 20 : 14,
              fontWeight: big ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CustomColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CustomColors.border),
      ),
      child: Column(
        children: [
          row('Subtotal', '₹${b.subtotal}'),
          if (b.discount > 0) row('Discount', '- ₹${b.discount}'),
          if (b.service > 0)
            row('Service charge ${_gstLabel(b.serviceRate)}%', '₹${b.service}'),
          if (b.gst > 0) ...[
            row('CGST ${_gstLabel(b.gstRate / 2)}%', '₹${(b.gst / 2).toStringAsFixed(2)}'),
            row('SGST ${_gstLabel(b.gstRate / 2)}%', '₹${(b.gst / 2).toStringAsFixed(2)}'),
          ],
          const Divider(height: 18),
          row('Total', '₹${b.total}', big: true),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8, left: 2),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: CustomColors.muted,
      ),
    ),
  );
}

// ------------------------------------------------------- History page

/// All table bills: running and paid, by day range, with search.
class RestaurantBillsHistoryPage extends StatefulWidget {
  const RestaurantBillsHistoryPage({super.key});

  @override
  State<RestaurantBillsHistoryPage> createState() => _HistoryState();
}

class _HistoryState extends State<RestaurantBillsHistoryPage> {
  String _range = 'today';
  String _status = 'all';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _inRange(RestaurantBill b) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final at = b.billedAt;
    return switch (_range) {
      'today' => !at.isBefore(today),
      'yesterday' =>
        !at.isBefore(today.subtract(const Duration(days: 1))) && at.isBefore(today),
      'week' => !at.isBefore(today.subtract(const Duration(days: 6))),
      'month' => !at.isBefore(DateTime(now.year, now.month)),
      _ => true,
    };
  }

  void _open(RestaurantBill b) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => RestaurantBillPage(billId: b.id)),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        backgroundColor: CustomColors.background,
        foregroundColor: CustomColors.text,
        title: const Text('Restaurant bills', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: ValueListenableBuilder<List<RestaurantBill>>(
        valueListenable: RestaurantBillStore.bills,
        builder: (context, all, _) {
          final q = _search.text.trim().toLowerCase();
          final list = all.where((b) {
            if (b.isOpen ? _status == 'paid' : _status == 'open') return false;
            if (!b.isOpen && !_inRange(b)) return false;
            if (q.isEmpty) return true;
            return '${b.billNo}' == q.replaceAll('#', '') ||
                b.table.toLowerCase().contains(q) ||
                b.guestName.toLowerCase().contains(q) ||
                b.mobile.contains(q);
          }).toList();
          final paid = list.where((b) => !b.isOpen);
          final sales = paid.fold(0, (a, b) => a + b.total);
          final modes = <String, int>{};
          for (final b in paid) {
            modes[b.paymentMode] = (modes[b.paymentMode] ?? 0) + b.total;
          }
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
                children: [
                  CustomTextField(
                    controller: _search,
                    label: 'Search bill no, table, guest or mobile',
                    icon: Icons.search_rounded,
                    margin: const EdgeInsets.only(bottom: 10),
                    onChanged: (_) => setState(() {}),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (k, label) in const [
                          ('today', 'Today'),
                          ('yesterday', 'Yesterday'),
                          ('week', '7 days'),
                          ('month', 'This month'),
                          ('all', 'All'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _chip(label, _range == k, () => setState(() => _range = k)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final (k, label) in const [
                        ('all', 'All'),
                        ('open', 'Running'),
                        ('paid', 'Paid'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _chip(label, _status == k, () => setState(() => _status = k)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: CustomColors.button,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Restaurant sales',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        Text(
                          '₹$sales',
                          style: const TextStyle(
                            color: CustomColors.onButton,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          [
                            '${paid.length} paid bill${paid.length == 1 ? '' : 's'}',
                            for (final e in modes.entries) '${e.key} ₹${e.value}',
                          ].join('  ·  '),
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(
                        child: Text('No bills here.', style: TextStyle(color: CustomColors.muted)),
                      ),
                    ),
                  for (final b in list) _billTile(b),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
    showCheckmark: false,
    selected: selected,
    selectedColor: CustomColors.button,
    backgroundColor: CustomColors.surface,
    side: const BorderSide(color: CustomColors.border),
    labelStyle: TextStyle(
      color: selected ? CustomColors.onButton : CustomColors.text,
      fontWeight: FontWeight.w600,
    ),
    label: Text(label),
    onSelected: (_) => onTap(),
  );

  Widget _billTile(RestaurantBill b) {
    final at = b.billedAt;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: CustomColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CustomColors.border),
      ),
      child: ListTile(
        onTap: () => _open(b),
        contentPadding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
        leading: CircleAvatar(
          backgroundColor: b.isOpen ? CustomColors.cleaningTint : CustomColors.availableTint,
          child: Text(
            b.table.length > 3 ? b.table.substring(0, 3) : b.table,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: b.isOpen ? CustomColors.cleaning : CustomColors.available,
            ),
          ),
        ),
        title: Text(
          '#${b.billNo} · ${b.table}${b.guestName.isEmpty ? '' : ' · ${b.guestName}'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${_date(at)}, ${_time(at)} · ${b.items.length} item${b.items.length == 1 ? '' : 's'} · '
          '${b.isOpen ? 'Running' : b.paymentMode}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('₹${b.total}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'edit':
                    _open(b);
                  case 'print':
                    await printRestaurantBill(context, b);
                  case 'share':
                    await shareRestaurantBill(context, b);
                  case 'delete':
                    await _deleteBill(context, b);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('View / edit')),
                PopupMenuItem(value: 'print', child: Text('Print')),
                PopupMenuItem(value: 'share', child: Text('Share')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------- Tables page

/// Add, rename and remove dining tables.
class RestaurantTablesPage extends StatefulWidget {
  const RestaurantTablesPage({super.key});

  @override
  State<RestaurantTablesPage> createState() => _TablesState();
}

class _TablesState extends State<RestaurantTablesPage> {
  Future<String?> _askName({String? current}) {
    final controller = TextEditingController(
      text: current ?? RestaurantTableStore.nextName(),
    )..selection = TextSelection(baseOffset: 0, extentOffset: (current ?? RestaurantTableStore.nextName()).length);
    String? error;
    return showCustomBottomSheet<String>(
      context: context,
      builder: (sheet) => StatefulBuilder(
        builder: (context, setSheet) {
          void done() {
            final name = controller.text.trim();
            if (name.isEmpty) {
              setSheet(() => error = 'Type a table name.');
              return;
            }
            if (RestaurantTableStore.exists(name, except: current)) {
              setSheet(() => error = '$name already exists.');
              return;
            }
            Navigator.pop(sheet, name);
          }

          return CustomDialog(
            title: Text(current == null ? 'Add table' : 'Rename $current'),
            notice: error == null
                ? null
                : Text(error!, style: const TextStyle(color: CustomColors.error)),
            content: SizedBox(
              width: 400,
              child: CustomTextField(
                controller: controller,
                autofocus: true,
                label: 'Table name — e.g. T7, 7, Garden 1',
                icon: Icons.table_restaurant_rounded,
                textCapitalization: TextCapitalization.words,
                maxLength: 20,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => done(),
              ),
            ),
            actions: [
              CustomButton.text(
                onPressed: () => Navigator.pop(sheet),
                child: const Text('Cancel'),
              ),
              CustomButton(onPressed: done, child: const Text('Save')),
            ],
          );
        },
      ),
    );
  }

  Future<void> _add() async {
    final name = await _askName();
    if (name == null) return;
    await RestaurantTableStore.add(name);
    if (mounted) setState(() {});
  }

  Future<void> _quickAdd(int count) async {
    for (var i = 0; i < count; i++) {
      await RestaurantTableStore.add(RestaurantTableStore.nextName());
    }
    if (mounted) setState(() {});
  }

  Future<void> _rename(String table) async {
    final name = await _askName(current: table);
    if (name == null || name == table) return;
    await RestaurantTableStore.rename(table, name);
    // A running bill follows its table's new name.
    final open = RestaurantBillStore.openBillFor(table);
    if (open != null) {
      open.table = name;
      try {
        await RestaurantBillStore.save(open);
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Future<void> _remove(String table) async {
    if (RestaurantBillStore.openBillFor(table) != null) {
      _snack(context, '$table has a running bill. Settle or delete it first.');
      return;
    }
    final ok = await _confirm(
      context,
      title: 'Remove $table?',
      message: 'Old bills of $table stay in history.',
      action: 'Remove',
    );
    if (!ok) return;
    await RestaurantTableStore.remove(table);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tables = RestaurantTableStore.tables;
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        backgroundColor: CustomColors.background,
        foregroundColor: CustomColors.text,
        title: const Text('Dining tables', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          TextButton.icon(
            onPressed: _add,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add table'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
            children: [
              const Text(
                'Name tables your way (T1, 1, Garden 2…). Food for a table gets '
                'its own restaurant bill, separate from room bills.',
                style: TextStyle(fontSize: 13, color: CustomColors.muted),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 18),
                    label: Text('Add ${RestaurantTableStore.nextName()}'),
                    onPressed: () => _quickAdd(1),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.playlist_add_rounded, size: 18),
                    label: const Text('Add 5 more'),
                    onPressed: () => _quickAdd(5),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (tables.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: Text('No tables yet. Tap Add table.', style: TextStyle(color: CustomColors.muted)),
                  ),
                ),
              for (final t in List.of(tables))
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: CustomColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CustomColors.border),
                  ),
                  child: ListTile(
                    leading: const Icon(Icons.table_restaurant_rounded),
                    title: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: RestaurantBillStore.openBillFor(t) == null
                        ? const Text('Free')
                        : Text('Running · ₹${RestaurantBillStore.openBillFor(t)!.total}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Rename',
                          onPressed: () => _rename(t),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          onPressed: () => _remove(t),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
