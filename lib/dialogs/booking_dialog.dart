import '../widgets/shimmer_box.dart';
import '../widgets/date_time_field.dart';
import '../widgets/app_toast.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import '../widgets/busy_overlay.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../models/customer.dart';
import '../models/room.dart';
import '../services/hotel_photo_bytes.dart';
import '../services/hotel_photo_storage_service.dart';
import '../services/hotel_photo_upload_debug.dart';
import '../services/id_card_ocr.dart';
import '../stores/customer_store.dart';
import '../stores/hotel_settings_store.dart';
import '../stores/ota_store.dart';
import '../widgets/membership_expired_dialog.dart';

Future<bool?> showBookingDialog(
  BuildContext context,
  Room sourceRoom, {
  Future<void> Function()? prepareGuests,
  Future<void> Function(Room draft)? saveBooking,
}) {
  final originalRoom = sourceRoom.toJson();
  final room = Room.fromJson(originalRoom);
  bool saving = false;
  String? saveError;
  String saveStage = 'Saving guest ID photos…';
  final mobileController = TextEditingController();
  final nameController = TextEditingController();
  final idController = TextEditingController();
  final addressController = TextEditingController();

  final rentController = TextEditingController(
    text: room.normalRent > 0 ? room.normalRent.toString() : '',
  );

  final daysController = TextEditingController(text: '1');

  final advanceController = TextEditingController(text: "0");

  final mobileFocus = FocusNode();
  final nameFocus = FocusNode();
  final idFocus = FocusNode();
  final addressFocus = FocusNode();

  final frontPhotoFocus = FocusNode();
  final backPhotoFocus = FocusNode();

  final rentFocus = FocusNode();
  final daysFocus = FocusNode();
  final advanceFocus = FocusNode();
  final paymentFocus = FocusNode();
  final confirmFocus = FocusNode();

  final ImagePicker imagePicker = ImagePicker();

  DateTime dateOnly(DateTime date) {
    return DateTime(date.year, date.month, date.day);
  }

  bool isToday(DateTime date) {
    return dateOnly(date) == dateOnly(DateTime.now());
  }

  DateTime selectedBookingDate = dateOnly(DateTime.now());
  // Future bookings are a mobile-number enquiry only: no guest lookup, no ID.
  bool futureMode() =>
      dateOnly(selectedBookingDate).isAfter(dateOnly(DateTime.now()));
  // Guest already checked in on an earlier day: the stay (and its bill)
  // starts from that date and check-in time.
  bool pastCheckIn() =>
      dateOnly(selectedBookingDate).isBefore(dateOnly(DateTime.now()));
  // The future guest has arrived (booking date is today or past): prefill the
  // reserved number and terms, and book it like any of today's bookings.
  final bool futureArrived =
      room.futureBooking &&
      room.futureBookingDate != null &&
      !dateOnly(room.futureBookingDate!).isAfter(dateOnly(DateTime.now()));
  bool arrivalLookupStarted = false;
  // Defaults follow the hotel's check-in / check-out times from Settings.
  TimeOfDay fromTime = TimeOfDay(
    hour: HotelSettingsStore.checkInMinutes ~/ 60,
    minute: HotelSettingsStore.checkInMinutes % 60,
  );
  bool customTimes = false;
  TimeOfDay toTime = TimeOfDay(
    hour: HotelSettingsStore.checkOutMinutes ~/ 60,
    minute: HotelSettingsStore.checkOutMinutes % 60,
  );

  String paymentMode = "Cash";
  if (futureArrived) {
    mobileController.text = room.futureMobile;
    if (room.futureBookingRate > 0) {
      rentController.text = room.futureBookingRate.toString();
    }
    if (room.futureDays > 0) daysController.text = room.futureDays.toString();
    advanceController.text = room.futureAdvance.toString();
    if (room.futurePaymentMode.isNotEmpty) {
      paymentMode = room.futurePaymentMode;
    }
  }

  // Booking source: null = direct, else the OTA the booking came from.
  // For an OTA, "Advance" is what the guest paid the OTA; the OTA pays the
  // hotel (advance − commission) later. Commission is on the full stay rent.
  String? otaSource;
  OtaBooking? otaBooking; // the saved OTA booking this stay is for
  final otaCommissionController = TextEditingController();
  final otaPayoutController = TextEditingController();
  bool otaCommissionTyped = false;
  bool otaPayoutTyped = false;
  // Rent, days and advance before an OTA booking was picked: its fallback
  // rent, and restored when the OTA booking is removed.
  (String, String, String)? beforeOta;
  int otaInt(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;
  void recalcOta() {
    if (otaSource == null) return;
    final paid = otaInt(advanceController);
    if (!otaCommissionTyped && !otaPayoutTyped) {
      final commission = OtaStore.usualCommission(
        otaSource,
        otaInt(rentController) * otaInt(daysController),
      );
      otaCommissionController.text = commission == 0 ? '' : '$commission';
    }
    if (otaPayoutTyped) {
      otaCommissionController.text =
          '${paid - otaInt(otaPayoutController)}';
    } else {
      otaPayoutController.text = '${paid - otaInt(otaCommissionController)}';
    }
  }

  String idFrontPhoto = "";
  String idBackPhoto = "";

  final List<Map<String, dynamic>> extraGuestControllers = [];

  String lastLookedUpMobile = "";
  // Photos filled from a saved guest (not picked by the user), so a later
  // lookup of another number can replace them.
  String lookupFrontPhoto = "";
  String lookupBackPhoto = "";
  bool loadingSavedPhotos = false;
  // The form's latest setState/context. A saved-photo lookup finishes
  // seconds later and must update the form as it is then, not as it was
  // when the lookup started.
  StateSetter? refreshForm;
  BuildContext? formContext;
  bool formClosed = false;
  if (OtaStore.platforms.isEmpty) {
    OtaStore.load().then((_) {
      if (!formClosed) refreshForm?.call(() {});
    });
  }
  int savedLookupGeneration = 0;
  // Saved-guest lookups finish after a network call. They change the form
  // state and bump this, which rebuilds the form whatever context it has now,
  // so a finished lookup always replaces the loader.
  final ValueNotifier<int> lookupTick = ValueNotifier<int>(0);
  void updateLookup(VoidCallback change) {
    change();
    if (!formClosed) lookupTick.value++;
  }

  String formatDate(DateTime date) {
    String day = date.day.toString().padLeft(2, "0");
    String month = date.month.toString().padLeft(2, "0");

    return "$day-$month-${date.year}";
  }

  String formatTimeOfDay(TimeOfDay time) {
    int hour = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final String minute = time.minute.toString().padLeft(2, "0");
    final String period = time.period == DayPeriod.am ? "AM" : "PM";
    return "$hour:$minute $period";
  }

  DateTime atTime(DateTime day, TimeOfDay time) {
    return DateTime(day.year, day.month, day.day, time.hour, time.minute);
  }

  DateTime selectedFromDateTime() {
    return atTime(selectedBookingDate, fromTime);
  }

  int stayDays() {
    final days = int.tryParse(daysController.text) ?? 1;
    return days > 0 ? days : 1;
  }

  DateTime selectedToDateTime(int days) {
    return atTime(selectedBookingDate.add(Duration(days: days)), toTime);
  }

  Uint8List? photoBytes(String photoData) => hotelPhotoBytes(photoData);

  // Start the photo server now so a saved guest's photos load fast later.
  HotelPhotoStorageService.instance.warmUpPhotoServer();

  return showCustomBottomSheet<bool>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext bookingContext) {
      return ValueListenableBuilder<int>(
        valueListenable: lookupTick,
        builder: (_, _, _) => StatefulBuilder(
          builder: (BuildContext dialogContext, StateSetter updateBookingForm) {
            refreshForm = updateBookingForm;
            formContext = dialogContext;
            Future<ImageSource?> choosePhotoSource() async {
              return showCustomBottomSheet<ImageSource>(
                context: dialogContext,
                builder: (BuildContext sheetContext) {
                  return SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          leading: const Icon(Icons.camera_alt_rounded),
                          title: const Text("Camera"),
                          onTap: () {
                            Navigator.pop(sheetContext, ImageSource.camera);
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.photo_library_rounded),
                          title: const Text("Gallery"),
                          onTap: () {
                            Navigator.pop(sheetContext, ImageSource.gallery);
                          },
                        ),
                      ],
                    ),
                  );
                },
              );
            }

            Future<XFile?> pickIdPhoto() async {
              final ImageSource? source = await choosePhotoSource();

              if (source == null) {
                return null;
              }

              await Future<void>.delayed(const Duration(milliseconds: 200));

              if (!dialogContext.mounted) {
                return null;
              }

              try {
                return await imagePicker.pickImage(
                  source: source,
                  imageQuality: 80,
                  maxWidth: 1600,
                  maxHeight: 1600,
                );
              } catch (error) {
                if (dialogContext.mounted) {
                  showAppToast(
                    dialogContext,
                    'Could not open camera or gallery. Check photo permissions and try again.',
                  );
                }
                debugPrint('[BOOKING] Photo picker failed: $error');
                return null;
              }
            }

            Future<Uint8List?> readIdPhoto(XFile image) async {
              try {
                final bytes = await image.readAsBytes();
                if (bytes.isEmpty) throw StateError('Empty image');
                return bytes;
              } catch (error) {
                if (dialogContext.mounted) {
                  showAppToast(
                    dialogContext,
                    'Could not read this photo. Select it again from camera or gallery.',
                  );
                }
                debugPrint('[BOOKING] Photo read failed: $error');
                return null;
              }
            }

            Future<void> fillFromIdPhoto({
              required String path,
              required Uint8List bytes,
              required TextEditingController nameField,
              required TextEditingController idField,
              required TextEditingController addressField,
            }) async {
              final IdCardScan scan = await withBusyOverlay(
                dialogContext,
                'Reading ID details…',
                () async {
                  IdCardScan result = path.isNotEmpty
                      ? await IdCardOcr.scanFile(path)
                      : const IdCardScan();
                  if (result.isEmpty) {
                    result = await IdCardOcr.scanBytes(bytes);
                  }
                  return result;
                },
              );

              if (!dialogContext.mounted || saving) {
                return;
              }

              if (scan.isEmpty) {
                showAppToast(
                  dialogContext,
                  'Photo selected. Could not auto-read the ID; enter the guest details manually.',
                  error: false,
                );
                return;
              }

              bool filled = false;

              updateBookingForm(() {
                if (IdCardOcr.shouldReplaceName(nameField.text, scan.name)) {
                  nameField.text = scan.name!;
                  filled = true;
                }
                if (IdCardOcr.shouldReplaceId(idField.text, scan.idNumber)) {
                  idField.text = scan.idNumber!;
                  filled = true;
                }
                if (IdCardOcr.shouldReplaceAddress(
                  addressField.text,
                  scan.address,
                )) {
                  addressField.text = scan.address!;
                  filled = true;
                }
              });

              if (filled && dialogContext.mounted) {
                showAppToast(
                  dialogContext,
                  'Guest details filled from ID photo.',
                  error: false,
                );
              }
            }

            Future<void> pickFrontPhoto() async {
              final XFile? image = await pickIdPhoto();

              if (image == null) {
                return;
              }

              final Uint8List? bytes = await readIdPhoto(image);
              if (bytes == null || !dialogContext.mounted || saving) return;

              updateBookingForm(() {
                idFrontPhoto = base64Encode(bytes);
              });

              await fillFromIdPhoto(
                path: image.path,
                bytes: bytes,
                nameField: nameController,
                idField: idController,
                addressField: addressController,
              );

              backPhotoFocus.requestFocus();
            }

            Future<void> pickBackPhoto() async {
              final XFile? image = await pickIdPhoto();

              if (image == null) {
                return;
              }

              final Uint8List? bytes = await readIdPhoto(image);
              if (bytes == null || !dialogContext.mounted || saving) return;

              updateBookingForm(() {
                idBackPhoto = base64Encode(bytes);
              });

              await fillFromIdPhoto(
                path: image.path,
                bytes: bytes,
                nameField: nameController,
                idField: idController,
                addressField: addressController,
              );

              nameFocus.requestFocus();
            }

            void searchCustomer() {
              final String mobile = CustomerStore.normalizedMobile(
                mobileController.text,
              );

              if (mobile.length < 10) {
                nameFocus.requestFocus();
                return;
              }
              if (futureMode()) {
                rentFocus.requestFocus();
                return;
              }

              final bool alreadyLookedUp = mobile == lastLookedUpMobile;
              final bool photosMissing =
                  idFrontPhoto.isEmpty || idBackPhoto.isEmpty;
              if (alreadyLookedUp && (loadingSavedPhotos || !photosMissing)) {
                rentFocus.requestFocus();
                return;
              }
              lastLookedUpMobile = mobile;

              final List<Customer> localMatches = CustomerStore.customers
                  .where(
                    (c) => CustomerStore.normalizedMobile(c.mobile) == mobile,
                  )
                  .toList();
              final Customer? oldCustomer = CustomerStore.findByMobile(mobile);

              updateBookingForm(() {
                // Photos auto-filled for a previous number belong to that guest.
                if (idFrontPhoto == lookupFrontPhoto) idFrontPhoto = "";
                if (idBackPhoto == lookupBackPhoto) idBackPhoto = "";
                lookupFrontPhoto = "";
                lookupBackPhoto = "";
                if (oldCustomer != null) {
                  nameController.text = oldCustomer.guestName;
                  idController.text = oldCustomer.idNumber;
                  addressController.text = oldCustomer.address;
                  // Photos already on this device show at once.
                  if (idFrontPhoto.isEmpty &&
                      photoBytes(oldCustomer.idFrontPhotoPath) != null) {
                    idFrontPhoto = lookupFrontPhoto =
                        oldCustomer.idFrontPhotoPath;
                  }
                  if (idBackPhoto.isEmpty &&
                      photoBytes(oldCustomer.idBackPhotoPath) != null) {
                    idBackPhoto = lookupBackPhoto = oldCustomer.idBackPhotoPath;
                  }
                }
                loadingSavedPhotos =
                    idFrontPhoto.isEmpty || idBackPhoto.isEmpty;
              });
              if (oldCustomer != null) rentFocus.requestFocus();

              // Old or new on this device: always check saved records (local and
              // cloud) for this number's details and ID photos.
              final int generation = ++savedLookupGeneration;
              // A first download can be slow (server cold start). Tell the user
              // it is still coming instead of giving up and dropping the photo.
              final Timer slowNotice = Timer(const Duration(seconds: 12), () {
                final BuildContext? ctx = formContext;
                if (ctx != null &&
                    ctx.mounted &&
                    !formClosed &&
                    generation == savedLookupGeneration &&
                    loadingSavedPhotos) {
                  showAppToast(
                    ctx,
                    'Saved ID photo is still loading, please wait…',
                    error: false,
                  );
                }
              });
              unawaited(() async {
                SavedGuestLookup found;
                try {
                  found = await HotelPhotoStorageService.instance
                      .lookupSavedGuest(mobile, localMatches: localMatches)
                      .timeout(const Duration(seconds: 40));
                } catch (error) {
                  debugPrint('[BOOKING] saved guest lookup failed: $error');
                  found = SavedGuestLookup(
                    guest: oldCustomer,
                    failure: error.toString(),
                  );
                }
                slowNotice.cancel();
                debugPrint(
                  '[BOOKING] lookup done mobile=$mobile gen=$generation/'
                  '$savedLookupGeneration front=${found.front.length} '
                  'back=${found.back.length} closed=$formClosed',
                );
                if (formClosed) return;
                // A newer lookup (number changed while loading) owns the form.
                if (generation != savedLookupGeneration) return;
                final Customer? saved = found.guest;
                updateLookup(() {
                  loadingSavedPhotos = false;
                  if (saved != null && oldCustomer == null) {
                    if (nameController.text.trim().isEmpty) {
                      nameController.text = saved.guestName;
                    }
                    if (idController.text.trim().isEmpty) {
                      idController.text = saved.idNumber;
                    }
                    if (addressController.text.trim().isEmpty) {
                      addressController.text = saved.address;
                    }
                  }
                  if (idFrontPhoto.isEmpty && found.front.isNotEmpty) {
                    idFrontPhoto = lookupFrontPhoto = found.front;
                  }
                  if (idBackPhoto.isEmpty && found.back.isNotEmpty) {
                    idBackPhoto = lookupBackPhoto = found.back;
                  }
                });
                final BuildContext? ctx = formContext;
                if (ctx == null || !ctx.mounted) return;
                if (found.failure != null &&
                    (idFrontPhoto.isEmpty || idBackPhoto.isEmpty)) {
                  showAppToast(
                    ctx,
                    'Saved ID photo could not load. Check internet and enter '
                    'the number again, or add the photo.',
                  );
                } else if (saved != null) {
                  showAppToast(
                    ctx,
                    'Saved guest details loaded.',
                    error: false,
                  );
                }
                if (saved != null) {
                  if (oldCustomer == null) rentFocus.requestFocus();
                } else {
                  frontPhotoFocus.requestFocus();
                }
              }());
            }

            void setBookingDate(DateTime date) {
              updateBookingForm(() => selectedBookingDate = dateOnly(date));
              if (!futureMode() &&
                  CustomerStore.normalizedMobile(
                        mobileController.text,
                      ).length ==
                      10) {
                searchCustomer();
              }
            }

            if (futureArrived && !arrivalLookupStarted) {
              arrivalLookupStarted = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!formClosed) searchCustomer();
              });
            }

            Future<void> selectBookingDate() async {
              final DateTime today = dateOnly(DateTime.now());
              final DateTime initialDate = selectedBookingDate;

              DateTime? pickedDate = await showCustomDateSheet(
                context: dialogContext,
                initialDate: initialDate,
                // Past dates are allowed for a guest who checked in earlier.
                firstDate: today.subtract(const Duration(days: 60)),
                lastDate: DateTime(DateTime.now().year + 3),
              );

              if (!dialogContext.mounted) return;
              if (pickedDate != null) setBookingDate(pickedDate);

              FocusScope.of(dialogContext).unfocus();
            }

            Future<void> selectCheckoutDate() async {
              final days = stayDays();
              final first = selectedBookingDate.add(const Duration(days: 1));
              final picked = await showCustomDateSheet(
                context: dialogContext,
                initialDate: selectedBookingDate.add(Duration(days: days)),
                firstDate: first,
                lastDate: selectedBookingDate.add(
                  Duration(days: days > 1095 ? days : 1095),
                ),
              );
              if (picked != null && dialogContext.mounted) {
                updateBookingForm(
                  () {
                    daysController.text = picked
                        .difference(selectedBookingDate)
                        .inDays
                        .toString();
                    recalcOta();
                  },
                );
              }
            }

            Future<void> pickTime(bool checkin) async {
              final picked = await showCustomTimeSheet(
                context: dialogContext,
                initialTime: checkin ? fromTime : toTime,
                title: checkin ? 'Check-in time' : 'Check-out time',
              );
              if (picked != null && dialogContext.mounted) {
                updateBookingForm(() {
                  if (checkin) {
                    fromTime = picked;
                  } else {
                    toTime = picked;
                  }
                });
              }
            }

            void bookingError(String message) {
              if (!dialogContext.mounted) return;
              updateBookingForm(() => saveError = message);
              showAppToast(dialogContext, message);
              debugPrint('[BOOKING] Save blocked: $message');
            }

            Future<void> confirmBooking() async {
              if (saving) return;
              hideAppToast();
              room.copyFrom(Room.fromJson(originalRoom));
              updateBookingForm(() => saveError = null);
              String mobile = mobileController.text.trim();

              String guestName = nameController.text.trim();

              String idNumber = idController.text.trim();

              String guestAddress = addressController.text.trim();

              int bookingRate = int.tryParse(rentController.text) ?? 0;

              int days = int.tryParse(daysController.text) ?? 0;

              int advance = int.tryParse(advanceController.text) ?? 0;
              final bool future = futureMode();
              String? invalid;
              if (CustomerStore.normalizedMobile(mobile).length != 10) {
                invalid = 'Enter a valid 10-digit guest mobile number.';
              } else if (future) {
                // Enquiry only: guest details and ID are taken on arrival.
              } else if (guestName.isEmpty) {
                invalid = 'Enter the guest name.';
              } else if (idNumber.isEmpty) {
                invalid = 'Enter the guest ID number.';
              } else if (bookingRate <= 0) {
                invalid = 'Enter a room rent greater than zero.';
              } else if (days <= 0) {
                invalid = 'Enter a valid number of days.';
              } else if (int.tryParse(advanceController.text.trim()) == null ||
                  advance < 0) {
                invalid = 'Enter a valid advance amount (zero or more).';
              } else if (future) {
                // No ID photos for a future booking.
              } else if (photoBytes(idFrontPhoto) == null ||
                  photoBytes(idBackPhoto) == null) {
                invalid = 'Select both front and back ID photos.';
              }
              if (invalid != null) {
                bookingError(invalid);
                return;
              }

              HotelPhotoUploadDebug.stage(
                '1 Booking/customer save triggered',
                <String, Object?>{
                  'roomNumber': room.roomNumber,
                  'futureBooking': futureMode(),
                },
              );
              HotelPhotoUploadDebug.stage(
                '2 Front photo exists locally',
                HotelPhotoUploadDebug.photoPresence(idFrontPhoto),
              );
              HotelPhotoUploadDebug.stage(
                '3 Back photo exists locally',
                HotelPhotoUploadDebug.photoPresence(idBackPhoto),
              );

              final List<Map<String, dynamic>> extraGuests = [];
              final seenMobiles = {CustomerStore.normalizedMobile(mobile)};

              for (final guest
                  in future
                      ? const <Map<String, dynamic>>[]
                      : extraGuestControllers) {
                final String guestMobile =
                    (guest["mobile"] as TextEditingController).text.trim();

                final String guestName =
                    (guest["name"] as TextEditingController).text.trim();

                final String guestIdNumber =
                    (guest["idNumber"] as TextEditingController).text.trim();

                final String guestAddress =
                    (guest["address"] as TextEditingController).text.trim();

                final String guestFrontPhoto = guest["frontPhoto"] as String;

                final String guestBackPhoto = guest["backPhoto"] as String;

                if ([
                  guestMobile,
                  guestName,
                  guestIdNumber,
                  guestAddress,
                  guestFrontPhoto,
                  guestBackPhoto,
                ].every((value) => value.isEmpty)) {
                  continue;
                }
                if (CustomerStore.normalizedMobile(guestMobile).length != 10 ||
                    guestName.isEmpty ||
                    guestIdNumber.isEmpty ||
                    photoBytes(guestFrontPhoto) == null ||
                    photoBytes(guestBackPhoto) == null) {
                  bookingError(
                    'Complete additional guest details and both ID photos, or remove the unused guest.',
                  );

                  return;
                }

                if (!seenMobiles.add(
                  CustomerStore.normalizedMobile(guestMobile),
                )) {
                  bookingError(
                    'Each guest must have a different mobile number.',
                  );
                  return;
                }
                extraGuests.add({
                  "mobile": guestMobile,
                  "name": guestName,
                  "idNumber": guestIdNumber,
                  "address": guestAddress,
                  "idFrontPhoto": guestFrontPhoto,
                  "idBackPhoto": guestBackPhoto,
                });
              }

              if (!futureMode()) {
                // The reserved guest has arrived: this stay replaces the future
                // booking instead of overlapping it.
                final bool reservedGuestArrived =
                    futureArrived &&
                    CustomerStore.normalizedMobile(mobile) ==
                        CustomerStore.normalizedMobile(room.futureMobile);
                if (reservedGuestArrived) {
                  // The next future booking (if any) moves up and is checked.
                  room.clearFutureBooking();
                }
                if (room.futureBooking && room.futureBookingDate != null) {
                  DateTime stayCheckoutDate = selectedToDateTime(days);

                  DateTime futureDate = room.futureBookingDate!;

                  if (stayCheckoutDate.isAfter(futureDate)) {
                    bookingError(
                      'This stay overlaps the existing future booking on ${formatDate(futureDate)}. Choose an earlier checkout.',
                    );

                    return;
                  }
                }

                room.mobile = mobile;
                room.guestName = guestName;
                room.idNumber = idNumber;
                room.guestAddress = guestAddress;
                room.bookingRate = bookingRate;
                // Every new stay gets its own start: the moment this booking is
                // confirmed. Never reuse a time left on the room from an
                // earlier stay or the default 12:00 PM check-in slot.
                // A back-dated stay starts at the chosen past date and
                // check-in time, so its bill includes those days.
                DateTime confirmedAt = DateTime.now();
                if (pastCheckIn()) {
                  final DateTime past = selectedFromDateTime();
                  if (past.isBefore(confirmedAt)) confirmedAt = past;
                }
                room.bookingDate = dateOnly(confirmedAt);
                room.bookingTime = confirmedAt;
                room.bookingEndTime = selectedToDateTime(days);
                room.checkoutTime = null;
                room.days = days;
                room.advance = advance;
                // Paid to the OTA: counted as "OYO / Online" in reports.
                room.paymentMode = otaSource != null
                    ? "OYO / Online"
                    : paymentMode;
                room.charges = [];
                room.partPayments = [];
                room.extraGuests = extraGuests;

                room.status = "BOOKED";
              } else {
                // A room can hold several future bookings, as long as their
                // dates don't overlap each other or the current stay.
                final DateTime start = selectedFromDateTime();
                final DateTime end = selectedToDateTime(days);
                if (room.status == 'BOOKED' &&
                    room.bookingEndTime != null &&
                    start.isBefore(room.bookingEndTime!)) {
                  bookingError(
                    'The current stay runs until ${formatDate(room.bookingEndTime!)}. Choose a later date.',
                  );
                  return;
                }
                for (final entry in room.allFutureBookings) {
                  final DateTime? otherStart = Room.futureEntryDate(
                    entry,
                    'date',
                  );
                  if (otherStart == null) continue;
                  final DateTime otherEnd =
                      Room.futureEntryDate(entry, 'end') ??
                      otherStart.add(
                        Duration(
                          days: Room.extraChargeInt(entry['days']) < 1
                              ? 1
                              : Room.extraChargeInt(entry['days']),
                        ),
                      );
                  if (start.isBefore(otherEnd) && otherStart.isBefore(end)) {
                    bookingError(
                      'This room already has a future booking on ${formatDate(otherStart)} for these dates. Choose other dates.',
                    );
                    return;
                  }
                }

                room.addFutureBooking({
                  'mobile': mobile,
                  'guestName': '',
                  'idNumber': '',
                  'address': '',
                  'rate': bookingRate,
                  'date': start.toIso8601String(),
                  'end': end.toIso8601String(),
                  'days': days,
                  'advance': advance,
                  'paymentMode': paymentMode,
                  'extraGuests': <Map<String, dynamic>>[],
                });
              }

              updateBookingForm(() {
                saving = true;
                saveStage = 'Saving guest ID photos…';
              });
              FocusScope.of(dialogContext).unfocus();
              try {
                if (!future) {
                  await CustomerStore.saveCustomer(
                    Customer(
                      mobile: mobile,
                      guestName: guestName,
                      address: guestAddress,
                      idType: "Aadhaar / Other ID",
                      idNumber: idNumber,
                      idFrontPhotoPath: idFrontPhoto,
                      idBackPhotoPath: idBackPhoto,
                    ),
                  );
                }

                for (final guest in extraGuests) {
                  final String extraMobile = guest["mobile"] as String;

                  await CustomerStore.saveCustomer(
                    Customer(
                      mobile: extraMobile,
                      guestName: guest["name"] as String,
                      address: guest["address"] as String? ?? "",
                      idType: "Aadhaar / Other ID",
                      idNumber: guest["idNumber"] as String,
                      idFrontPhotoPath: guest["idFrontPhoto"] as String,
                      idBackPhotoPath: guest["idBackPhoto"] as String,
                    ),
                  );
                }
                await prepareGuests?.call();
                if (!dialogContext.mounted) return;
                updateBookingForm(() => saveStage = 'Saving booking…');
                if (saveBooking != null) {
                  await saveBooking(room);
                } else {
                  sourceRoom.copyFrom(room);
                }
                // OTA stay: update the chosen OTA booking with the room,
                // amounts and dates, so OTA reports show what the OTA owes.
                final picked = otaBooking;
                if (!future && picked != null) {
                  try {
                    final paid = advance;
                    picked
                      ..guestName = guestName
                      ..checkIn = dateOnly(room.bookingTime ?? DateTime.now())
                      ..days = days
                      ..rooms = '${room.roomNumber}'
                      ..guests = 1 + extraGuests.length
                      ..perDay = bookingRate
                      ..amount = bookingRate * days
                      ..advance = paid
                      ..commission = paid - otaInt(otaPayoutController)
                      ..fromRoom = true;
                    await OtaStore.saveBooking(picked);
                  } catch (_) {}
                }
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext, true);
                }
              } catch (error) {
                if (dialogContext.mounted) {
                  bookingError(
                    friendlySaveError(
                      error,
                      error is StateError
                          ? error.message.toString()
                          : 'Could not save booking. Check your connection and retry.',
                    ),
                  );
                  debugPrint('[BOOKING] Save failed: $error');
                }
              } finally {
                if (dialogContext.mounted) {
                  updateBookingForm(() => saving = false);
                }
              }
            }

            Widget photoButton({
              required String title,
              required String photoData,
              required FocusNode focusNode,
              required Future<void> Function() onPressed,
              bool loading = false,
            }) {
              Uint8List? bytes = photoBytes(photoData);

              return Expanded(
                child: Focus(
                  focusNode: focusNode,
                  onKeyEvent: (FocusNode node, KeyEvent event) {
                    if (event is KeyDownEvent &&
                        event.logicalKey == LogicalKeyboardKey.enter) {
                      onPressed();

                      return KeyEventResult.handled;
                    }

                    return KeyEventResult.ignored;
                  },
                  child: CustomButton.outline(
                    onPressed: onPressed,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.all(6),
                    ),
                    child: SizedBox(
                      height: 110,
                      width: double.infinity,
                      child: bytes == null && loading
                          ? const ShimmerBox(
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.badge_outlined,
                                      size: 26,
                                      color: CustomColors.muted,
                                    ),
                                    SizedBox(height: 6),
                                    Text(
                                      'Loading saved photo…',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: CustomColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : bytes == null
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.add_a_photo_outlined,
                                  size: 26,
                                ),
                                const SizedBox(height: 5),
                                Text(title, textAlign: TextAlign.center),
                                const SizedBox(height: 3),
                                const Text(
                                  "Camera or gallery",
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: CustomColors.muted,
                                  ),
                                ),
                              ],
                            )
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(bytes, fit: BoxFit.cover),
                                ),
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(4),
                                    color: CustomColors.text.withValues(
                                      alpha: .6,
                                    ),
                                    child: Text(
                                      title,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: CustomColors.surface,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              );
            }

            return PopScope(
              canPop: !saving,
              child: CustomDialog(
                canClose: !saving,
                notice: saveError == null
                    ? null
                    : Text(
                        saveError!,
                        style: const TextStyle(
                          fontSize: 13,
                          color: CustomColors.error,
                        ),
                      ),
                icon: const CustomIconBadge(Icons.add_home_outlined),
                title: CustomSheetTitle(
                  "Book room ${room.roomNumber}",
                  subtitle: isToday(selectedBookingDate)
                      ? 'Check-in today · ${room.roomType}'
                      : pastCheckIn()
                      ? 'Checked in on ${formatDate(selectedBookingDate)} · ${room.roomType}'
                      : 'Future booking · ${formatDate(selectedBookingDate)}',
                ),
                content: AbsorbPointer(
                  absorbing: saving,
                  child: SizedBox(
                    width: 520,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CustomSectionTitle(
                            'Guest details',
                            padding: EdgeInsets.fromLTRB(2, 0, 2, 12),
                          ),
                          CustomTextField(
                            controller: mobileController,
                            focusNode: mobileFocus,
                            autofocus: true,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            decoration: InputDecoration(
                              labelText: futureMode()
                                  ? "Mobile Number * (enquiry)"
                                  : "Mobile Number *",
                              prefixIcon: const Icon(Icons.phone_rounded),
                            ),
                            onChanged: (value) {
                              if (CustomerStore.normalizedMobile(
                                    value,
                                  ).length >=
                                  10) {
                                searchCustomer();
                              }
                            },
                            onSubmitted: (value) {
                              searchCustomer();
                            },
                          ),

                          if (futureMode())
                            const Padding(
                              padding: EdgeInsets.fromLTRB(2, 0, 2, 16),
                              child: Text(
                                'Future booking needs only the mobile number. '
                                'Guest details and ID are taken when the guest '
                                'arrives and the room is booked for that day.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: CustomColors.muted,
                                ),
                              ),
                            ),
                          if (!futureMode()) ...[
                            Row(
                              children: [
                                photoButton(
                                  title: "ID front photo",
                                  photoData: idFrontPhoto,
                                  focusNode: frontPhotoFocus,
                                  onPressed: pickFrontPhoto,
                                  loading: loadingSavedPhotos,
                                ),
                                const SizedBox(width: 10),
                                photoButton(
                                  title: "ID back photo",
                                  photoData: idBackPhoto,
                                  focusNode: backPhotoFocus,
                                  onPressed: pickBackPhoto,
                                  loading: loadingSavedPhotos,
                                ),
                              ],
                            ),

                            const SizedBox(height: 16),

                            CustomTextField(
                              controller: nameController,
                              focusNode: nameFocus,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: "Guest Name *",
                                prefixIcon: Icon(Icons.person_rounded),
                              ),
                              onSubmitted: (value) {
                                idFocus.requestFocus();
                              },
                            ),

                            CustomTextField(
                              controller: idController,
                              focusNode: idFocus,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: "Aadhaar / Other ID Number *",
                                prefixIcon: Icon(Icons.badge_rounded),
                              ),
                              onSubmitted: (value) {
                                addressFocus.requestFocus();
                              },
                            ),

                            CustomTextField(
                              controller: addressController,
                              focusNode: addressFocus,
                              minLines: 2,
                              maxLines: 3,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: "Address",
                                prefixIcon: Icon(Icons.home_outlined),
                              ),
                              onSubmitted: (value) {
                                rentFocus.requestFocus();
                              },
                            ),

                            const SizedBox(height: 16),

                            ...extraGuestControllers.asMap().entries.map((
                              entry,
                            ) {
                              final index = entry.key;
                              final guest = entry.value;

                              Future<void> searchExtraCustomer() async {
                                final TextEditingController mobileField =
                                    guest["mobile"] as TextEditingController;
                                final mobile = CustomerStore.normalizedMobile(
                                  mobileField.text,
                                );

                                if (mobile.length < 10) {
                                  (guest["nameFocus"] as FocusNode)
                                      .requestFocus();
                                  return;
                                }

                                final String last =
                                    guest["lookedUp"] as String? ?? "";
                                final bool photosMissing =
                                    (guest["frontPhoto"] as String).isEmpty ||
                                    (guest["backPhoto"] as String).isEmpty;
                                if (last == mobile &&
                                    (guest["loadingPhotos"] == true ||
                                        !photosMissing)) {
                                  (guest["idFocus"] as FocusNode)
                                      .requestFocus();
                                  return;
                                }
                                guest["lookedUp"] = mobile;

                                final List<Customer> localMatches =
                                    CustomerStore.customers
                                        .where(
                                          (c) =>
                                              CustomerStore.normalizedMobile(
                                                c.mobile,
                                              ) ==
                                              mobile,
                                        )
                                        .toList();
                                updateBookingForm(() {
                                  // Photos auto-filled for a previous number.
                                  if (guest["frontPhoto"] ==
                                      (guest["lookupFront"] ?? "")) {
                                    guest["frontPhoto"] = "";
                                  }
                                  if (guest["backPhoto"] ==
                                      (guest["lookupBack"] ?? "")) {
                                    guest["backPhoto"] = "";
                                  }
                                  guest["lookupFront"] = "";
                                  guest["lookupBack"] = "";
                                  guest["loadingPhotos"] = true;
                                });

                                final int generation =
                                    ((guest["lookupGeneration"] as int?) ?? 0) +
                                    1;
                                guest["lookupGeneration"] = generation;
                                SavedGuestLookup found;
                                try {
                                  found = await HotelPhotoStorageService
                                      .instance
                                      .lookupSavedGuest(
                                        mobile,
                                        localMatches: localMatches,
                                      )
                                      .timeout(const Duration(seconds: 40));
                                } catch (error) {
                                  debugPrint(
                                    '[BOOKING] extra guest lookup failed: $error',
                                  );
                                  found = SavedGuestLookup(
                                    guest: localMatches.isEmpty
                                        ? null
                                        : localMatches.first,
                                    failure: error.toString(),
                                  );
                                }
                                if (formClosed) return;
                                if (guest["lookupGeneration"] != generation) {
                                  return;
                                }
                                final Customer? saved = found.guest;
                                updateLookup(() {
                                  guest["loadingPhotos"] = false;
                                  if (saved != null) {
                                    (guest["name"] as TextEditingController)
                                            .text =
                                        saved.guestName;
                                    (guest["idNumber"] as TextEditingController)
                                            .text =
                                        saved.idNumber;
                                    (guest["address"] as TextEditingController)
                                            .text =
                                        saved.address;
                                  }
                                  if ((guest["frontPhoto"] as String).isEmpty &&
                                      found.front.isNotEmpty) {
                                    guest["frontPhoto"] = found.front;
                                    guest["lookupFront"] = found.front;
                                  }
                                  if ((guest["backPhoto"] as String).isEmpty &&
                                      found.back.isNotEmpty) {
                                    guest["backPhoto"] = found.back;
                                    guest["lookupBack"] = found.back;
                                  }
                                });

                                final BuildContext? ctx = formContext;
                                if (ctx == null || !ctx.mounted) return;
                                if (found.failure != null &&
                                    ((guest["frontPhoto"] as String).isEmpty ||
                                        (guest["backPhoto"] as String)
                                            .isEmpty)) {
                                  showAppToast(
                                    ctx,
                                    'Saved ID photo could not load. Check internet '
                                    'and enter the number again, or add the photo.',
                                  );
                                } else if (saved != null) {
                                  showAppToast(
                                    ctx,
                                    'Saved guest details loaded.',
                                    error: false,
                                  );
                                }
                                if (saved != null) {
                                  (guest["idFocus"] as FocusNode)
                                      .requestFocus();
                                } else {
                                  (guest["nameFocus"] as FocusNode)
                                      .requestFocus();
                                }
                              }

                              Future<void> pickExtraFrontPhoto() async {
                                final XFile? image = await pickIdPhoto();

                                if (image == null) {
                                  return;
                                }

                                final Uint8List? bytes = await readIdPhoto(
                                  image,
                                );
                                if (bytes == null ||
                                    !dialogContext.mounted ||
                                    saving) {
                                  return;
                                }

                                updateBookingForm(() {
                                  guest["frontPhoto"] = base64Encode(bytes);
                                });

                                await fillFromIdPhoto(
                                  path: image.path,
                                  bytes: bytes,
                                  nameField:
                                      guest["name"] as TextEditingController,
                                  idField:
                                      guest["idNumber"]
                                          as TextEditingController,
                                  addressField:
                                      guest["address"] as TextEditingController,
                                );

                                (guest["backFocus"] as FocusNode)
                                    .requestFocus();
                              }

                              Future<void> pickExtraBackPhoto() async {
                                final XFile? image = await pickIdPhoto();

                                if (image == null) {
                                  return;
                                }

                                final Uint8List? bytes = await readIdPhoto(
                                  image,
                                );
                                if (bytes == null ||
                                    !dialogContext.mounted ||
                                    saving) {
                                  return;
                                }

                                updateBookingForm(() {
                                  guest["backPhoto"] = base64Encode(bytes);
                                });

                                await fillFromIdPhoto(
                                  path: image.path,
                                  bytes: bytes,
                                  nameField:
                                      guest["name"] as TextEditingController,
                                  idField:
                                      guest["idNumber"]
                                          as TextEditingController,
                                  addressField:
                                      guest["address"] as TextEditingController,
                                );

                                if (index < extraGuestControllers.length - 1) {
                                  final nextGuest =
                                      extraGuestControllers[index + 1];

                                  (nextGuest["mobileFocus"] as FocusNode)
                                      .requestFocus();
                                } else {
                                  rentFocus.requestFocus();
                                }
                              }

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: CustomSurface(
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    6,
                                    14,
                                    4,
                                  ),
                                  child: Column(
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              "Guest ${index + 2}",
                                              style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: "Remove guest",
                                            color: CustomColors.error,
                                            onPressed: () {
                                              updateBookingForm(() {
                                                extraGuestControllers.removeAt(
                                                  index,
                                                );
                                              });
                                            },
                                            icon: const Icon(
                                              Icons.delete_outline_rounded,
                                            ),
                                          ),
                                        ],
                                      ),
                                      CustomTextField(
                                        controller: guest["mobile"],
                                        focusNode: guest["mobileFocus"],
                                        keyboardType: TextInputType.phone,
                                        textInputAction: TextInputAction.next,
                                        decoration: const InputDecoration(
                                          labelText: "Mobile Number",
                                          prefixIcon: Icon(Icons.phone_rounded),
                                        ),
                                        onChanged: (value) {
                                          if (CustomerStore.normalizedMobile(
                                                value,
                                              ).length >=
                                              10) {
                                            searchExtraCustomer();
                                          }
                                        },
                                        onSubmitted: (value) {
                                          searchExtraCustomer();
                                        },
                                      ),
                                      Row(
                                        children: [
                                          photoButton(
                                            title: "ID front photo",
                                            photoData:
                                                guest["frontPhoto"] as String,
                                            focusNode:
                                                guest["frontFocus"]
                                                    as FocusNode,
                                            onPressed: pickExtraFrontPhoto,
                                            loading:
                                                guest["loadingPhotos"] == true,
                                          ),
                                          const SizedBox(width: 10),
                                          photoButton(
                                            title: "ID back photo",
                                            photoData:
                                                guest["backPhoto"] as String,
                                            focusNode:
                                                guest["backFocus"] as FocusNode,
                                            onPressed: pickExtraBackPhoto,
                                            loading:
                                                guest["loadingPhotos"] == true,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 16),
                                      CustomTextField(
                                        controller: guest["name"],
                                        focusNode: guest["nameFocus"],
                                        textInputAction: TextInputAction.next,
                                        decoration: const InputDecoration(
                                          labelText: "Guest Name",
                                          prefixIcon: Icon(
                                            Icons.person_rounded,
                                          ),
                                        ),
                                        onSubmitted: (value) {
                                          (guest["idFocus"] as FocusNode)
                                              .requestFocus();
                                        },
                                      ),
                                      CustomTextField(
                                        controller: guest["idNumber"],
                                        focusNode: guest["idFocus"],
                                        textInputAction: TextInputAction.next,
                                        decoration: const InputDecoration(
                                          labelText:
                                              "Aadhaar / Other ID Number",
                                          prefixIcon: Icon(Icons.badge_rounded),
                                        ),
                                        onSubmitted: (value) {
                                          (guest["addressFocus"] as FocusNode)
                                              .requestFocus();
                                        },
                                      ),
                                      CustomTextField(
                                        controller: guest["address"],
                                        focusNode: guest["addressFocus"],
                                        minLines: 2,
                                        maxLines: 3,
                                        textInputAction: TextInputAction.next,
                                        decoration: const InputDecoration(
                                          labelText: "Address",
                                          prefixIcon: Icon(Icons.home_outlined),
                                        ),
                                        onSubmitted: (value) {
                                          (guest["frontFocus"] as FocusNode)
                                              .requestFocus();
                                        },
                                      ),
                                      const SizedBox(height: 10),
                                    ],
                                  ),
                                ),
                              );
                            }),

                            Align(
                              alignment: Alignment.centerRight,
                              child: CustomButton.outlineIcon(
                                onPressed: () {
                                  final mobileFocus = FocusNode();
                                  final nameFocus = FocusNode();
                                  final idFocus = FocusNode();
                                  final addressFocus = FocusNode();
                                  final frontFocus = FocusNode();
                                  final backFocus = FocusNode();

                                  updateBookingForm(() {
                                    extraGuestControllers.add({
                                      "mobile": TextEditingController(),
                                      "name": TextEditingController(),
                                      "idNumber": TextEditingController(),
                                      "address": TextEditingController(),
                                      "mobileFocus": mobileFocus,
                                      "nameFocus": nameFocus,
                                      "idFocus": idFocus,
                                      "addressFocus": addressFocus,
                                      "frontFocus": frontFocus,
                                      "backFocus": backFocus,
                                      "frontPhoto": "",
                                      "backPhoto": "",
                                    });
                                  });

                                  Future.delayed(
                                    const Duration(milliseconds: 100),
                                    () {
                                      mobileFocus.requestFocus();
                                    },
                                  );
                                },
                                icon: const Icon(
                                  Icons.person_add_rounded,
                                  size: 18,
                                ),
                                label: const Text("Add guest"),
                              ),
                            ),
                          ],

                          const CustomSectionTitle('Rent & payment'),

                          if (!futureMode() &&
                              OtaStore.bookings.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () async {
                                  final picked = await pickOtaBooking(
                                    dialogContext,
                                  );
                                  if (picked == null) return;
                                  updateBookingForm(() {
                                    beforeOta ??= (
                                      rentController.text,
                                      daysController.text,
                                      advanceController.text,
                                    );
                                    // The OTA booking's rent, else the room's
                                    // own rent (empty when it has none).
                                    rentController.text = picked.ratePerDay > 0
                                        ? '${picked.ratePerDay}'
                                        : beforeOta!.$1;
                                    otaBooking = picked;
                                    otaSource = picked.platform;
                                    if (nameController.text.trim().isEmpty) {
                                      nameController.text = picked.guestName;
                                    }
                                    daysController.text =
                                        '${picked.days < 1 ? 1 : picked.days}';
                                    advanceController.text =
                                        '${picked.otaAdvance}';
                                    otaCommissionController.text =
                                        picked.commission == 0
                                        ? ''
                                        : '${picked.commission}';
                                    otaPayoutController.text =
                                        '${picked.payout}';
                                    // Same as the usual %: keep it automatic
                                    // when rent or days change.
                                    otaCommissionTyped =
                                        picked.commission != 0 &&
                                        picked.commission !=
                                            OtaStore.usualCommission(
                                              picked.platform,
                                              picked.amount,
                                            );
                                    otaPayoutTyped = false;
                                    if (picked.commission == 0) recalcOta();
                                  });
                                },
                                child: InputDecorator(
                                  decoration: InputDecoration(
                                    labelText: 'OTA booking (optional)',
                                    prefixIcon: const Icon(
                                      Icons.travel_explore_rounded,
                                    ),
                                    suffixIcon: otaBooking == null
                                        ? const Icon(Icons.arrow_drop_down_rounded)
                                        : IconButton(
                                            tooltip: 'Remove — direct booking',
                                            icon: const Icon(Icons.close_rounded),
                                            onPressed: () => updateBookingForm(() {
                                              otaBooking = null;
                                              otaSource = null;
                                              final before = beforeOta;
                                              if (before != null) {
                                                rentController.text = before.$1;
                                                daysController.text = before.$2;
                                                advanceController.text =
                                                    before.$3;
                                                beforeOta = null;
                                              }
                                            }),
                                          ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Text(
                                    otaBooking == null
                                        ? 'Direct booking — tap to pick an OTA booking'
                                        : '${otaBooking!.platform} · '
                                              '${otaBooking!.guestName.isEmpty ? 'Guest' : otaBooking!.guestName}'
                                              '${otaBooking!.bookingRef.isEmpty ? '' : ' · ${otaBooking!.bookingRef}'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: otaBooking == null
                                          ? FontWeight.w400
                                          : FontWeight.w700,
                                      color: otaBooking == null
                                          ? CustomColors.muted
                                          : CustomColors.text,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],

                          CustomTextField(
                            controller: rentController,
                            focusNode: rentFocus,
                            onChanged: (_) => updateBookingForm(recalcOta),
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: "Room Rent Per Day *",
                              prefixIcon: Icon(Icons.currency_rupee_rounded),
                            ),
                            onSubmitted: (value) {
                              daysFocus.requestFocus();
                            },
                          ),

                          CustomTextField(
                            controller: daysController,
                            onChanged: (_) => updateBookingForm(recalcOta),
                            focusNode: daysFocus,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: "Number of Days *",
                              prefixIcon: Icon(Icons.nights_stay_rounded),
                            ),
                            onSubmitted: (value) {
                              advanceFocus.requestFocus();
                            },
                          ),

                          CustomTextField(
                            controller: advanceController,
                            focusNode: advanceFocus,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.next,
                            onChanged: (_) => updateBookingForm(recalcOta),
                            decoration: InputDecoration(
                              labelText: otaSource == null
                                  ? "Advance Payment"
                                  : "Guest paid to $otaSource (advance)",
                              prefixIcon: const Icon(Icons.payments_rounded),
                            ),
                            onSubmitted: (value) {
                              paymentFocus.requestFocus();
                            },
                          ),

                          if (otaSource != null && !futureMode()) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: CustomTextField(
                                    controller: otaCommissionController,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    onChanged: (_) => updateBookingForm(() {
                                      otaCommissionTyped = true;
                                      otaPayoutTyped = false;
                                      recalcOta();
                                    }),
                                    decoration: InputDecoration(
                                      labelText: '$otaSource commission ₹',
                                      prefixIcon: const Icon(
                                        Icons.percent_rounded,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: CustomTextField(
                                    controller: otaPayoutController,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                        RegExp(r'[0-9-]'),
                                      ),
                                    ],
                                    onChanged: (_) => updateBookingForm(() {
                                      otaPayoutTyped = true;
                                      recalcOta();
                                    }),
                                    decoration: InputDecoration(
                                      labelText: '$otaSource will pay us ₹',
                                      prefixIcon: const Icon(
                                        Icons.account_balance_wallet_rounded,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Builder(
                              builder: (_) {
                                final rent = int.tryParse(
                                      rentController.text.trim(),
                                    ) ??
                                    0;
                                final atHotel =
                                    rent * stayDays() -
                                    otaInt(advanceController);
                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: CustomColors.availableTint
                                        .withValues(alpha: .45),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    'Total: ₹$rent × ${stayDays()} days = ₹${rent * stayDays()}\n'
                                    'Advance paid to $otaSource: - ₹${otaInt(advanceController)}\n'
                                    'Guest pays at hotel: ₹${atHotel < 0 ? 0 : atHotel}\n'
                                    '$otaSource commission: ₹${otaInt(otaCommissionController)}\n'
                                    '${otaInt(otaPayoutController) < 0 ? 'We pay $otaSource' : '$otaSource will pay us'}: '
                                    '₹${otaInt(otaPayoutController).abs()}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: CustomColors.available,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],

                          const SizedBox(height: 15),

                          if (otaSource == null || futureMode())
                          CustomDropdown<String>(
                            focusNode: paymentFocus,
                            initialValue: paymentMode,
                            decoration: const InputDecoration(
                              labelText: "Payment Mode",
                              prefixIcon: Icon(Icons.payment_rounded),
                              border: OutlineInputBorder(),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: "Cash",
                                child: Text("Cash"),
                              ),
                              DropdownMenuItem(
                                value: "UPI",
                                child: Text("UPI"),
                              ),
                              DropdownMenuItem(
                                value: "Card",
                                child: Text("Card"),
                              ),
                              DropdownMenuItem(
                                value: "Bank Transfer",
                                child: Text("Bank Transfer"),
                              ),
                              DropdownMenuItem(
                                value: "OYO / Online",
                                child: Text("OYO / Online booking"),
                              ),
                            ],
                            onChanged: (String? value) {
                              if (value != null) {
                                paymentMode = value;

                                Future.delayed(
                                  const Duration(milliseconds: 100),
                                  () {
                                    confirmFocus.requestFocus();
                                  },
                                );
                              }
                            },
                          ),
                          const SizedBox(height: 24),

                          const CustomSectionTitle(
                            'Stay dates & times',
                            padding: EdgeInsets.fromLTRB(2, 0, 2, 12),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Wrap(
                              spacing: 8,
                              children: [
                                ActionChip(
                                  label: const Text('Yesterday'),
                                  onPressed: () => setBookingDate(
                                    DateTime.now().subtract(
                                      const Duration(days: 1),
                                    ),
                                  ),
                                ),
                                ActionChip(
                                  label: const Text('Today'),
                                  onPressed: () =>
                                      setBookingDate(DateTime.now()),
                                ),
                                ActionChip(
                                  label: const Text('Tomorrow'),
                                  onPressed: () => setBookingDate(
                                    DateTime.now().add(const Duration(days: 1)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          DateTimeField(
                            label: 'Check-in date',
                            value: formatDate(selectedBookingDate),
                            icon: Icons.calendar_month_rounded,
                            onTap: selectBookingDate,
                          ),
                          DateTimeField(
                            label: 'Check-out date',
                            value: formatDate(
                              selectedBookingDate.add(
                                Duration(days: stayDays()),
                              ),
                            ),
                            icon: Icons.event_available_rounded,
                            onTap: selectCheckoutDate,
                          ),
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Set custom times'),
                            subtitle: Text(
                              isToday(selectedBookingDate)
                                  ? 'Check-in starts when you confirm · default check-out ${formatTimeOfDay(toTime)}'
                                  : pastCheckIn()
                                  ? 'Past check-in at ${formatTimeOfDay(fromTime)} · bill counts from then'
                                  : 'Default: check-in ${formatTimeOfDay(fromTime)} · check-out ${formatTimeOfDay(toTime)}',
                            ),
                            value: customTimes,
                            onChanged: (value) => updateBookingForm(() {
                              customTimes = value;
                              if (!value) {
                                fromTime = TimeOfDay(
                                  hour: HotelSettingsStore.checkInMinutes ~/ 60,
                                  minute:
                                      HotelSettingsStore.checkInMinutes % 60,
                                );
                                toTime = TimeOfDay(
                                  hour:
                                      HotelSettingsStore.checkOutMinutes ~/ 60,
                                  minute:
                                      HotelSettingsStore.checkOutMinutes % 60,
                                );
                              }
                            }),
                          ),
                          if (customTimes) ...[
                            if (!isToday(selectedBookingDate))
                              DateTimeField(
                                label: 'Check-in time',
                                value: formatTimeOfDay(fromTime),
                                icon: Icons.login_rounded,
                                onTap: () => pickTime(true),
                              ),
                            DateTimeField(
                              label: 'Check-out time',
                              value: formatTimeOfDay(toTime),
                              icon: Icons.logout_rounded,
                              onTap: () => pickTime(false),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                actions: [
                  CustomButton.text(
                    onPressed: saving
                        ? null
                        : () {
                            Navigator.pop(dialogContext, false);
                          },
                    child: const Text("Cancel"),
                  ),
                  CustomButton(
                    focusNode: confirmFocus,
                    onPressed: saving ? null : confirmBooking,
                    child: Text(
                      saving
                          ? saveStage
                          : futureMode()
                          ? 'Confirm future booking'
                          : 'Confirm booking',
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    },
  ).whenComplete(() => formClosed = true);
}


/// List of saved OTA bookings (from OTA bookings screen) to pick for a stay.
/// Today's and upcoming check-ins first.
Future<OtaBooking?> pickOtaBooking(BuildContext context) {
  final today = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );
  final list = OtaStore.bookings.where((b) {
    final out = b.checkOut;
    return !DateTime(out.year, out.month, out.day).isBefore(today);
  }).toList()
    ..sort((a, b) {
      final da = (a.checkIn.difference(today).inDays).abs();
      final db = (b.checkIn.difference(today).inDays).abs();
      return da.compareTo(db);
    });
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  String d(DateTime x) => '${x.day} ${months[x.month - 1]}';
  return showCustomBottomSheet<OtaBooking>(
    context: context,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * .7,
          maxWidth: 520,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(
                'Pick OTA booking',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                'Bookings added in OTA bookings. Today and upcoming first.',
                style: TextStyle(fontSize: 12.5, color: CustomColors.muted),
              ),
            ),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No current or upcoming OTA booking. Add it in OTA bookings first.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: CustomColors.muted),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final b = list[i];
                    final isToday = DateTime(
                          b.checkIn.year,
                          b.checkIn.month,
                          b.checkIn.day,
                        ) ==
                        today;
                    return Material(
                      color: isToday
                          ? CustomColors.availableTint.withValues(alpha: .45)
                          : CustomColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: CustomColors.border),
                      ),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        onTap: () => Navigator.pop(sheet, b),
                        leading: CircleAvatar(
                          backgroundColor: CustomColors.primary.withValues(
                            alpha: .1,
                          ),
                          child: Text(
                            b.platform.isEmpty
                                ? '?'
                                : b.platform.substring(0, 1).toUpperCase(),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: CustomColors.primary,
                            ),
                          ),
                        ),
                        title: Text(
                          '${b.guestName.isEmpty ? 'Guest' : b.guestName} · ${b.platform}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${d(b.checkIn)} → ${d(b.checkOut)} · ${b.days}N'
                          '${b.amount > 0 ? ' · ₹${b.amount}' : ''}'
                          '${b.rooms.isEmpty ? '' : ' · Room ${b.rooms}'}'
                          '${isToday ? ' · Today' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
