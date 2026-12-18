import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/room.dart';
import '../stores/menu_store.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';
import '../widgets/custom_text_field.dart';

/// Restaurant: search the menu by code or name, pick food with quantities,
/// then choose a booked room — the food is added to that room's bill as
/// extra charges. The menu (categories and items) can be edited here.
Future<void> showRestaurantDialog(
  BuildContext context, {
  required List<Room> Function() bookedRooms,
  required Future<void> Function(Room room, List<Map<String, dynamic>> food)
  addToRoom,
}) async {
  await MenuStore.load();
  if (!context.mounted) return;
  final search = TextEditingController();
  final cart = <int, int>{}; // item code -> quantity
  String? categoryId = MenuStore.categories.isEmpty
      ? null
      : MenuStore.categories.first.id;
  var manage = false;

  await showCustomBottomSheet(
    context: context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheet) {
        void snack(String text) => ScaffoldMessenger.of(
          sheetContext,
        ).showSnackBar(SnackBar(content: Text(text)));

        MenuItem? byCode(int code) {
          for (final i in MenuStore.items) {
            if (i.code == code) return i;
          }
          return null;
        }

        cart.removeWhere((code, qty) => qty <= 0 || byCode(code) == null);
        var cartCount = 0;
        var cartTotal = 0;
        cart.forEach((code, qty) {
          cartCount += qty;
          cartTotal += byCode(code)!.price * qty;
        });
        if (categoryId != null &&
            !MenuStore.categories.any((c) => c.id == categoryId)) {
          categoryId = MenuStore.categories.isEmpty
              ? null
              : MenuStore.categories.first.id;
        }
        MenuCategory? category;
        for (final c in MenuStore.categories) {
          if (c.id == categoryId) category = c;
        }

        final query = search.text.trim();
        final list = query.isNotEmpty
            ? MenuStore.search(query)
            : (category == null
                  ? <MenuItem>[]
                  : MenuStore.itemsOf(category.id));

        // ---- Menu editing ----
        Future<void> editCategory([MenuCategory? existing]) async {
          final name = await _askText(
            sheetContext,
            title: existing == null ? 'New category' : 'Rename category',
            label: 'Category name',
            initial: existing?.name ?? '',
          );
          if (name == null || name.trim().isEmpty) return;
          if (existing == null) {
            final c = await MenuStore.addCategory(name);
            categoryId = c.id;
            snack('Category added. Item codes start at ${c.base + 1}.');
          } else {
            await MenuStore.renameCategory(existing, name);
          }
          setSheet(() {});
        }

        Future<void> deleteCategory(MenuCategory c) async {
          final count = MenuStore.itemsOf(c.id).length;
          final ok = await _confirm(
            sheetContext,
            'Delete "${c.name}"?',
            'This also deletes its $count item${count == 1 ? '' : 's'}.',
          );
          if (!ok) return;
          await MenuStore.deleteCategory(c);
          setSheet(() {});
        }

        Future<void> editItem({MenuItem? existing}) async {
          final target = existing == null
              ? category
              : MenuStore.categoryOf(existing);
          if (target == null) {
            snack('Add a category first.');
            return;
          }
          final result = await _askItem(sheetContext, existing);
          if (result == null) return;
          if (existing == null) {
            final item = await MenuStore.addItem(target, result.$1, result.$2);
            snack('${item.name} added with code ${item.code}.');
          } else {
            await MenuStore.updateItem(existing, result.$1, result.$2);
          }
          setSheet(() {});
        }

        Future<void> deleteItem(MenuItem item) async {
          final ok = await _confirm(
            sheetContext,
            'Delete ${item.name}?',
            'Code ${item.code} will be removed from the menu.',
          );
          if (!ok) return;
          await MenuStore.deleteItem(item);
          setSheet(() {});
        }

        // ---- Order to room ----
        Future<void> sendToRoom() async {
          final rooms = bookedRooms()
            ..sort((a, b) => a.roomNumber.compareTo(b.roomNumber));
          if (rooms.isEmpty) {
            snack('No booked room. Book a room first.');
            return;
          }
          final room = await showCustomBottomSheet<Room>(
            context: sheetContext,
            builder: (c) => CustomDialog(
              title: Text('Add ₹$cartTotal food to which room?'),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final r in rooms)
                      ListTile(
                        leading: CircleAvatar(
                          backgroundColor: CustomColors.bookedTint,
                          foregroundColor: CustomColors.booked,
                          child: Text(
                            '${r.roomNumber}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        title: Text('Room ${r.roomNumber}'),
                        subtitle: Text(
                          r.guestName.trim().isEmpty ? '-' : r.guestName,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.pop(c, r),
                      ),
                  ],
                ),
              ),
            ),
          );
          if (room == null) return;
          final now = DateTime.now().toIso8601String();
          final food = <Map<String, dynamic>>[
            for (final e in cart.entries)
              {
                'name': byCode(e.key)!.name,
                'rate': byCode(e.key)!.price,
                'quantity': e.value,
                'amount': byCode(e.key)!.price * e.value,
                'type': 'food',
                'code': e.key,
                'addedAt': now,
              },
          ];
          try {
            await addToRoom(room, food);
          } catch (e) {
            snack('Could not add food: $e');
            return;
          }
          setSheet(cart.clear);
          snack('₹$cartTotal food added to Room ${room.roomNumber} bill.');
        }

        Widget qtyControl(MenuItem item) {
          final qty = cart[item.code] ?? 0;
          if (qty == 0) {
            return CustomButton.outlineIcon(
              onPressed: () => setSheet(() => cart[item.code] = 1),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add'),
            );
          }
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Less',
                icon: const Icon(Icons.remove_circle_outline_rounded),
                onPressed: () => setSheet(() => cart[item.code] = qty - 1),
              ),
              Text(
                '$qty',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              IconButton(
                tooltip: 'More',
                icon: const Icon(Icons.add_circle_outline_rounded),
                onPressed: () => setSheet(() => cart[item.code] = qty + 1),
              ),
            ],
          );
        }

        Widget itemRow(MenuItem item) => Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
          decoration: BoxDecoration(
            color: CustomColors.surface,
            border: Border.all(color: CustomColors.border),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  color: CustomColors.neutralTint,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${item.code}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      query.isNotEmpty
                          ? '₹${item.price} · ${MenuStore.categoryOf(item)?.name ?? ''}'
                          : '₹${item.price}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: CustomColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (manage) ...[
                IconButton(
                  tooltip: 'Edit item',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => editItem(existing: item),
                ),
                IconButton(
                  tooltip: 'Delete item',
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: CustomColors.error,
                  ),
                  onPressed: () => deleteItem(item),
                ),
              ] else
                qtyControl(item),
            ],
          ),
        );

        return CustomDialog(
          title: Row(
            children: [
              const Expanded(child: Text('Restaurant')),
              CustomButton.text(
                onPressed: () => setSheet(() => manage = !manage),
                child: Text(manage ? 'Done' : 'Edit menu'),
              ),
            ],
          ),
          content: SizedBox(
            width: 640,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CustomTextField(
                  controller: search,
                  label: 'Search by code or name (e.g. 101, dosa)',
                  icon: Icons.search_rounded,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setSheet(() {}),
                ),
                if (query.isEmpty)
                  SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final c in MenuStore.categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onLongPress: manage
                                  ? () => editCategory(c)
                                  : null,
                              child: ChoiceChip(
                                label: Text('${c.name} · ${c.base + 1}'),
                                selected: c.id == categoryId,
                                onSelected: (_) =>
                                    setSheet(() => categoryId = c.id),
                              ),
                            ),
                          ),
                        if (manage)
                          ActionChip(
                            avatar: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Category'),
                            onPressed: () => editCategory(),
                          ),
                      ],
                    ),
                  ),
                if (manage && query.isEmpty && category != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        CustomButton.outlineIcon(
                          onPressed: () => editItem(),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text('Add item to ${category.name}'),
                        ),
                        CustomButton.text(
                          onPressed: () => editCategory(category),
                          child: const Text('Rename category'),
                        ),
                        CustomButton.text(
                          onPressed: () => deleteCategory(category!),
                          child: const Text(
                            'Delete category',
                            style: TextStyle(color: CustomColors.error),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      query.isNotEmpty
                          ? 'No item matches "$query".'
                          : MenuStore.categories.isEmpty
                          ? 'No menu yet. Tap Edit menu to add a category.'
                          : 'No items in this category yet.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: CustomColors.muted),
                    ),
                  ),
                for (final item in list) itemRow(item),
              ],
            ),
          ),
          actions: [
            if (!manage && cartCount > 0) ...[
              CustomButton.text(
                onPressed: () => setSheet(cart.clear),
                child: const Text('Clear'),
              ),
              CustomButton.icon(
                onPressed: sendToRoom,
                icon: const Icon(Icons.room_service_rounded),
                label: Text('Add $cartCount · ₹$cartTotal to room'),
              ),
            ],
          ],
        );
      },
    ),
  );
  search.dispose();
}

