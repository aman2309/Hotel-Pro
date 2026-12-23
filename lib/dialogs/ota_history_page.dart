import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../services/document_output.dart';
import '../services/pdf_text.dart';
import '../stores/hotel_settings_store.dart';
import '../stores/ota_store.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'ota_bookings_dialog.dart';

/// Every booking of one OTA with all its amounts, for all time or chosen
/// dates, with a printable PDF statement. Opens on the dates of the report
/// it was opened from.
Future<void> showOtaHistory(
  BuildContext context, {
  required String platform,
  DateTime? from,
  DateTime? to,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _OtaHistoryPage(platform: platform, from: from, to: to),
  ),
);

/// Settlement of a booking with its OTA, in words.
String _status(OtaBooking b) {
  if (b.payout == 0) return 'Nothing due';
  if (b.payout < 0) return b.received ? 'Paid to OTA' : 'To pay OTA';
  return b.received ? 'Received' : 'To receive';
}

String _period(DateTime? from, DateTime? to) => from == null || to == null
    ? 'All bookings'
    : '${otaDate(from)} to ${otaDate(to)}';

/// Totals of a list of bookings, shared by the page and the PDF.
class _Totals {
  _Totals(List<OtaBooking> list) {
    for (final b in list) {
      nights += b.days;
      amount += b.amount;
      advance += b.otaAdvance;
      atHotel += b.atHotel;
      commission += b.commission;
      payout += b.payout;
      if (!b.received) due += b.payout;
      if (b.received) settled += b.payout;
    }
  }
  int nights = 0, amount = 0, advance = 0, atHotel = 0;
  int commission = 0, payout = 0, due = 0, settled = 0;
  int get earning => amount - commission;
}

