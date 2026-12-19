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
  // Bill the booked days only. Late checkout never adds a day by itself;
  // the owner changes it with Change days.
  int billDays() => room.days < 1 ? 1 : room.days;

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
                          "Booked : ${room.days} days",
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
                          "leaving early. The bill uses these days.",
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

          String dmy(DateTime? d) => d == null
              ? '-'
              : '${d.day.toString().padLeft(2, "0")}-'
                    '${d.month.toString().padLeft(2, "0")}-${d.year}';

          Widget infoCell(String label, Widget value) => SizedBox(
            width: 200,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    label.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10,
                      letterSpacing: .8,
                      color: CustomColors.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: CustomColors.text,
                    ),
                    child: value,
                  ),
                ],
              ),
            ),
          );

          Widget billRow(
            String label,
            String value, {
            bool strong = false,
          }) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: strong ? 15 : 13,
                      fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                      color: strong ? CustomColors.text : CustomColors.muted,
                    ),
                  ),
                ),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: strong ? 15 : 13,
                    fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          );

          Widget tile(
            IconData icon,
            String label,
            VoidCallback onTap, {
            Color color = CustomColors.primary,
            Color tint = CustomColors.neutralTint,
            VoidCallback? onDoubleTap,
          }) => Material(
            color: CustomColors.surface,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              onDoubleTap: onDoubleTap,
              child: Container(
                height: 108,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: CustomColors.border),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: tint,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 24, color: color),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

          Widget section(String title, List<Widget> tiles) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
                child: Row(
                  children: [
                    const Expanded(child: Divider()),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        title.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 12,
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w800,
                          color: CustomColors.muted,
                        ),
                      ),
                    ),
                    const Expanded(child: Divider()),
                  ],
                ),
              ),
              LayoutBuilder(
                builder: (context, box) {
                  final int cols = box.maxWidth >= 420 ? 3 : 2;
                  final double w = (box.maxWidth - 10 * (cols - 1)) / cols;
                  return Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final t in tiles) SizedBox(width: w, child: t),
                    ],
                  );
                },
              ),
            ],
          );

          final String guest = room.guestName.trim().isEmpty
              ? 'Guest'
              : room.guestName.trim();
          final int paid = room.advance + totalPartPayments();

          return CustomDialog(
            title: Row(
              children: [
                Text("Room ${room.roomNumber}"),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: CustomColors.bookedTint,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    "Booked",
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: CustomColors.booked,
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Hero: guest + balance
                    Container(
                      padding: const EdgeInsets.fromLTRB(18, 16, 10, 18),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [CustomColors.splashStart, Color(0xFF2E3038)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundColor: const Color(0x26FFFFFF),
                                foregroundColor: CustomColors.onButton,
                                child: Text(
                                  guest[0].toUpperCase(),
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      guest,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: CustomColors.onButton,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      room.mobile,
                                      style: const TextStyle(
                                        color: Color(0xB3FFFFFF),
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit guest details',
                                onPressed: editGuest,
                                color: CustomColors.onButton,
                                icon: const Icon(Icons.edit_outlined),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'BALANCE TO COLLECT',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0x99FFFFFF),
                              fontSize: 11,
                              letterSpacing: 1.4,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${balance()}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: CustomColors.onButton,
                              fontSize: 38,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              for (final (label, value) in [
                                ('Rent', '₹${room.bookingRate}/day'),
                                ('Days', '${billDays()}'),
                                ('Total', '₹${grandTotal()}'),
                              ])
                                Expanded(
                                  child: Column(
                                    children: [
                                      Text(
                                        value,
                                        style: const TextStyle(
                                          color: CustomColors.onButton,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Text(
                                        label,
                                        style: const TextStyle(
                                          color: Color(0x99FFFFFF),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Stay details
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
                      decoration: BoxDecoration(
                        color: CustomColors.surface,
                        border: Border.all(color: CustomColors.border),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 12,
                        children: [
                          infoCell('Room type', Text(room.roomType)),
                          infoCell(
                            'Check-in',
                            Text(dmy(room.bookingTime ?? room.bookingDate)),
                          ),
                          infoCell(
                            'Elapsed',
                            LiveStayDuration(
                              start: room.bookingTime,
                              checkout: room.checkoutTime,
                            ),
                          ),
                          if (room.idNumber.isNotEmpty)
                            infoCell('ID number', Text(room.idNumber)),
                          if (room.guestAddress.isNotEmpty)
                            infoCell(
                              'Address',
                              Text(
                                room.guestAddress,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Bill card
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: CustomColors.neutralTint,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        children: [
                          billRow(
                            'Room (₹${room.bookingRate} × ${billDays()})',
                            '₹${roomBill()}',
                          ),
                          if (extraCharges() > 0)
                            billRow('Extra charges', '₹${extraCharges()}'),
                          if (room.applyGst)
                            GestureDetector(
                              onDoubleTap: () => setGst(false),
                              child: billRow(
                                'GST ${HotelSettingsStore.gstRateLabel()}%',
                                '₹${gstAmount()}',
                              ),
                            ),
                          billRow('Total', '₹${grandTotal()}', strong: true),
                          if (paid > 0)
                            billRow('Paid (advance + part)', '- ₹$paid'),
                        ],
                      ),
                    ),
                    if (room.futureBooking) ...[
                      const SizedBox(height: 12),
                      FutureBookingBadge(room),
                      const SizedBox(height: 8),
                      CustomButton.outlineIcon(
                        onPressed: () =>
                            Navigator.pop(dialogContext, 'CANCEL_FUTURE'),
                        icon: const Icon(Icons.event_busy_rounded),
                        label: const Text('Cancel future booking'),
                      ),
                    ],
                    section('Billing', [
                      tile(
                        Icons.add_card_rounded,
                        'Add billing',
                        addBilling,
                        color: CustomColors.available,
                        tint: CustomColors.availableTint,
                      ),
                      tile(
                        Icons.payments_rounded,
                        'Part payment',
                        addPartPayment,
                        color: CustomColors.available,
                        tint: CustomColors.availableTint,
                      ),
                      tile(
                        Icons.percent_rounded,
                        room.applyGst
                            ? 'GST ${HotelSettingsStore.gstRateLabel()}% added'
                                  '${room.guestGstNumber.isEmpty ? '' : '\n${room.guestGstNumber}'}'
                            : 'Add GST (${HotelSettingsStore.gstRateLabel()}%)',
                        addGst,
                        onDoubleTap: room.applyGst ? () => setGst(false) : null,
                        color: CustomColors.cleaning,
                        tint: CustomColors.cleaningTint,
                      ),
                      tile(Icons.receipt_long_rounded, 'View bill', viewBill),
                      tile(Icons.print_rounded, 'Print bill', printBillOptions),
                    ]),
                    section('Stay', [
                      tile(Icons.more_time_rounded, 'Change days', addDays),
                      tile(
                        Icons.history_rounded,
                        'Change check-in',
                        changeCheckIn,
                      ),
                      tile(
                        Icons.swap_horiz_rounded,
                        'Change room',
                        () => Navigator.pop(dialogContext, "CHANGE_ROOM"),
                      ),
                    ]),
                    section('Guest', [
                      tile(
                        Icons.visibility_rounded,
                        'View booking',
                        () => showBookingViewDialog(dialogContext, room),
                      ),
                      tile(Icons.edit_note_rounded, 'Edit guest', editGuest),
                      tile(
                        Icons.badge_outlined,
                        'Booking slip',
                        () => showBookingSlipDialog(dialogContext, room),
                      ),
                    ]),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 54,
                      child: CustomButton.icon(
                        onPressed: () {
                          Navigator.pop(dialogContext, "CHECKOUT");
                        },
                        icon: const Icon(Icons.payment_rounded),
                        label: Text("Checkout & collect ₹${balance()}"),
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
