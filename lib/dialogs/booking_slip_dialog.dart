import 'dart:async';
import '../widgets/custom_bottom_sheet.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import '../widgets/app_toast.dart';
import '../services/hotel_photo_storage_service.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/customer.dart';
import '../models/room.dart';
import '../services/hotel_photo_bytes.dart';
import '../stores/customer_store.dart';
import '../stores/hotel_settings_store.dart';
import '../services/document_output.dart';
import '../services/pdf_text.dart';
import '../widgets/shimmer_box.dart';

Future<void> showBookingSlipDialog(BuildContext context, Room room) {
  return showCustomBottomSheet<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return BookingSlipDialog(room: room);
    },
  );
}

Future<void> showBookingSlipPrintView(
  BuildContext context,
  Room room, {
  bool? showFutureBooking,
}) {
  return showCustomBottomSheet<void>(
    context: context,
    builder: (_) =>
        BookingSlipDialog(room: room, showFutureBooking: showFutureBooking),
  );
}

bool _bookingDocumentBusy = false;

Future<void> runBookingDocumentAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  if (_bookingDocumentBusy) return;
  _bookingDocumentBusy = true;
  showAppToast(context, 'Preparing document…', error: false);
  try {
    await action();
  } catch (error, stack) {
    debugPrint('Booking document failed: $error\n$stack');
    if (context.mounted) {
      showAppToast(
        context,
        'Could not open or send the document. Check your connection and try again.',
      );
    }
  } finally {
    _bookingDocumentBusy = false;
  }
}

Future<void> printBookingSlip(Room room, {bool? showFutureBooking}) async {
  final bytes = await buildBookingSlipPdf(
    room,
    showFutureBooking: showFutureBooking,
  );
  await DocumentOutput.printPdf(bytes, name: 'Booking-Room-${room.roomNumber}');
}

Future<void> shareBookingSlip(Room room, {bool? showFutureBooking}) async {
  final bytes = await buildBookingSlipPdf(
    room,
    showFutureBooking: showFutureBooking,
  );
  await DocumentOutput.sharePdf(
    bytes,
    filename: 'Booking-Room-${room.roomNumber}.pdf',
  );
}

Uint8List? printableBookingPhoto(Uint8List? bytes) {
  if (bytes == null) return null;
  try {
    final image = img.decodeImage(bytes);
    if (image == null) return null;
    // Print size is a few cm; a smaller image keeps the PDF fast to send.
    final resized = image.width > 1400
        ? img.copyResize(image, width: 1400)
        : image;
    return Uint8List.fromList(img.encodeJpg(resized, quality: 85));
  } catch (_) {
    return null;
  }
}