/// A4 landscape statement, oldest check-in first.
Future<Uint8List> _statementPdf(
  String platform,
  List<OtaBooking> list,
  DateTime? from,
  DateTime? to,
) async {
  final pdf = pw.Document(theme: await PdfText.theme());
  final totals = _Totals(list);
  const size = 7.0;
  String n(int v) => otaMoney(v).replaceAll('₹', '');

  pw.Widget pad(pw.Widget child) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
    child: child,
  );
  pw.Widget cell(String text, {bool right = false, bool bold = false}) => pad(
    pw.Text(
      text,
      textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
      style: pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    ),
  );

  final hotel = await PdfText.text(
    HotelSettingsStore.hotelName,
    fontSize: 15,
    bold: true,
    maxWidth: 500,
  );
  final title = await PdfText.text(
    '$platform booking statement',
    fontSize: 11,
    bold: true,
    maxWidth: 500,
  );

  final rows = <pw.TableRow>[];
  for (var i = 0; i < list.length; i++) {
    final b = list[i];
    final notes = b.notes.length > 120
        ? '${b.notes.substring(0, 120)}…'
        : b.notes;
    final guest = await PdfText.text(
      b.guestName.isEmpty ? 'Guest' : b.guestName,
      fontSize: size,
      bold: true,
      maxWidth: 88,
    );
    final note = notes.isEmpty
        ? null
        : await PdfText.text(notes, fontSize: 6, maxWidth: 88);
    rows.add(
      pw.TableRow(
        children: [
          cell('${i + 1}'),
          cell('${otaDate(b.checkIn)}\nto ${otaDate(b.checkOut)}'),
          pad(
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [guest, if (note != null) note],
            ),
          ),
          cell(b.bookingRef.isEmpty ? '-' : b.bookingRef),
          cell(b.rooms.isEmpty ? '-' : b.rooms),
          cell('${b.guests}', right: true),
          cell('${b.days}', right: true),
          cell(n(b.ratePerDay), right: true),
          cell(n(b.amount), right: true),
          cell(n(b.otaAdvance), right: true),
          cell(n(b.atHotel), right: true),
          cell(n(b.commission), right: true),
          cell(n(b.payout), right: true),
          cell(n(b.earning), right: true),
          cell(_status(b)),
        ],
      ),
    );
  }

  pw.Widget total(String label, String value) => pw.Expanded(
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(label, style: const pw.TextStyle(fontSize: 7)),
        pw.Text(
          value,
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
        ),
      ],
    ),
  );

  const grey = PdfColor.fromInt(0xFFEFEFEF);
  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      maxPages: 1000,
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Page ${c.pageNumber} of ${c.pagesCount}',
          style: const pw.TextStyle(fontSize: 7),
        ),
      ),
      build: (_) => [
        hotel,
        if (HotelSettingsStore.hotelMobile.isNotEmpty)
          pw.Text(
            'Mobile: ${HotelSettingsStore.hotelMobile}',
            style: const pw.TextStyle(fontSize: 8),
          ),
        if (HotelSettingsStore.gstNumber.isNotEmpty)
          pw.Text(
            'GSTIN: ${HotelSettingsStore.gstNumber}',
            style: const pw.TextStyle(fontSize: 8),
          ),
        pw.SizedBox(height: 8),
        title,
        pw.Text(
          'Period (by check-in date): ${_period(from, to)}  ·  '
          'Printed on ${otaDate(DateTime.now())}  ·  All amounts in ₹',
          style: const pw.TextStyle(fontSize: 8),
        ),
        pw.SizedBox(height: 10),
        pw.Container(
          padding: const pw.EdgeInsets.all(8),
          color: grey,
          child: pw.Row(
            children: [
              total('Bookings', '${list.length}'),
              total('Total amount', otaMoney(totals.amount)),
              total('OTA commission', otaMoney(totals.commission)),
              total('Our earning', otaMoney(totals.earning)),
              total(
                totals.due < 0 ? 'To pay OTA' : 'To receive from OTA',
                otaMoney(totals.due.abs()),
              ),
              total(
                totals.settled < 0 ? 'Paid to OTA' : 'Received from OTA',
                otaMoney(totals.settled.abs()),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Table(
          border: pw.TableBorder.all(
            width: 0.4,
            color: const PdfColor.fromInt(0xFFBDBDBD),
          ),
          columnWidths: const {
            0: pw.FixedColumnWidth(22),
            1: pw.FixedColumnWidth(66),
            2: pw.FixedColumnWidth(96),
            3: pw.FixedColumnWidth(66),
            4: pw.FixedColumnWidth(38),
            5: pw.FixedColumnWidth(36),
            6: pw.FixedColumnWidth(30),
            7: pw.FixedColumnWidth(46),
            8: pw.FixedColumnWidth(52),
            9: pw.FixedColumnWidth(52),
            10: pw.FixedColumnWidth(52),
            11: pw.FixedColumnWidth(54),
            12: pw.FixedColumnWidth(52),
            13: pw.FixedColumnWidth(52),
            14: pw.FixedColumnWidth(52),
          },
          children: [
            pw.TableRow(
              repeat: true,
              decoration: const pw.BoxDecoration(color: grey),
              children: [
                cell('#', bold: true),
                cell('Stay', bold: true),
                cell('Guest', bold: true),
                cell('Booking ID', bold: true),
                cell('Room', bold: true),
                cell('Guests', bold: true, right: true),
                cell('Days', bold: true, right: true),
                cell('Per day', bold: true, right: true),
                cell('Total', bold: true, right: true),
                cell('OTA advance', bold: true, right: true),
                cell('Pays at hotel', bold: true, right: true),
                cell('Commission', bold: true, right: true),
                cell('OTA pays us', bold: true, right: true),
                cell('Our earning', bold: true, right: true),
                cell('Status', bold: true),
              ],
            ),
            ...rows,
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: grey),
              children: [
                cell(''),
                cell('TOTAL', bold: true),
                cell(''),
                cell(''),
                cell(''),
                cell(''),
                cell('${totals.nights}', bold: true, right: true),
                cell(''),
                cell(n(totals.amount), bold: true, right: true),
                cell(n(totals.advance), bold: true, right: true),
                cell(n(totals.atHotel), bold: true, right: true),
                cell(n(totals.commission), bold: true, right: true),
                cell(n(totals.payout), bold: true, right: true),
                cell(n(totals.earning), bold: true, right: true),
                cell(''),
              ],
            ),
          ],
        ),
      ],
    ),
  );
  return pdf.save();
}

class _OtaHistoryPage extends StatefulWidget {
  const _OtaHistoryPage({required this.platform, this.from, this.to});
  final String platform;
  final DateTime? from, to;

  @override
  State<_OtaHistoryPage> createState() => _OtaHistoryPageState();
}

class _OtaHistoryPageState extends State<_OtaHistoryPage> {
  // Both null = all bookings.
  late DateTime? _from = widget.from;
  late DateTime? _to = widget.to;
  bool _busy = false;

  List<OtaBooking> get _list =>
      OtaStore.bookings
          .where(
            (b) =>
                b.platform == widget.platform &&
                OtaStats.inRange(b, _from, _to),
          )
          .toList()
        ..sort((a, b) => a.checkIn.compareTo(b.checkIn));

