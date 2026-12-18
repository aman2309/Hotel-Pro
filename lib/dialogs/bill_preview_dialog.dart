import 'dart:typed_data';

import '../widgets/custom_bottom_sheet.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/bill_record.dart';
import '../models/room.dart';
import '../stores/hotel_settings_store.dart';
import '../services/document_output.dart';
import '../services/pdf_text.dart';

/// Short bill number for print and screen. Stored numbers are long random
/// ids (BILL_ + 32 hex); guests only need a short reference.
String displayBillNumber(String raw) {
  final match = RegExp(r'^BILL_([0-9a-f]{8})[0-9a-f]{24}$').firstMatch(raw);
  return match == null ? raw : 'B-${match.group(1)!.toUpperCase()}';
}

Future<void> showBillPreviewDialog(
  BuildContext context,
  BillRecord bill, {
  bool applyGst = false,
}) async {
  await showCustomBottomSheet(
    context: context,
    builder: (BuildContext dialogContext) {
      return BillPreviewDialog(bill: bill, applyGst: applyGst);
    },
  );
}

class BillPreviewDialog extends StatefulWidget {
  const BillPreviewDialog({
    super.key,
    required this.bill,
    this.applyGst = false,
  });

  final BillRecord bill;
  final bool applyGst;

  @override
  State<BillPreviewDialog> createState() => _BillPreviewDialogState();
}

/// Share a checked-out bill as a PDF (WhatsApp, email…) without opening the
/// preview, e.g. from History. Same PDF as Print.
Future<void> shareBillPdf(BillRecord bill) async {
  final state = _BillPreviewDialogState._headless(bill);
  await state.shareBill();
}

class _BillPreviewDialogState extends State<BillPreviewDialog> {
  _BillPreviewDialogState();
  _BillPreviewDialogState._headless(BillRecord bill)
    : _headlessBill = bill,
      gstOnBill = bill.applyGst;

  BillRecord? _headlessBill;
  late bool gstOnBill;

  BillRecord get bill => _headlessBill ?? widget.bill;

  @override
  void initState() {
    super.initState();
    gstOnBill = widget.applyGst || bill.applyGst;
  }

  String formatDateTime(DateTime? date) {
    if (date == null) {
      return "-";
    }

    final String day = date.day.toString().padLeft(2, "0");
    final String month = date.month.toString().padLeft(2, "0");

    int hour = date.hour;
    final String period = hour >= 12 ? "PM" : "AM";

    hour = hour % 12;

    if (hour == 0) {
      hour = 12;
    }

    final String minute = date.minute.toString().padLeft(2, "0");

    return "$day-$month-${date.year}  $hour:$minute $period";
  }

  String formatPartPaymentDateTime(dynamic value) {
    if (value == null || value.toString().isEmpty) {
      return "-";
    }

    try {
      return formatDateTime(DateTime.parse(value.toString()));
    } catch (error) {
      return "-";
    }
  }

  int totalPartPayments() {
    int total = 0;

    for (final payment in bill.partPayments) {
      total += payment["amount"] as int? ?? 0;
    }

    return total;
  }

  int subtotal() {
    return bill.totalBill - bill.discount;
  }

  int gstAmount() {
    if (!gstOnBill) {
      return 0;
    }
    return (subtotal() * HotelSettingsStore.gstTaxRate / 100).round();
  }

  int grandTotal() {
    return subtotal() + gstAmount();
  }

  bool get isCheckedOut => bill.checkoutTime != null;

  int amountReceived() {
    final int received = bill.advance + totalPartPayments();
    if (isCheckedOut) {
      return received + bill.balance;
    }
    return received;
  }

  int balanceDue() {
    final int due = grandTotal() - amountReceived();
    return due < 0 ? 0 : due;
  }

  String gstRateLabel() {
    return HotelSettingsStore.gstTaxRate.toString().replaceFirst(
      RegExp(r'\.0$'),
      '',
    );
  }

  String stayDuration() => bill.stayDurationLabel();

  Future<void> printBill() async {
    await DocumentOutput.printPdf(
      await buildBillPdf(),
      name: 'Bill-${displayBillNumber(bill.billNumber)}',
    );
  }