Future<bool> _confirm(BuildContext context, String title, String body) async {
  final ok = await showCustomBottomSheet<bool>(
    context: context,
    builder: (c) => CustomDialog(
      title: Text(title),
      content: Text(body),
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
  return ok == true;
}

Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  final result = await showCustomBottomSheet<String>(
    context: context,
    builder: (c) => CustomDialog(
      title: Text(title),
      content: SizedBox(
        width: 400,
        child: CustomTextField(
          controller: controller,
          label: label,
          icon: Icons.category_outlined,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
      ),
      actions: [
        CustomButton.text(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cancel'),
        ),
        CustomButton.icon(
          onPressed: () => Navigator.pop(c, controller.text),
          icon: const Icon(Icons.check_rounded),
          label: const Text('Save'),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}

/// Returns (name, price) or null when cancelled.
Future<(String, int)?> _askItem(BuildContext context, MenuItem? item) async {
  final name = TextEditingController(text: item?.name ?? '');
  final price = TextEditingController(
    text: item == null ? '' : '${item.price}',
  );
  String? error;
  final result = await showCustomBottomSheet<(String, int)>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (context, setSheet) {
        void save() {
          final n = name.text.trim();
          final p = int.tryParse(price.text.trim()) ?? -1;
          if (n.isEmpty || p < 0) {
            setSheet(() => error = 'Enter item name and price.');
            return;
          }
          Navigator.pop(c, (n, p));
        }

        return CustomDialog(
          title: Text(
            item == null ? 'New item' : 'Edit item · code ${item.code}',
          ),
          notice: error == null
              ? null
              : Text(error!, style: const TextStyle(color: CustomColors.error)),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CustomTextField(
                  controller: name,
                  label: 'Item name',
                  icon: Icons.restaurant_rounded,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                ),
                CustomTextField(
                  controller: price,
                  label: 'Price (₹)',
                  icon: Icons.currency_rupee_rounded,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => save(),
                ),
              ],
            ),
          ),
          actions: [
            CustomButton.text(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            CustomButton.icon(
              onPressed: save,
              icon: const Icon(Icons.check_rounded),
              label: const Text('Save'),
            ),
          ],
        );
      },
    ),
  );
  name.dispose();
  price.dispose();
  return result;
}