  Future<void> _pickDates() async {
    final now = DateUtils.dateOnly(DateTime.now());
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(
        start: _from ?? DateTime(now.year, now.month, 1),
        end: _to ?? now,
      ),
      helpText: 'Statement dates (check-in)',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _from = picked.start;
      _to = picked.end;
    });
  }

  Future<void> _pdf({required bool share}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _statementPdf(widget.platform, _list, _from, _to);
      String day(DateTime d) =>
          '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
      final name =
          '${widget.platform.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')}'
          '_statement_'
          '${_from == null || _to == null ? 'all' : '${day(_from!)}_to_${day(_to!)}'}'
          '.pdf';
      if (share) {
        await DocumentOutput.sharePdf(bytes, filename: name);
      } else {
        await DocumentOutput.printPdf(bytes, name: name);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not make the PDF: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final shown = list.reversed.toList(); // newest first on screen
    final totals = _Totals(list);
    final all = _from == null || _to == null;
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        title: Text(
          '${widget.platform} history',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: CustomColors.background,
        surfaceTintColor: CustomColors.transparent,
      ),
      bottomNavigationBar: list.isEmpty
          ? null
          : SafeArea(
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy ? null : () => _pdf(share: true),
                            icon: const Icon(Icons.share_rounded),
                            label: const Text('Share PDF'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: CustomColors.button,
                              foregroundColor: CustomColors.onButton,
                            ),
                            onPressed: _busy ? null : () => _pdf(share: false),
                            icon: const Icon(Icons.print_rounded),
                            label: Text(_busy ? 'Making PDF…' : 'Print statement'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            itemCount: shown.length + 1,
            itemBuilder: (_, i) => i == 0
                ? _top(list.length, totals, all)
                : _booking(shown[i - 1]),
          ),
        ),
      ),
    );
  }

  Widget _top(int count, _Totals t, bool all) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ChoiceChip(
            label: const Text('All'),
            selected: all,
            onSelected: (_) => setState(() => _from = _to = null),
          ),
          ChoiceChip(
            avatar: const Icon(Icons.date_range_rounded, size: 18),
            showCheckmark: false,
            label: Text(all ? 'Custom date' : _period(_from, _to)),
            selected: !all,
            onSelected: (_) => _pickDates(),
          ),
        ],
      ),
      const SizedBox(height: 12),
      CustomSurface(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(
          children: [
            _row('Bookings', '$count · ${t.nights} nights'),
            _row('Total amount', otaMoney(t.amount)),
            _row(
              'Commission',
              otaMoney(t.commission),
              color: CustomColors.error,
            ),
            _row(
              'Our earning',
              otaMoney(t.earning),
              color: CustomColors.available,
            ),
            _row(
              t.due < 0 ? 'To pay OTA' : 'To receive from OTA',
              otaMoney(t.due.abs()),
              color: CustomColors.cleaning,
            ),
            _row(
              t.settled < 0 ? 'Paid to OTA' : 'Received from OTA',
              otaMoney(t.settled.abs()),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (count == 0)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No bookings with check-in on these dates.',
            textAlign: TextAlign.center,
            style: TextStyle(color: CustomColors.muted),
          ),
        ),
    ],
  );

  Widget _booking(OtaBooking b) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CustomSurface(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            b.guestName.isEmpty ? 'Guest' : b.guestName,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          _row('Check-in', otaDate(b.checkIn)),
          _row('Check-out', otaDate(b.checkOut)),
          _row('Booking ID', b.bookingRef.isEmpty ? '-' : b.bookingRef),
          _row('Room', b.rooms.isEmpty ? '-' : b.rooms),
          _row('Guests', '${b.guests}'),
          const Divider(height: 14),
          _row('Per day × days', '${otaMoney(b.ratePerDay)} × ${b.days}'),
          _row('Total amount', otaMoney(b.amount)),
          _row('Advance paid to OTA', otaMoney(b.otaAdvance)),
          _row('Guest pays at hotel', otaMoney(b.atHotel)),
          _row(
            'OTA commission',
            otaMoney(b.commission),
            color: CustomColors.error,
          ),
          _row(
            _status(b),
            otaMoney(b.payout.abs()),
            color: b.received ? null : CustomColors.cleaning,
          ),
          _row(
            'Our earning',
            otaMoney(b.earning),
            color: CustomColors.available,
          ),
          if (b.notes.isNotEmpty) ...[
            const Divider(height: 14),
            Text(
              b.notes,
              style: const TextStyle(fontSize: 12.5, color: CustomColors.muted),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _row(String label, String value, {Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2.5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: CustomColors.muted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(fontWeight: FontWeight.w700, color: color),
          ),
        ),
      ],
    ),
  );
}
