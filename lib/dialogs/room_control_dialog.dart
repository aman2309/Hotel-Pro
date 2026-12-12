import '../widgets/live_stay_duration.dart';
import '../widgets/future_booking_badge.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_dropdown.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';
import '../widgets/custom_text_field.dart';
import '../services/hotel_record_ids.dart';
import '../services/hotel_photo_bytes.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/room.dart';
import '../models/bill_record.dart';
import '../models/customer.dart';
import '../stores/bill_store.dart';
import '../stores/customer_store.dart';
import '../stores/hotel_settings_store.dart';
import 'bill_preview_dialog.dart';
import 'booking_slip_dialog.dart';
import 'booking_view_dialog.dart';

Future<String?> showRoomControlDialog(BuildContext context, Room room) {
  // Warm up guest ID photos so View booking / Booking slip show them at once.
  prefetchBookingPhotos([
    room.mobile,
    for (final guest in room.extraGuests) '${guest['mobile'] ?? ''}',
  ]);
  // Days billed so far, counted by the hotel's check-out time.
  int billDays() =>
      HotelSettingsStore.billableDays(room.bookingTime, end: room.checkoutTime);

  int roomBill() {
    return room.bookingRate * billDays();
  }

  int extraCharges() {
    int total = 0;

    for (final charge in room.charges) {
      total += Room.extraChargeInt(charge["amount"]);
    }

    return total;
  }

  int totalBill() {
    return roomBill() + extraCharges();
  }

  int gstAmount() {
    if (!room.applyGst) {
      return 0;
    }
    return HotelSettingsStore.taxOn(totalBill());
  }

  int grandTotal() {
    return totalBill() + gstAmount();
  }

  int paymentAmount(Map<String, dynamic> payment) {
    final dynamic amount = payment["amount"];

    if (amount is int) {
      return amount;
    }

    if (amount is num) {
      return amount.toInt();
    }

    return int.tryParse(amount?.toString() ?? "") ?? 0;
  }

  int totalPartPayments() {
    int total = 0;

    for (final payment in room.partPayments) {
      total += paymentAmount(payment);
    }

    return total;
  }

  int balance() {
    return grandTotal() - room.advance - totalPartPayments();
  }

  return showCustomBottomSheet<String>(
    context: context,
    builder: (BuildContext dialogContext) {
      return StatefulBuilder(
        builder: (BuildContext context, StateSetter updateDialog) {
          Future<void> addBilling() async {
            final Map<String, dynamic>? charge =
                await showCustomBottomSheet<Map<String, dynamic>>(
                  context: dialogContext,
                  useRootNavigator: true,
                  builder: (BuildContext billingContext) {
                    return const AddBillingDialog();
                  },
                );

            if (charge == null) {
              return;
            }

            room.charges.add(Map<String, dynamic>.from(charge));
            await Future<void>.delayed(const Duration(milliseconds: 50));
            if (dialogContext.mounted) {
              updateDialog(() {});
            }
          }

          // Set the booked stay length: more days, or fewer when the guest
          // leaves early. The bill itself follows the actual stay time.
          Future<void> addDays() async {
            final daysController = TextEditingController(
              text: room.days.toString(),
            );

            final bool? daysChanged = await showCustomBottomSheet<bool>(
              context: dialogContext,
              builder: (BuildContext daysContext) {
                void saveDays() {
                  final int newDays =
                      int.tryParse(daysController.text.trim()) ?? 0;

                  if (newDays <= 0) {
                    ScaffoldMessenger.of(daysContext).showSnackBar(
                      const SnackBar(
                        content: Text("Enter valid number of days"),
                      ),
                    );
                    return;
                  }

                  room.days = newDays;
                  final DateTime? start = room.bookingTime;
                  final DateTime? end = room.bookingEndTime;
                  if (start != null) {
                    room.bookingEndTime = DateTime(
                      start.year,
                      start.month,
                      start.day + newDays,
                      end?.hour ?? HotelSettingsStore.checkOutMinutes ~/ 60,
                      end?.minute ?? HotelSettingsStore.checkOutMinutes % 60,
                    );
                  }

                  Navigator.pop(daysContext, true);
                }

                return CustomDialog(
                  title: const Text("Change stay days"),
                  content: SizedBox(
                    width: 400,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Booked : ${room.days} days · "
                          "billed so far : ${billDays()} days",
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 15),
                        CustomTextField(
                          controller: daysController,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: "Total stay days",
                            prefixIcon: Icon(Icons.nights_stay_rounded),
                            border: OutlineInputBorder(),
                          ),
                          onSubmitted: (value) {
                            saveDays();
                          },
                        ),
                        const Text(
                          "Increase to extend, or lower it if the guest is "
                          "leaving early. The bill counts the actual stay.",
                          style: TextStyle(
                            fontSize: 12,
                            color: CustomColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    CustomButton.text(
                      onPressed: () {
                        Navigator.pop(daysContext, false);
                      },
                      child: const Text("Cancel"),
                    ),
                    CustomButton.icon(
                      onPressed: saveDays,
                      icon: const Icon(Icons.check_rounded),
                      label: const Text("Save days"),
                    ),
                  ],
                );
              },
            );

            if (daysChanged == true) {
              updateDialog(() {});
            }
          }

          // Correct the guest's name, mobile, ID number or address on a
          // booked room.
          Future<void> editGuest() async {
            final mobileController = TextEditingController(text: room.mobile);
            final nameController = TextEditingController(text: room.guestName);
            final idController = TextEditingController(text: room.idNumber);
            final addressController = TextEditingController(
              text: room.guestAddress,
            );
            String? error;
            final bool? saved = await showCustomBottomSheet<bool>(
              context: dialogContext,
              builder: (BuildContext editContext) => StatefulBuilder(
                builder: (context, setSheet) {
                  Future<void> save() async {
                    final String mobile = mobileController.text.trim();
                    final String name = nameController.text.trim();
                    if (CustomerStore.normalizedMobile(mobile).length != 10) {
                      setSheet(
                        () => error = 'Enter a valid 10-digit mobile number.',
                      );
                      return;
                    }
                    if (name.isEmpty) {
                      setSheet(() => error = 'Enter the guest name.');
                      return;
                    }
                    final String oldMobile = room.mobile;
                    final Customer? oldGuest = CustomerStore.findByMobile(
                      oldMobile,
                    );
                    final bool sameNumber =
                        CustomerStore.normalizedMobile(mobile) ==
                        CustomerStore.normalizedMobile(oldMobile);
                    String photo(String? raw) =>
                        !sameNumber && hotelPhotoBytes(raw ?? '') != null
                        ? raw!
                        : '';
                    room.mobile = mobile;
                    room.guestName = name;
                    room.idNumber = idController.text.trim();
                    room.guestAddress = addressController.text.trim();
                    try {
                      await CustomerStore.saveCustomer(
                        Customer(
                          mobile: mobile,
                          guestName: name,
                          address: room.guestAddress,
                          idType: oldGuest?.idType ?? "Aadhaar / Other ID",
                          idNumber: room.idNumber,
                          idFrontPhotoPath: photo(oldGuest?.idFrontPhotoPath),
                          idBackPhotoPath: photo(oldGuest?.idBackPhotoPath),
                        ),
                      );
                    } catch (e) {
                      debugPrint('[ROOM] guest record update failed: $e');
                    }
                    if (editContext.mounted) Navigator.pop(editContext, true);
                  }

                  Widget field(
                    TextEditingController controller,
                    String label,
                    IconData icon, {
                    TextInputType? keyboard,
                    int lines = 1,
                  }) => CustomTextField(
                    controller: controller,
                    keyboardType: keyboard,
                    maxLines: lines,
                    decoration: InputDecoration(
                      labelText: label,
                      prefixIcon: Icon(icon),
                    ),
                  );

                  return CustomDialog(
                    title: const Text("Edit guest details"),
                    notice: error == null
                        ? null
                        : Text(
                            error!,
                            style: const TextStyle(
                              fontSize: 13,
                              color: CustomColors.error,
                            ),
                          ),
                    content: SizedBox(
                      width: 420,
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            field(
                              mobileController,
                              "Mobile Number *",
                              Icons.phone_rounded,
                              keyboard: TextInputType.phone,
                            ),
                            field(
                              nameController,
                              "Guest Name *",
                              Icons.person_rounded,
                            ),
                            field(
                              idController,
                              "Aadhaar / Other ID Number",
                              Icons.badge_rounded,
                            ),
                            field(
                              addressController,
                              "Address",
                              Icons.home_outlined,
                              lines: 3,
                            ),
                          ],
                        ),
                      ),
                    ),
                    actions: [
                      CustomButton.text(
                        onPressed: () => Navigator.pop(editContext, false),
                        child: const Text("Cancel"),
                      ),
                      CustomButton.icon(
                        onPressed: save,
                        icon: const Icon(Icons.check_rounded),
                        label: const Text("Save"),
                      ),
                    ],
                  );
                },
              ),
            );
            if (saved == true) updateDialog(() {});
          }

          Future<void> addPartPayment() async {
            final amountController = TextEditingController();
            final amountFocus = FocusNode();
            final paymentModeFocus = FocusNode();
            final savePaymentFocus = FocusNode();

            String paymentMode = "Cash";

            final bool? paymentSaved = await showCustomBottomSheet<bool>(
              context: dialogContext,
              builder: (BuildContext paymentContext) {
                return StatefulBuilder(
                  builder:
                      (BuildContext context, StateSetter updatePaymentDialog) {
                        void savePayment() {
                          final int amount =
                              int.tryParse(amountController.text.trim()) ?? 0;

                          if (amount <= 0 || amount > balance()) {
                            ScaffoldMessenger.of(paymentContext).showSnackBar(
                              const SnackBar(
                                content: Text("Enter a valid payment amount"),
                              ),
                            );
                            return;
                          }

                          room.partPayments.add({
                            "paymentId": HotelRecordIds.create("pay"),
                            "amount": amount,
                            "paymentMode": paymentMode,
                            "dateTime": DateTime.now().toIso8601String(),
                          });

                          Navigator.pop(paymentContext, true);
                        }

                        return CustomDialog(
                          title: const Text("Part payment"),
                          content: SizedBox(
                            width: 400,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  "CURRENT BALANCE : ₹${balance()}",
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                CustomTextField(
                                  controller: amountController,
                                  focusNode: amountFocus,
                                  autofocus: true,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                    labelText: "Payment Amount",
                                    prefixIcon: Icon(
                                      Icons.currency_rupee_rounded,
                                    ),
                                  ),
                                  onSubmitted: (value) {
                                    paymentModeFocus.requestFocus();
                                  },
                                ),
                                const SizedBox(height: 15),
                                CustomDropdown<String>(
                                  initialValue: paymentMode,
                                  focusNode: paymentModeFocus,
                                  decoration: const InputDecoration(
                                    labelText: "Payment Mode",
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
                                      updatePaymentDialog(() {
                                        paymentMode = value;
                                      });

                                      savePaymentFocus.requestFocus();
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                          actions: [
                            CustomButton.text(
                              onPressed: () {
                                Navigator.pop(paymentContext, false);
                              },
                              child: const Text("Cancel"),
                            ),
                            CustomButton.icon(
                              focusNode: savePaymentFocus,
                              onPressed: savePayment,
                              icon: const Icon(Icons.save_rounded),
                              label: const Text("Save payment"),
                            ),
                          ],
                        );
                      },
                );
              },
            );

            amountFocus.dispose();
            paymentModeFocus.dispose();
            savePaymentFocus.dispose();

            if (paymentSaved == true) {
              updateDialog(() {});
            }
          }

          BillRecord draftBill() {
            final Customer? customer = CustomerStore.findByMobile(room.mobile);
            return BillRecord(
              billNumber: room.billNumber.isNotEmpty
                  ? room.billNumber
                  : BillStore.nextBillNumber(),
              customerId: customer?.customerId ?? "-",
              guestName: room.guestName,
              mobile: room.mobile,
              roomNumber: room.roomNumber,
              roomType: room.roomType,
              bookingDate: room.bookingDate,
              bookingTime: room.bookingTime,
              checkoutTime: null,
              roomRate: room.bookingRate,
              bookedDays: billDays(),
              roomBill: roomBill(),
              charges: List<Map<String, dynamic>>.from(room.charges),
              partPayments: List<Map<String, dynamic>>.from(room.partPayments),
              extraCharges: extraCharges(),
              totalBill: totalBill(),
              discount: 0,
              advance: room.advance,
              advancePaymentMode: room.paymentMode,
              balance: balance(),
              paymentMode: room.paymentMode,
              applyGst: room.applyGst,
              customerGstNumber: room.applyGst ? room.guestGstNumber : "",
            );
          }

          Future<void> printBillOptions() async {
            await showBillPreviewDialog(
              dialogContext,
              draftBill(),
              applyGst: room.applyGst,
            );
          }

          // Guest actually arrived earlier than the booking was entered:
          // move the stay's start back so the bill counts those days.
          Future<void> changeCheckIn() async {
            final DateTime now = DateTime.now();
            final DateTime current = room.bookingTime ?? now;
            final DateTime today = DateTime(now.year, now.month, now.day);
            final DateTime? day = await showCustomDateSheet(
              context: dialogContext,
              initialDate: DateTime(current.year, current.month, current.day),
              firstDate: today.subtract(const Duration(days: 60)),
              lastDate: today,
            );
            if (day == null || !dialogContext.mounted) return;
            final TimeOfDay? time = await showCustomTimeSheet(
              context: dialogContext,
              initialTime: TimeOfDay.fromDateTime(current),
              title: 'Check-in time',
            );
            if (time == null || !dialogContext.mounted) return;
            final DateTime start = DateTime(
              day.year,
              day.month,
              day.day,
              time.hour,
              time.minute,
            );
            if (start.isAfter(now)) {
              ScaffoldMessenger.of(dialogContext).showSnackBar(
                const SnackBar(
                  content: Text('Check-in cannot be in the future.'),
                ),
              );
              return;
            }
            // Keep the planned checkout the same number of days after start.
            final DateTime? end = room.bookingEndTime;
            if (end != null && room.days > 0) {
              room.bookingEndTime = DateTime(
                start.year,
                start.month,
                start.day + room.days,
                end.hour,
                end.minute,
              );
            }
            room.bookingTime = start;
            room.bookingDate = DateTime(start.year, start.month, start.day);
            updateDialog(() {});
          }

          void setGst(bool enabled) {
            room.applyGst = enabled;
            updateDialog(() {});
          }

          // Adding GST asks for the customer's GSTIN for the invoice. It is
          // optional: Skip adds GST without it.
          Future<void> addGst() async {
            final controller = TextEditingController(text: room.guestGstNumber);
            String? error;
            final String? gstin = await showCustomBottomSheet<String>(
              context: dialogContext,
              builder: (BuildContext gstContext) => StatefulBuilder(
                builder: (context, setSheet) {
                  void save() {
                    final value = controller.text.trim().toUpperCase();
                    if (value.isNotEmpty &&
                        !RegExp(r'^[0-9A-Z]{15}$').hasMatch(value)) {
                      setSheet(
                        () => error =
                            'GSTIN has 15 letters/numbers. '
                            'Check it or leave it empty.',
                      );
                      return;
                    }
                    Navigator.pop(gstContext, value);
                  }

                  return CustomDialog(
                    title: Text(
                      room.applyGst
                          ? "Customer GST number"
                          : "Add GST (${HotelSettingsStore.gstRateLabel()}%)",
                    ),
                    content: SizedBox(
                      width: 400,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CustomTextField(
                            controller: controller,
                            autofocus: true,
                            textCapitalization: TextCapitalization.characters,
                            textInputAction: TextInputAction.done,
                            decoration: InputDecoration(
                              labelText: "Customer GSTIN (optional)",
                              hintText: "e.g. 23ABCDE1234F1Z5",
                              prefixIcon: const Icon(
                                Icons.receipt_long_rounded,
                              ),
                              errorText: error,
                            ),
                            onSubmitted: (_) => save(),
                          ),
                          const Text(
                            "Printed on the bill for the customer's GST "
                            "claim. Leave empty if they don't have one.",
                            style: TextStyle(
                              fontSize: 12,
                              color: CustomColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    actions: [
                      CustomButton.text(
                        onPressed: () => Navigator.pop(gstContext, ''),
                        child: const Text("Skip"),
                      ),
                      CustomButton.icon(
                        onPressed: save,
                        icon: const Icon(Icons.check_rounded),
                        label: Text(room.applyGst ? "Save" : "Add GST"),
                      ),
                    ],
                  );
                },
              ),
            );
            if (gstin == null) return;
            room.guestGstNumber = gstin;
            setGst(true);
          }

          void viewBill() {
            showCustomBottomSheet(
              context: dialogContext,
              builder: (BuildContext billContext) {
                return StatefulBuilder(
                  builder: (BuildContext context, StateSetter setBill) {
                    return CustomDialog(
                      title: Text("Room ${room.roomNumber} Bill"),
                      content: SizedBox(
                        width: 430,
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text("Guest : ${room.guestName}"),
                              Text("Mobile : ${room.mobile}"),
                              const Divider(),
                              Text(
                                "Room Rent : "
                                "₹${room.bookingRate} × "
                                "${billDays()} Days",
                              ),
                              Text("Room Bill : ₹${roomBill()}"),
                              const Divider(),
                              const Text(
                                "Extra Charges",
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              if (room.charges.isEmpty)
                                const Text("No Extra Charges"),
                              ...room.charges.map<Widget>((charge) {
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(Room.extraChargeTitle(charge)),
                                  trailing: Text("₹${charge["amount"]}"),
                                );
                              }),
                              const Divider(),
                              Text(
                                "TOTAL BILL : ₹${totalBill()}",
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (room.applyGst) ...[
                                GestureDetector(
                                  onDoubleTap: () {
                                    setGst(false);
                                    setBill(() {});
                                  },
                                  child: Text(
                                    "GST ${HotelSettingsStore.gstRateLabel()}% : ₹${gstAmount()}",
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  "GRAND TOTAL : ₹${grandTotal()}",
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                              Text("ADVANCE : ₹${room.advance}"),
                              const Divider(),
                              const Text(
                                "Part payments",
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              if (room.partPayments.isEmpty)
                                const Text("No Part Payments"),
                              ...room.partPayments.map<Widget>((payment) {
                                final DateTime paymentDate = DateTime.parse(
                                  payment["dateTime"].toString(),
                                );

                                final String dateTime =
                                    "${paymentDate.day.toString().padLeft(2, "0")}-"
                                    "${paymentDate.month.toString().padLeft(2, "0")}-"
                                    "${paymentDate.year} "
                                    "${paymentDate.hour.toString().padLeft(2, "0")}:"
                                    "${paymentDate.minute.toString().padLeft(2, "0")}";

                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    "${payment["paymentMode"]} • $dateTime",
                                  ),
                                  trailing: Text("₹${payment["amount"]}"),
                                );
                              }),
                              Text(
                                "TOTAL PART PAYMENT : ₹${totalPartPayments()}",
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                "BALANCE : ₹${balance()}",
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      actions: [
                        CustomButton.text(
                          onPressed: () {
                            Navigator.pop(billContext);
                          },
                          child: const Text("Close"),
                        ),
                      ],
                    );
                  },
                );
              },
            );
          }

          return CustomDialog(
            title: Text("ROOM ${room.roomNumber}"),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "● BOOKED",
                      style: TextStyle(
                        color: CustomColors.error,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Divider(),
                    Text("Guest Name : ${room.guestName}"),
                    Text("Mobile : ${room.mobile}"),
                    Text("ID Number : ${room.idNumber}"),
                    if (room.guestAddress.isNotEmpty)
                      Text("Address : ${room.guestAddress}"),
                    Text("Room Type : ${room.roomType}"),
                    Text("Room Rent : ₹${room.bookingRate} / Day"),
                    if (room.bookingDate != null)
                      Text(
                        "Booking Date : "
                        "${room.bookingDate!.day.toString().padLeft(2, "0")}-"
                        "${room.bookingDate!.month.toString().padLeft(2, "0")}-"
                        "${room.bookingDate!.year}",
                      ),
                    Text(
                      "Stay : ${room.days} days booked · "
                      "${billDays()} days billed so far",
                    ),
                    LiveStayDuration(
                      start: room.bookingTime,
                      checkout: room.checkoutTime,
                      prefix: 'Elapsed: ',
                    ),
                    const Divider(),
                    Text(
                      "Current Bill : ₹${totalBill()}",
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (room.applyGst) ...[
                      GestureDetector(
                        onDoubleTap: () => setGst(false),
                        child: Text(
                          "GST ${HotelSettingsStore.gstRateLabel()}% : ₹${gstAmount()}",
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Text(
                        "Grand Total : ₹${grandTotal()}",
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                    Text("Advance : ₹${room.advance}"),
                    Text(
                      "Balance : ₹${balance()}",
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.icon(
                        onPressed: addDays,
                        icon: const Icon(Icons.more_time_rounded),
                        label: const Text("Change days"),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.outlineIcon(
                        onPressed: changeCheckIn,
                        icon: const Icon(Icons.history_rounded),
                        label: const Text("Change check-in date"),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.icon(
                        onPressed: addBilling,
                        icon: const Icon(Icons.add_card_rounded),
                        label: const Text("Add billing"),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.outlineIcon(
                        onPressed: viewBill,
                        icon: const Icon(Icons.receipt_long_rounded),
                        label: const Text("View bill"),
                      ),
                    ),
                    const SizedBox(height: 4),

                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.icon(
                        onPressed: addPartPayment,
                        icon: const Icon(Icons.payments_rounded),
                        label: const Text("Part payment"),
                      ),
                    ),

                    const SizedBox(height: 4),

                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.outlineIcon(
                        onPressed: () async {
                          await showBookingViewDialog(dialogContext, room);
                        },
                        icon: const Icon(Icons.visibility_rounded),
                        label: const Text("View booking"),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.outlineIcon(
                        onPressed: editGuest,
                        icon: const Icon(Icons.edit_note_rounded),
                        label: const Text("Edit guest details"),
                      ),
                    ),

                    if (room.futureBooking) ...[
                      const SizedBox(height: 12),
                      FutureBookingBadge(room),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: CustomButton.outlineIcon(
                          onPressed: () =>
                              Navigator.pop(dialogContext, 'CANCEL_FUTURE'),
                          icon: const Icon(Icons.event_busy_rounded),
                          label: const Text('Cancel future booking'),
                        ),
                      ),
                    ],

                    const SizedBox(height: 4),

                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.outlineIcon(
                        onPressed: () async {
                          await showBookingSlipDialog(dialogContext, room);
                        },
                        icon: const Icon(Icons.badge_outlined),
                        label: const Text("Booking slip"),
                      ),
                    ),

                    const SizedBox(height: 4),

                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.outlineIcon(
                        onPressed: () {
                          Navigator.pop(dialogContext, "CHANGE_ROOM");
                        },
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: const Text("Change room"),
                      ),
                    ),

                    const SizedBox(height: 4),

                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: addGst,
                      onDoubleTap: room.applyGst ? () => setGst(false) : null,
                      child: IgnorePointer(
                        child: SizedBox(
                          width: double.infinity,
                          child: CustomButton.outlineIcon(
                            onPressed: () {},
                            icon: const Icon(Icons.percent_rounded),
                            label: Text(
                              room.applyGst
                                  ? "GST ${HotelSettingsStore.gstRateLabel()}% ADDED"
                                        "${room.guestGstNumber.isEmpty ? '' : ' · ${room.guestGstNumber}'}"
                                  : "ADD GST (${HotelSettingsStore.gstRateLabel()}%)",
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 4),

                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.outlineIcon(
                        onPressed: printBillOptions,
                        icon: const Icon(Icons.print_rounded),
                        label: const Text("Print bill"),
                      ),
                    ),

                    const SizedBox(height: 4),

                    SizedBox(
                      width: double.infinity,
                      child: CustomButton.icon(
                        onPressed: () {
                          Navigator.pop(dialogContext, "CHECKOUT");
                        },
                        icon: const Icon(Icons.payment_rounded),
                        label: const Text("CHECKOUT & PAYMENT"),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              CustomButton.text(
                onPressed: () {
                  Navigator.pop(dialogContext, "CLOSE");
                },
                child: const Text("Close"),
              ),
            ],
          );
        },
      );
    },
  );
}

class AddBillingDialog extends StatefulWidget {
  const AddBillingDialog({super.key});

  @override
  State<AddBillingDialog> createState() => _AddBillingDialogState();
}

class _AddBillingDialogState extends State<AddBillingDialog> {
  String particular = "";
  String rateText = "";
  String quantityText = "1";

  int get rate => int.tryParse(rateText.trim()) ?? 0;
  int get quantity => int.tryParse(quantityText.trim()) ?? 0;
  int get amount => rate * quantity;

  void saveCharge() {
    if (particular.trim().isEmpty || rate <= 0 || quantity <= 0) {
      return;
    }

    Navigator.of(context).pop(<String, dynamic>{
      "chargeId": HotelRecordIds.create("chg"),
      "name": particular.trim(),
      "rate": rate,
      "quantity": quantity,
      "amount": amount,
    });
  }

  @override
  Widget build(BuildContext context) {
    return CustomDialog(
      title: const Text("Add Billing / Charge"),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomTextField(
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: "Particular",
                hintText: "Food / Spa / Laundry",
              ),
              onChanged: (value) {
                particular = value;
              },
            ),
            CustomTextField(
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: "Rate",
                prefixText: "₹ ",
              ),
              onChanged: (value) {
                setState(() {
                  rateText = value;
                });
              },
            ),
            CustomTextField(
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: "Quantity",
                hintText: "1",
              ),
              onChanged: (value) {
                setState(() {
                  quantityText = value.isEmpty ? "1" : value;
                });
              },
              onSubmitted: (value) {
                saveCharge();
              },
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                "Amount : ₹$amount",
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        CustomButton.text(
          onPressed: () {
            Navigator.of(context).pop();
          },
          child: const Text("Cancel"),
        ),
        CustomButton(onPressed: saveCharge, child: const Text("Add charge")),
      ],
    );
  }
}