Future<Uint8List> buildGuestPhotoPdf(String title, Uint8List bytes) async {
  final decoded = printableBookingPhoto(bytes);
  if (decoded == null) throw StateError('This photo could not be read.');
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (_) => pw.Column(
        children: [
          pw.Text(title),
          pw.SizedBox(height: 16),
          pw.Expanded(
            child: pw.Image(pw.MemoryImage(decoded), fit: pw.BoxFit.contain),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}

// Guest ID photos already loaded this session, keyed "mobile:front|back",
// so reopening a booking or its slip shows them at once.
final Map<String, Uint8List> _bookingPhotoCache = <String, Uint8List>{};
// One in-flight fetch per guest number: front and back come from one call.
final Map<String, Future<SavedGuestLookup>> _bookingPhotoLookups =
    <String, Future<SavedGuestLookup>>{};

String _photoKey(String mobile, bool front) =>
    '${CustomerStore.normalizedMobile(mobile)}:${front ? 'front' : 'back'}';

/// The photo bytes if they are already on this device, without waiting.
Uint8List? cachedBookingPhoto(String raw, String mobile, bool front) {
  final local = hotelPhotoBytes(raw);
  if (local != null) return local;
  final cached = _bookingPhotoCache[_photoKey(mobile, front)];
  if (cached != null) return cached;
  final guest = CustomerStore.findByMobile(mobile);
  if (guest == null) return null;
  return hotelPhotoBytes(
    front ? guest.idFrontPhotoPath : guest.idBackPhotoPath,
  );
}

/// A future booking is an enquiry: show ID photos only for a guest already
/// saved with photos, so a new number never waits on a photo lookup.
bool guestHasSavedPhotos(String mobile) {
  final guest = CustomerStore.findByMobile(mobile);
  return guest != null &&
      (guest.idFrontPhotoPath.trim().isNotEmpty ||
          guest.idBackPhotoPath.trim().isNotEmpty);
}

/// Start loading both ID photos of these guests now (e.g. when a booking
/// opens), so they are ready by the time their boxes are drawn.
void prefetchBookingPhotos(Iterable<String> mobiles) {
  for (final mobile in mobiles) {
    if (CustomerStore.normalizedMobile(mobile).length != 10) continue;
    if (cachedBookingPhoto('', mobile, true) != null &&
        cachedBookingPhoto('', mobile, false) != null) {
      continue;
    }
    resolveBookingPhoto('', mobile, true).ignore();
  }
}

Future<Uint8List?> resolveBookingPhoto(
  String raw,
  String mobile,
  bool front,
) async {
  final ready = cachedBookingPhoto(raw, mobile, front);
  if (ready != null) return ready;
  final ten = CustomerStore.normalizedMobile(mobile);
  if (ten.length != 10) return null;
  final service = HotelPhotoStorageService.instance;

  // Fast path: one server call returns both sides; shared by every box.
  final lookup = _bookingPhotoLookups[ten] ??= service
      .lookupSavedGuest(
        ten,
        localMatches: CustomerStore.customers
            .where((c) => CustomerStore.normalizedMobile(c.mobile) == ten)
            .toList(),
      )
      .timeout(const Duration(seconds: 40))
      .whenComplete(() => _bookingPhotoLookups.remove(ten));
  try {
    final found = await lookup;
    for (final side in [true, false]) {
      final bytes = hotelPhotoBytes(side ? found.front : found.back);
      if (bytes != null) _bookingPhotoCache[_photoKey(ten, side)] = bytes;
    }
    bookingPhotoTick.value++;
  } catch (error) {
    debugPrint('[PHOTO_LOAD] booking photo lookup failed: $error');
  }
  final fromLookup = _bookingPhotoCache[_photoKey(ten, front)];
  if (fromLookup != null) return fromLookup;

  // Fallback: the guest record's own stored photo.
  final guest = CustomerStore.findByMobile(ten);
  if (guest == null) return null;
  final bytes = await service.readGuestPhoto(guest, front: front);
  if (bytes != null) {
    _bookingPhotoCache[_photoKey(ten, front)] = bytes;
    bookingPhotoTick.value++;
  }
  return bytes;
}

/// Bumped whenever a guest ID photo lands in the cache, so every open photo
/// box (view booking, slip) redraws with it at once.
final ValueNotifier<int> bookingPhotoTick = ValueNotifier<int>(0);

/// Photo box content: the image, a shimmer while loading, or a short note.
Widget bookingPhotoView(
  String raw,
  String mobile,
  bool front, {
  double borderRadius = 8,
}) => _BookingPhotoView(
  key: ValueKey('$mobile:$front:${raw.hashCode}'),
  raw: raw,
  mobile: mobile,
  front: front,
  borderRadius: borderRadius,
);

class _BookingPhotoView extends StatefulWidget {
  const _BookingPhotoView({
    super.key,
    required this.raw,
    required this.mobile,
    required this.front,
    required this.borderRadius,
  });
  final String raw, mobile;
  final bool front;
  final double borderRadius;

  @override
  State<_BookingPhotoView> createState() => _BookingPhotoViewState();
}

class _BookingPhotoViewState extends State<_BookingPhotoView> {
  Uint8List? _bytes;
  bool _done = false;
  bool _failed = false;
  Timer? _poll;
  int _pollTicks = 0;

  @override
  void initState() {
    super.initState();
    bookingPhotoTick.addListener(_checkCache);
    _bytes = cachedBookingPhoto(widget.raw, widget.mobile, widget.front);
    if (_bytes != null) return;
    _load();
    // Bytes can also arrive from another path (cloud sync, another box):
    // keep checking the cache while this box is still empty.
    _poll = Timer.periodic(const Duration(milliseconds: 700), (_) {
      if (++_pollTicks > 90) _poll?.cancel();
      _checkCache();
    });
  }

  Future<void> _load() async {
    Uint8List? result;
    var failed = false;
    try {
      result = await resolveBookingPhoto(
        widget.raw,
        widget.mobile,
        widget.front,
      );
    } catch (error) {
      failed = true;
      debugPrint('[PHOTO_LOAD] booking photo box failed: $error');
    }
    if (!mounted) return;
    setState(() {
      _bytes ??= result;
      _done = true;
      _failed = failed && _bytes == null;
    });
    if (_bytes != null) _poll?.cancel();
  }

  void _checkCache() {
    if (!mounted || _bytes != null) return;
    final ready = cachedBookingPhoto(widget.raw, widget.mobile, widget.front);
    if (ready == null) return;
    _poll?.cancel();
    setState(() {
      _bytes = ready;
      _done = true;
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    bookingPhotoTick.removeListener(_checkCache);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, error, stack) =>
            const Center(child: Text('Photo could not be read')),
      );
    }
    if (!_done) return ShimmerBox(borderRadius: widget.borderRadius);
    return Center(
      child: Text(
        _failed ? 'Could not load photo' : 'Photo not available',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 11, color: CustomColors.muted),
      ),
    );
  }
}

class _SlipGuest {
  const _SlipGuest({
    required this.name,
    required this.mobile,
    required this.idNumber,
    required this.frontPhoto,
    required this.backPhoto,
    this.address = "",
  });

  final String name;
  final String mobile;
  final String idNumber;
  final String address;
  final String frontPhoto;
  final String backPhoto;
}

class _SlipBooking {
  const _SlipBooking({
    required this.title,
    required this.guestName,
    required this.mobile,
    required this.idNumber,
    required this.address,
    required this.roomLabel,
    required this.bookingDate,
    required this.bookingDay,
    required this.bookingTime,
    required this.stay,
    required this.frontPhoto,
    required this.backPhoto,
    required this.guests,
    this.withPhotos = true,
  });

  /// False for a future booking whose guest has no saved ID photos.
  final bool withPhotos;
  final String title;
  final String guestName;
  final String mobile;
  final String idNumber;
  final String address;
  final String roomLabel;
  final String bookingDate;
  final String bookingDay;
  final String bookingTime;
  final String stay;
  final String frontPhoto;
  final String backPhoto;
  final List<_SlipGuest> guests;
}

String _formatDate(DateTime? date) {
  if (date == null) return "-";
  final String day = date.day.toString().padLeft(2, "0");
  final String month = date.month.toString().padLeft(2, "0");
  return "$day-$month-${date.year}";
}

String _formatClock(DateTime? date) {
  if (date == null) return "-";
  int hour = date.hour;
  final String period = hour >= 12 ? "PM" : "AM";
  hour = hour % 12;
  if (hour == 0) hour = 12;
  final String minute = date.minute.toString().padLeft(2, "0");
  return "$hour:$minute $period";
}

String _timeRange(DateTime? from, DateTime? to) {
  final String start = _formatClock(from);
  final String end = _formatClock(to);
  if (end == "-") return start;
  return "$start to $end";
}

String _photo(String direct, String? fallback) {
  if (direct.trim().isNotEmpty) return direct;
  return fallback ?? "";
}

_SlipGuest _guestFromMap(Map<String, dynamic> guest) {
  final Customer? saved = CustomerStore.findByMobile(
    guest["mobile"]?.toString() ?? "",
  );
  return _SlipGuest(
    name: guest["name"]?.toString().trim().isNotEmpty == true
        ? guest["name"].toString().trim()
        : "-",
    mobile: guest["mobile"]?.toString().trim().isNotEmpty == true
        ? guest["mobile"].toString().trim()
        : "-",
    idNumber: guest["idNumber"]?.toString().trim().isNotEmpty == true
        ? guest["idNumber"].toString().trim()
        : "-",
    address: guest["address"]?.toString().trim() ?? "",
    frontPhoto: _photo(
      guest["idFrontPhoto"]?.toString() ?? "",
      saved?.idFrontPhotoPath,
    ),
    backPhoto: _photo(
      guest["idBackPhoto"]?.toString() ?? "",
      saved?.idBackPhotoPath,
    ),
  );
}

List<_SlipBooking> _slipBookings(Room room, {bool? showFutureBooking}) {
  final List<_SlipBooking> bookings = [];
  final bool hasCurrent =
      room.guestName.trim().isNotEmpty || room.mobile.trim().isNotEmpty;
  if (hasCurrent && showFutureBooking != true) {
    final Customer? customer = CustomerStore.findByMobile(room.mobile);
    bookings.add(
      _SlipBooking(
        title: "BOOKING",
        guestName: room.guestName.isEmpty ? "-" : room.guestName,
        mobile: room.mobile.isEmpty ? "-" : room.mobile,
        idNumber: room.idNumber.isEmpty ? "-" : room.idNumber,
        address: room.guestAddress.trim(),
        roomLabel: "${room.roomNumber}  •  ${room.roomType}",
        bookingDate: _formatDate(room.bookingDate),
        bookingDay: "${room.days}",
        bookingTime: _timeRange(room.bookingTime, room.bookingEndTime),
        stay: room.stayDurationLabel(),
        frontPhoto: customer?.idFrontPhotoPath ?? "",
        backPhoto: customer?.idBackPhotoPath ?? "",
        guests: room.extraGuests.map(_guestFromMap).toList(),
      ),
    );
  }
  // A booked room's slip is the current stay only; the future booking's
  // guest is printed only when that booking itself is asked for.
  if ((showFutureBooking == true ||
          (showFutureBooking == null && !hasCurrent)) &&
      room.futureBooking &&
      (room.futureGuestName.trim().isNotEmpty ||
          room.futureMobile.trim().isNotEmpty)) {
    final Customer? customer = CustomerStore.findByMobile(room.futureMobile);
    bookings.add(
      _SlipBooking(
        title: "BOOKING",
        guestName: room.futureGuestName.isEmpty ? "-" : room.futureGuestName,
        mobile: room.futureMobile.isEmpty ? "-" : room.futureMobile,
        idNumber: room.futureIdNumber.isEmpty ? "-" : room.futureIdNumber,
        address: room.futureGuestAddress.trim(),
        roomLabel: "${room.roomNumber}  •  ${room.roomType}",
        bookingDate: _formatDate(room.futureBookingDate),
        bookingDay: "${room.futureDays}",
        bookingTime: _timeRange(room.futureBookingDate, room.futureBookingEnd),
        stay: "-",
        frontPhoto: customer?.idFrontPhotoPath ?? "",
        backPhoto: customer?.idBackPhotoPath ?? "",
        guests: room.futureExtraGuests.map(_guestFromMap).toList(),
        withPhotos: guestHasSavedPhotos(room.futureMobile),
      ),
    );
  }
  for (var i = 0; i < bookings.length; i++) {
    bookings[i] = _SlipBooking(
      title: "BOOKING ${i + 1}",
      guestName: bookings[i].guestName,
      mobile: bookings[i].mobile,
      idNumber: bookings[i].idNumber,
      address: bookings[i].address,
      roomLabel: bookings[i].roomLabel,
      bookingDate: bookings[i].bookingDate,
      bookingDay: bookings[i].bookingDay,
      bookingTime: bookings[i].bookingTime,
      stay: bookings[i].stay,
      frontPhoto: bookings[i].frontPhoto,
      backPhoto: bookings[i].backPhoto,
      guests: bookings[i].guests,
      withPhotos: bookings[i].withPhotos,
    );
  }
  return bookings;
}

Future<Uint8List> buildBookingSlipPdf(
  Room room, {
  bool? showFutureBooking,
}) async {
  // Bundled Poppins (has ₹ and Hindi letters); Hindi is shaped by PdfText.
  final document = pw.Document(
    theme: await PdfText.theme(),
    title: 'Booking Room ${room.roomNumber}',
  );
  final selected = _slipBookings(room, showFutureBooking: showFutureBooking);
  final photos = <String, Uint8List?>{};
  final loads = <Future<void>>[];
  for (final booking in selected) {
    if (!booking.withPhotos) continue;
    for (final guest in [
      _SlipGuest(
        name: booking.guestName,
        mobile: booking.mobile,
        idNumber: booking.idNumber,
        frontPhoto: booking.frontPhoto,
        backPhoto: booking.backPhoto,
      ),
      ...booking.guests,
    ]) {
      for (final front in [true, false]) {
        final raw = front ? guest.frontPhoto : guest.backPhoto;
        final key = '${guest.mobile}:$front:${raw.hashCode}';
        loads.add(() async {
          try {
            photos[key] = printableBookingPhoto(
              await resolveBookingPhoto(raw, guest.mobile, front),
            );
          } catch (_) {
            // A missing upload should never block the rest of the slip.
            photos[key] = null;
          }
        }());
      }
    }
  }
  await Future.wait(loads);

  const double margin = 24;
  const double contentWidth = 595.28 - 2 * margin;
  // Two guests with both ID photos fit on one A4 page with the header.
  const double photoHeight = 150;
  const PdfColor rule = PdfColors.grey400;

  Future<pw.Widget> field(String title, String value, double width) async {
    return pw.SizedBox(
      width: width,
      child: pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 3),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              title.toUpperCase(),
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
            ),
            await PdfText.text(
              value.trim().isEmpty ? "-" : value.trim(),
              fontSize: 9.5,
              bold: true,
              maxWidth: width - 6,
            ),
          ],
        ),
      ),
    );
  }

  pw.Widget pdfPhoto(String title, String data, String mobile, bool front) {
    final decoded = photos['$mobile:$front:${data.hashCode}'];
    return pw.Expanded(
      child: pw.Container(
        height: photoHeight,
        padding: const pw.EdgeInsets.all(3),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: rule, width: 0.6),
        ),
        child: pw.Column(
          children: [
            pw.Text(
              title,
              style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 2),
            pw.Expanded(
              child: decoded == null
                  ? pw.Center(
                      child: pw.Text(
                        "No photo",
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey600,
                        ),
                      ),
                    )
                  : pw.Image(pw.MemoryImage(decoded), fit: pw.BoxFit.contain),
            ),
          ],
        ),
      ),
    );
  }

  pw.Widget photoRow(String front, String back, String mobile) => pw.Row(
    children: [
      pdfPhoto("ID FRONT", front, mobile, true),
      pw.SizedBox(width: 6),
      pdfPhoto("ID BACK", back, mobile, false),
    ],
  );

  /// One guest: a details line and both ID photos. Kept whole on a page.
  Future<pw.Widget> guestBlock(
    String heading,
    _SlipGuest guest, {
    List<pw.Widget> extra = const [],
    bool showPhotos = true,
  }) async {
    const double third = contentWidth / 3;
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 6),
      padding: const pw.EdgeInsets.all(6),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: rule, width: 0.6),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            heading,
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 3),
          pw.Wrap(
            children: [
              await field("Name", guest.name, third),
              await field("Mobile", guest.mobile, third - 12),
              await field("ID Number", guest.idNumber, third - 12),
              if (guest.address.isNotEmpty)
                await field("Address", guest.address, contentWidth - 12),
              ...extra,
            ],
          ),
          if (showPhotos) ...[
            pw.SizedBox(height: 3),
            photoRow(guest.frontPhoto, guest.backPhoto, guest.mobile),
          ],
        ],
      ),
    );
  }

  final String hotelAddress = HotelSettingsStore.hotelAddress.trim();
  final String hotelMobile = HotelSettingsStore.hotelMobile.trim();
  final List<pw.Widget> body = [
    pw.Center(
      child: await PdfText.text(
        HotelSettingsStore.hotelName.toUpperCase(),
        fontSize: 16,
        bold: true,
        maxWidth: contentWidth,
        align: pw.TextAlign.center,
      ),
    ),
    if (hotelAddress.isNotEmpty || hotelMobile.isNotEmpty)
      pw.Center(
        child: await PdfText.text(
          [
            if (hotelAddress.isNotEmpty) hotelAddress,
            if (hotelMobile.isNotEmpty) "Mobile: $hotelMobile",
          ].join("   |   "),
          fontSize: 8.5,
          maxWidth: contentWidth,
          align: pw.TextAlign.center,
        ),
      ),
    pw.SizedBox(height: 4),
    pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      color: PdfColors.grey200,
      child: pw.Center(
        child: pw.Text(
          "BOOKING SLIP",
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
        ),
      ),
    ),
  ];

  if (selected.isEmpty) {
    body.add(pw.Text("No booking"));
  }

  for (final _SlipBooking booking in selected) {
    const double quarter = contentWidth / 4;
    final int people = 1 + booking.guests.length;
    body.addAll([
      if (selected.length > 1)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6),
          child: pw.Text(
            booking.title,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ),
      pw.SizedBox(height: 4),
      pw.Wrap(
        children: [
          await field("Room", booking.roomLabel, quarter),
          await field("Booking Date", booking.bookingDate, quarter),
          await field("Time", booking.bookingTime, quarter),
          await field(
            "Days / Guests",
            "${booking.bookingDay} day${booking.bookingDay == "1" ? "" : "s"}"
                "  •  $people guest${people == 1 ? "" : "s"}",
            quarter,
          ),
          if (booking.stay.trim().isNotEmpty && booking.stay != "-")
            await field("Stay", booking.stay, quarter),
        ],
      ),
      await guestBlock(
        "GUEST 1 (PRIMARY)",
        _SlipGuest(
          name: booking.guestName,
          mobile: booking.mobile,
          idNumber: booking.idNumber,
          address: booking.address,
          frontPhoto: booking.frontPhoto,
          backPhoto: booking.backPhoto,
        ),
        showPhotos: booking.withPhotos,
      ),
      for (var i = 0; i < booking.guests.length; i++)
        await guestBlock(
          "GUEST ${i + 2}",
          booking.guests[i],
          showPhotos: booking.withPhotos,
        ),
    ]);
  }

  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(margin),
      footer: (pw.Context context) => context.pagesCount < 2
          ? pw.SizedBox()
          : pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                "Page ${context.pageNumber} of ${context.pagesCount}",
                style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey),
              ),
            ),
      build: (pw.Context context) => body,
    ),
  );
  return document.save();
}