  Future<void> shareBill() async {
    await DocumentOutput.sharePdf(
      await buildBillPdf(),
      filename: 'Bill-${displayBillNumber(bill.billNumber)}.pdf',
    );
  }

  Future<Uint8List> buildBillPdf() async {
    final pw.Document document = pw.Document(
      theme: await PdfText.theme(),
      title: 'Bill ${displayBillNumber(bill.billNumber)}',
    );
    final bool showGst = gstOnBill;
    final int gst = gstAmount();
    final int total = grandTotal();
    final int received = amountReceived();
    final int due = balanceDue();
    final bool checkedOut = isCheckedOut;
    const double contentWidth = 595.28 - 2 * 32;
    const PdfColor rule = PdfColors.grey400;

    String rs(Object amount) => "\u20B9$amount";
    String mode(String value) => value.trim().isEmpty ? "" : "  ($value)";

    Future<pw.Widget> billLine(
      String title,
      String value, {
      bool bold = false,
      double size = 10,
    }) async {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: await PdfText.text(
                title,
                fontSize: size,
                bold: bold,
                maxWidth: contentWidth * 0.6,
              ),
            ),
            pw.SizedBox(width: 12),
            await PdfText.text(value, fontSize: size, bold: bold),
          ],
        ),
      );
    }

    Future<pw.Widget> info(String title, String value) async {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              title.toUpperCase(),
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
            ),
            await PdfText.text(
              value.trim().isEmpty ? "-" : value.trim(),
              fontSize: 10,
              bold: true,
              maxWidth: contentWidth / 2 - 12,
            ),
          ],
        ),
      );
    }

    pw.Widget section(String title) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 8, bottom: 3),
      child: pw.Text(
        title,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.grey800,
        ),
      ),
    );

    pw.Widget divider() => pw.Divider(color: rule, thickness: 0.6, height: 10);

    final String hotelAddress = HotelSettingsStore.hotelAddress.trim();
    final List<String> contact = [
      if (HotelSettingsStore.hotelMobile.trim().isNotEmpty)
        "Mobile: ${HotelSettingsStore.hotelMobile.trim()}",
      if (HotelSettingsStore.registrationNumber.trim().isNotEmpty)
        "Reg. No.: ${HotelSettingsStore.registrationNumber.trim()}",
      if (HotelSettingsStore.gstNumber.trim().isNotEmpty)
        "GSTIN: ${HotelSettingsStore.gstNumber.trim()}",
    ];

    final List<pw.Widget> content = [
      pw.Center(
        child: await PdfText.text(
          HotelSettingsStore.hotelName.toUpperCase(),
          fontSize: 18,
          bold: true,
          maxWidth: contentWidth,
          align: pw.TextAlign.center,
        ),
      ),
      if (hotelAddress.isNotEmpty) ...[
        pw.SizedBox(height: 2),
        pw.Center(
          child: await PdfText.text(
            hotelAddress,
            fontSize: 9,
            maxWidth: contentWidth,
            align: pw.TextAlign.center,
          ),
        ),
      ],
      if (contact.isNotEmpty) ...[
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            contact.join("   |   "),
            style: const pw.TextStyle(fontSize: 9),
          ),
        ),
      ],
      pw.SizedBox(height: 8),
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        color: PdfColors.grey200,
        child: pw.Center(
          child: pw.Text(
            showGst ? "TAX INVOICE" : "ROOM BILL",
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
        ),
      ),
      pw.SizedBox(height: 6),
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                await info("Bill No.", displayBillNumber(bill.billNumber)),
                await info("Guest Name", bill.guestName),
                await info("Mobile", bill.mobile),
                if (showGst && bill.customerGstNumber.trim().isNotEmpty)
                  await info("Customer GSTIN", bill.customerGstNumber.trim()),
                await info("Room", "${bill.roomNumber} - ${bill.roomType}"),
              ],
            ),
          ),
          pw.SizedBox(width: 12),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                await info(
                  "Check-in",
                  formatDateTime(bill.bookingTime ?? bill.bookingDate),
                ),
                await info("Checkout", formatDateTime(bill.checkoutTime)),
                await info("Stay Duration", stayDuration()),
                await info(
                  "Rate / Days",
                  "${rs(bill.roomRate)} / day  x  ${bill.bookedDays}",
                ),
              ],
            ),
          ),
        ],
      ),
      divider(),
      section("CHARGES"),
      await billLine("Room Bill", rs(bill.roomBill)),
      for (final charge in bill.charges)
        await billLine(
          Room.extraChargeTitle(charge),
          rs(charge["amount"] ?? 0),
        ),
      divider(),
      await billLine("Total Bill", rs(bill.totalBill), bold: true),
      if (bill.discount > 0)
        await billLine("Discount", "- ${rs(bill.discount)}"),
      if (showGst) ...[
        await billLine("Taxable Amount", rs(subtotal())),
        await billLine("GST (${gstRateLabel()}%)", rs(gst)),
        await billLine("GRAND TOTAL", rs(total), bold: true, size: 12),
      ] else
        await billLine(
          "FINAL BILL",
          rs(bill.totalBill - bill.discount),
          bold: true,
          size: 12,
        ),
      divider(),
      section("PAYMENTS"),
      await billLine(
        "Advance${mode(bill.advancePaymentMode)}",
        rs(bill.advance),
      ),
      for (final payment in bill.partPayments)
        await billLine(
          "Part payment  ${formatPartPaymentDateTime(payment["dateTime"])}"
          "${mode(payment["paymentMode"]?.toString() ?? "")}",
          rs(payment["amount"] ?? 0),
        ),
      if (checkedOut)
        await billLine(
          "Paid at checkout${mode(bill.paymentMode)}",
          rs(bill.balance),
        ),
      divider(),
      await billLine("TOTAL RECEIVED", rs(received), bold: true, size: 11),
      if (!checkedOut || due > 0)
        await billLine("BALANCE DUE", rs(due), bold: true, size: 11),
      pw.SizedBox(height: 18),
      pw.Center(
        child: pw.Text(
          "Thank you for staying with us",
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
        ),
      ),
    ];

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 32, vertical: 28),
        build: (pw.Context pdfContext) => content,
      ),
    );

    return document.save();
  }

  Widget hotelLine(String text, {bool bold = false}) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 11,
        height: 1.5,
        color: bold ? CustomColors.text : CustomColors.muted,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int payable = gstOnBill
        ? grandTotal()
        : bill.totalBill - bill.discount;
    final int due = isCheckedOut ? 0 : balanceDue();

    return CustomDialog(
      icon: const CustomIconBadge(Icons.receipt_long_rounded),
      title: CustomSheetTitle(
        "Bill ${displayBillNumber(bill.billNumber)}",
        subtitle: "Room ${bill.roomNumber} · ${bill.guestName}",
      ),
      content: SizedBox(
        width: 650,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: CustomColors.neutralTint,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  Text(
                    HotelSettingsStore.hotelName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (HotelSettingsStore.hotelAddress.isNotEmpty)
                    hotelLine(HotelSettingsStore.hotelAddress),
                  hotelLine(
                    [
                      if (HotelSettingsStore.hotelMobile.isNotEmpty)
                        "Mobile ${HotelSettingsStore.hotelMobile}",
                      if (HotelSettingsStore.registrationNumber.isNotEmpty)
                        "Reg. ${HotelSettingsStore.registrationNumber}",
                    ].join(" · "),
                  ),
                  if (HotelSettingsStore.gstNumber.isNotEmpty)
                    hotelLine(
                      "GST ${HotelSettingsStore.gstNumber}",
                      bold: gstOnBill,
                    ),
                  const SizedBox(height: 14),
                  Text(
                    gstOnBill ? "Grand total" : "Final bill",
                    style: const TextStyle(
                      fontSize: 12,
                      color: CustomColors.muted,
                    ),
                  ),
                  Text(
                    "₹$payable",
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 6),
                  CustomStatusBadge(
                    label: due > 0
                        ? "Balance due ₹$due"
                        : isCheckedOut
                        ? "Paid · Checked out"
                        : "Fully paid",
                    color: due > 0
                        ? CustomColors.error
                        : CustomColors.available,
                  ),
                ],
              ),
            ),
            const CustomSectionTitle("Guest"),
            CustomDetailCard(
              children: [
                CustomDetailRow("Guest name", bill.guestName),
                CustomDetailRow("Mobile number", bill.mobile),
                if (gstOnBill && bill.customerGstNumber.trim().isNotEmpty)
                  CustomDetailRow(
                    "Customer GSTIN",
                    bill.customerGstNumber.trim(),
                  ),
              ],
            ),
            const CustomSectionTitle("Stay"),
            CustomDetailCard(
              children: [
                CustomDetailRow(
                  "Room",
                  "${bill.roomNumber} · ${bill.roomType}",
                ),
                CustomDetailRow(
                  "Check-in",
                  formatDateTime(bill.bookingTime ?? bill.bookingDate),
                ),
                CustomDetailRow("Check-out", formatDateTime(bill.checkoutTime)),
                CustomDetailRow("Stay duration", stayDuration(), strong: true),
              ],
            ),
            const CustomSectionTitle("Charges"),
            CustomDetailCard(
              children: [
                CustomDetailRow("Room rate", "₹${bill.roomRate} / day"),
                CustomDetailRow("Booked days", bill.bookedDays.toString()),
                CustomDetailRow("Room bill", "₹${bill.roomBill}"),
                if (bill.charges.isEmpty)
                  const CustomDetailRow("Extra charges", "None")
                else
                  ...bill.charges.map(
                    (charge) => CustomDetailRow(
                      Room.extraChargeTitle(charge),
                      "₹${charge["amount"] ?? 0}",
                    ),
                  ),
                const CustomDetailDivider(),
                CustomDetailRow("Total bill", "₹${bill.totalBill}"),
                CustomDetailRow(
                  "Discount",
                  bill.discount > 0 ? "− ₹${bill.discount}" : "₹0",
                  valueColor: bill.discount > 0 ? CustomColors.available : null,
                ),
                if (gstOnBill) ...[
                  CustomDetailRow("Taxable amount", "₹${subtotal()}"),
                  CustomDetailRow(
                    "GST (${gstRateLabel()}%)",
                    "₹${gstAmount()}",
                  ),
                  const CustomDetailDivider(),
                  CustomDetailRow(
                    "Grand total",
                    "₹${grandTotal()}",
                    strong: true,
                  ),
                ] else ...[
                  const CustomDetailDivider(),
                  CustomDetailRow(
                    "Final bill",
                    "₹${bill.totalBill - bill.discount}",
                    strong: true,
                  ),
                ],
              ],
            ),
            const CustomSectionTitle("Payments"),
            CustomDetailCard(
              children: [
                CustomDetailRow(
                  "Advance",
                  "₹${bill.advance} · ${bill.advancePaymentMode.isEmpty ? "-" : bill.advancePaymentMode}",
                ),
                ...bill.partPayments.map(
                  (payment) => CustomDetailRow(
                    "Part payment\n${formatPartPaymentDateTime(payment["dateTime"])}",
                    "₹${payment["amount"] ?? 0} · ${payment["paymentMode"] ?? "-"}",
                  ),
                ),
                if (bill.partPayments.isNotEmpty)
                  CustomDetailRow(
                    "Total part payment",
                    "₹${totalPartPayments()}",
                  ),
                if (isCheckedOut)
                  CustomDetailRow(
                    "Final balance paid",
                    "₹${bill.balance} · ${bill.paymentMode.isEmpty ? "-" : bill.paymentMode}",
                  )
                else
                  CustomDetailRow(
                    "Balance due",
                    "₹${balanceDue()}",
                    valueColor: balanceDue() > 0 ? CustomColors.error : null,
                  ),
                const CustomDetailDivider(),
                CustomDetailRow(
                  "Total received",
                  "₹${amountReceived()}",
                  strong: true,
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              "Thank you for staying with us",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: CustomColors.muted),
            ),
          ],
        ),
      ),
      actions: [
        CustomButton.text(
          onPressed: () {
            Navigator.pop(context);
          },
          child: const Text("Close"),
        ),
        CustomButton.outlineIcon(
          onPressed: shareBill,
          icon: const Icon(Icons.share_rounded),
          label: const Text("Share PDF"),
        ),
        CustomButton.icon(
          onPressed: printBill,
          icon: const Icon(Icons.print_rounded),
          label: const Text("Print"),
        ),
      ],
    );
  }
}