class BookingSlipDialog extends StatelessWidget {
  const BookingSlipDialog({
    super.key,
    required this.room,
    this.showFutureBooking,
  });
  final bool? showFutureBooking;

  final Room room;

  Widget screenPhoto(String title, String data, String mobile, bool front) {
    return Expanded(
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Container(
            height: 140,
            width: double.infinity,
            alignment: Alignment.center,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              border: Border.all(color: CustomColors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: bookingPhotoView(data, mobile, front),
          ),
        ],
      ),
    );
  }

  Widget detail(String title, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  Widget _bookingBlock(_SlipBooking booking) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Text(
          booking.title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        detail("ID / Guest", booking.guestName),
        detail("Mobile", booking.mobile),
        detail("ID Number", booking.idNumber),
        if (booking.address.isNotEmpty) detail("Address", booking.address),
        detail("Room", booking.roomLabel),
        detail("Booking Date", booking.bookingDate),
        detail("Booking Day", booking.bookingDay),
        detail("Booking Time", booking.bookingTime),
        detail("Stay", booking.stay),
        if (booking.withPhotos) ...[
          const SizedBox(height: 8),
          const Text(
            "Aadhaar photos",
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              screenPhoto(
                "AADHAAR FRONT",
                booking.frontPhoto,
                booking.mobile,
                true,
              ),
              const SizedBox(width: 10),
              screenPhoto(
                "AADHAAR BACK",
                booking.backPhoto,
                booking.mobile,
                false,
              ),
            ],
          ),
        ],
        for (var i = 0; i < booking.guests.length; i++) ...[
          const SizedBox(height: 12),
          Text(
            "GUEST ${i + 2}",
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          detail("Name", booking.guests[i].name),
          detail("Mobile", booking.guests[i].mobile),
          detail("ID Number", booking.guests[i].idNumber),
          if (booking.withPhotos) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                screenPhoto(
                  "FRONT",
                  booking.guests[i].frontPhoto,
                  booking.guests[i].mobile,
                  true,
                ),
                const SizedBox(width: 10),
                screenPhoto(
                  "BACK",
                  booking.guests[i].backPhoto,
                  booking.guests[i].mobile,
                  false,
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<_SlipBooking> bookings = _slipBookings(
      room,
      showFutureBooking: showFutureBooking,
    );
    return CustomDialog(
      title: Text("Room ${room.roomNumber} Booking Slip"),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                HotelSettingsStore.hotelName.toUpperCase(),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (HotelSettingsStore.hotelAddress.trim().isNotEmpty)
                Text(HotelSettingsStore.hotelAddress),
              const SizedBox(height: 8),
              Text(
                bookings.length > 1
                    ? "${bookings.length} bookings on this slip. Amount is not shown."
                    : "ID, booking day and time. Amount is not shown.",
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (bookings.isEmpty) const Text("No booking"),
              ...bookings.map(_bookingBlock),
            ],
          ),
        ),
      ),
      actions: [
        CustomButton.text(
          onPressed: () => Navigator.pop(context),
          child: const Text("Close"),
        ),
        CustomButton.outlineIcon(
          onPressed: () => runBookingDocumentAction(
            context,
            () => shareBookingSlip(room, showFutureBooking: showFutureBooking),
          ),
          icon: const Icon(Icons.share_rounded),
          label: const Text("Send PDF"),
        ),
        CustomButton.icon(
          onPressed: () => runBookingDocumentAction(
            context,
            () => printBookingSlip(room, showFutureBooking: showFutureBooking),
          ),
          icon: const Icon(Icons.print_rounded),
          label: const Text("Print"),
        ),
      ],
    );
  }
}
