import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/room.dart';
import '../stores/menu_store.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';
import '../widgets/custom_text_field.dart';

typedef AddFoodToRoom =
    Future<void> Function(Room room, List<Map<String, dynamic>> food);

/// Restaurant: full screen. Search the menu by code or name, pick food with
/// quantities, then choose a booked room — the food is added to that room's
/// bill. "Edit menu" manages categories and items.
Future<void> showRestaurantDialog(
  BuildContext context, {
  required List<Room> Function() bookedRooms,
  required AddFoodToRoom addToRoom,
}) async {
  await MenuStore.load();
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _RestaurantPage(bookedRooms: bookedRooms, addToRoom: addToRoom),
    ),
  );
}

class _RestaurantPage extends StatefulWidget {
  const _RestaurantPage({required this.bookedRooms, required this.addToRoom});
  final List<Room> Function() bookedRooms;
  final AddFoodToRoom addToRoom;

  @override
  State<_RestaurantPage> createState() => _RestaurantPageState();
}

class _RestaurantPageState extends State<_RestaurantPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final Map<int, int> _cart = {}; // item code -> quantity
  String? _categoryId;

  @override
  void initState() {
    super.initState();
    _categoryId = MenuStore.categories.isEmpty
        ? null
        : MenuStore.categories.first.id;
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  MenuItem? _item(int code) {
    for (final i in MenuStore.items) {
      if (i.code == code) return i;
    }
    return null;
  }

  int get _count => _cart.values.fold(0, (a, b) => a + b);
  int get _total {
    var t = 0;
    _cart.forEach((code, qty) => t += (_item(code)?.price ?? 0) * qty);
    return t;
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _setQty(int code, int qty) => setState(() {
    if (qty <= 0) {
      _cart.remove(code);
    } else {
      _cart[code] = qty;
    }
  });

  Future<void> _openMenuEditor() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const _MenuEditorPage()));
    if (!mounted) return;
    setState(() {
      _cart.removeWhere((code, _) => _item(code) == null);
      if (!MenuStore.categories.any((c) => c.id == _categoryId)) {
        _categoryId = MenuStore.categories.isEmpty
            ? null
            : MenuStore.categories.first.id;
      }
    });
  }

  Future<void> _reviewOrder() async {
    final placed = await showCustomBottomSheet<bool>(
      context: context,
      builder: (sheet) => StatefulBuilder(
        builder: (context, setSheet) {
          void change(int code, int qty) {
            _setQty(code, qty);
            setSheet(() {});
            if (_cart.isEmpty) Navigator.pop(sheet, false);
          }

          return CustomDialog(
            title: const Text('Your order'),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final e in _cart.entries)
                    if (_item(e.key) case final item?)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            _CodePill(item.code),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '₹${item.price} × ${e.value} = ₹${item.price * e.value}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: CustomColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _Stepper(
                              qty: e.value,
                              onChanged: (q) => change(item.code, q),
                            ),
                          ],
                        ),
                      ),
                  const Divider(height: 24),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Total',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        '₹$_total',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              CustomButton.text(
                onPressed: () => Navigator.pop(sheet, false),
                child: const Text('Add more'),
              ),
              CustomButton.icon(
                onPressed: () => Navigator.pop(sheet, true),
                icon: const Icon(Icons.meeting_room_rounded),
                label: const Text('Choose room'),
              ),
            ],
          );
        },
      ),
    );
    if (placed == true && mounted) await _chooseRoom();
  }

  /// Keyboard flow: search → Enter → quantity → Enter → room number → Enter.
  /// The item goes straight to that room's bill.
  Future<void> _quickOrder() async {
    final query = _search.text.trim();
    if (query.isEmpty) return;
    final matches = MenuStore.search(query);
    MenuItem? item;
    for (final m in matches) {
      if ('${m.code}' == query) item = m;
    }
    item ??= matches.isEmpty ? null : matches.first;
    if (item == null) {
      _snack('No item matches "$query".');
      _searchFocus.requestFocus();
      return;
    }
    await _orderItem(item);
  }

  /// One item: ask quantity, then room; add it to that room's bill.
  /// Used by Enter in search (web) and by tapping an item card (phone).
  Future<void> _orderItem(MenuItem item) async {
    final qty = await _askQuantity(item);
    if (qty == null || !mounted) {
      if (kIsWeb) _searchFocus.requestFocus();
      return;
    }
    final room = await _askRoomNumber(item.price * qty);
    if (room == null || !mounted) {
      if (kIsWeb) _searchFocus.requestFocus();
      return;
    }
    try {
      await widget.addToRoom(room, [
        _foodEntry(item, qty, DateTime.now().toIso8601String()),
      ]);
    } catch (e) {
      _snack('Could not add food: $e');
      return;
    }
    if (!mounted) return;
    _snack(
      '${item.name} × $qty (₹${item.price * qty}) added to Room ${room.roomNumber}.',
    );
    setState(_search.clear);
    if (kIsWeb) _searchFocus.requestFocus();
  }

  Map<String, dynamic> _foodEntry(MenuItem item, int qty, String at) => {
    'name': item.name,
    'rate': item.price,
    'quantity': qty,
    'amount': item.price * qty,
    'type': 'food',
    'code': item.code,
    'addedAt': at,
  };

  Future<int?> _askQuantity(MenuItem item) {
    final controller = TextEditingController(text: '1')
      ..selection = const TextSelection(baseOffset: 0, extentOffset: 1);
    return showCustomBottomSheet<int>(
      context: context,
      builder: (sheet) {
        void done() {
          final q = int.tryParse(controller.text.trim()) ?? 0;
          if (q > 0) Navigator.pop(sheet, q);
        }

        return CustomDialog(
          title: Text('${item.code} · ${item.name}'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '₹${item.price} each',
                  style: const TextStyle(color: CustomColors.muted),
                ),
                const SizedBox(height: 12),
                CustomTextField(
                  controller: controller,
                  autofocus: true,
                  label: 'Quantity — press Enter',
                  icon: Icons.numbers_rounded,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textInputAction: TextInputAction.next,
                  onSubmitted: (_) => done(),
                ),
              ],
            ),
          ),
          actions: [
            CustomButton.text(
              onPressed: () => Navigator.pop(sheet),
              child: const Text('Cancel'),
            ),
            CustomButton.icon(
              onPressed: done,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Next'),
            ),
          ],
        );
      },
    );
  }

  Future<Room?> _askRoomNumber(int amount) {
    final rooms = widget.bookedRooms()
      ..sort((a, b) => a.roomNumber.compareTo(b.roomNumber));
    if (rooms.isEmpty) {
      _snack('No room is booked right now.');
      return Future.value(null);
    }
    final controller = TextEditingController();
    String? error;
    return showCustomBottomSheet<Room>(
      context: context,
      builder: (sheet) => StatefulBuilder(
        builder: (context, setSheet) {
          void done() {
            final n = int.tryParse(controller.text.trim());
            for (final r in rooms) {
              if (r.roomNumber == n) {
                Navigator.pop(sheet, r);
                return;
              }
            }
            setSheet(
              () => error = controller.text.trim().isEmpty
                  ? 'Type a room number.'
                  : 'Room ${controller.text.trim()} is not booked.',
            );
          }

          return CustomDialog(
            title: Text('Add ₹$amount to which room?'),
            notice: error == null
                ? null
                : Text(
                    error!,
                    style: const TextStyle(color: CustomColors.error),
                  ),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CustomTextField(
                    controller: controller,
                    autofocus: true,
                    label: 'Room number — press Enter',
                    icon: Icons.meeting_room_rounded,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => done(),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final r in rooms)
                        ActionChip(
                          backgroundColor: CustomColors.bookedTint,
                          side: BorderSide.none,
                          label: Text(
                            '${r.roomNumber} · '
                            '${r.guestName.trim().isEmpty ? '-' : r.guestName}',
                            style: const TextStyle(
                              color: CustomColors.booked,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () => Navigator.pop(sheet, r),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              CustomButton.text(
                onPressed: () => Navigator.pop(sheet),
                child: const Text('Cancel'),
              ),
              CustomButton.icon(
                onPressed: done,
                icon: const Icon(Icons.check_rounded),
                label: const Text('Add to room'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _chooseRoom() async {
    final rooms = widget.bookedRooms()
      ..sort((a, b) => a.roomNumber.compareTo(b.roomNumber));
    if (rooms.isEmpty) {
      _snack('No room is booked right now.');
      return;
    }
    final total = _total;
    final room = await showCustomBottomSheet<Room>(
      context: context,
      builder: (sheet) => CustomDialog(
        title: Text('Add ₹$total to which room?'),
        content: SizedBox(
          width: 520,
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final r in rooms)
                SizedBox(
                  width: 150,
                  child: Material(
                    color: CustomColors.bookedTint,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => Navigator.pop(sheet, r),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Room ${r.roomNumber}',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: CustomColors.booked,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              r.guestName.trim().isEmpty ? '-' : r.guestName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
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
      ),
    );
    if (room == null || !mounted) return;
    final now = DateTime.now().toIso8601String();
    final food = <Map<String, dynamic>>[
      for (final e in _cart.entries)
        if (_item(e.key) case final item?)
          {
            'name': item.name,
            'rate': item.price,
            'quantity': e.value,
            'amount': item.price * e.value,
            'type': 'food',
            'code': item.code,
            'addedAt': now,
          },
    ];
    try {
      await widget.addToRoom(room, food);
    } catch (e) {
      _snack('Could not add food: $e');
      return;
    }
    if (!mounted) return;
    setState(_cart.clear);
    _snack('₹$total food added to Room ${room.roomNumber} bill.');
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim();
    MenuCategory? category;
    for (final c in MenuStore.categories) {
      if (c.id == _categoryId) category = c;
    }
    final list = query.isNotEmpty
        ? MenuStore.search(query)
        : (category == null ? <MenuItem>[] : MenuStore.itemsOf(category.id));

    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        backgroundColor: CustomColors.background,
        foregroundColor: CustomColors.text,
        title: const Text(
          'Restaurant',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          TextButton.icon(
            onPressed: _openMenuEditor,
            icon: const Icon(Icons.edit_note_rounded),
            label: const Text('Edit menu'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: CustomTextField(
                  controller: _search,
                  focusNode: _searchFocus,
                  // Web: type straight away. Phone: don't pop the keyboard.
                  autofocus: kIsWeb,
                  label: 'Search code or name, press Enter — e.g. 101',
                  icon: Icons.search_rounded,
                  textInputAction: TextInputAction.search,
                  margin: const EdgeInsets.only(bottom: 10),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _quickOrder(),
                ),
              ),
              if (query.isEmpty && MenuStore.categories.isNotEmpty)
                SizedBox(
                  height: 46,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: MenuStore.categories.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final c = MenuStore.categories[i];
                      final selected = c.id == _categoryId;
                      return ChoiceChip(
                        showCheckmark: false,
                        selected: selected,
                        selectedColor: CustomColors.button,
                        backgroundColor: CustomColors.surface,
                        side: const BorderSide(color: CustomColors.border),
                        labelStyle: TextStyle(
                          color: selected
                              ? CustomColors.onButton
                              : CustomColors.text,
                          fontWeight: FontWeight.w600,
                        ),
                        label: Text(c.name),
                        onSelected: (_) => setState(() => _categoryId = c.id),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
                child: Text(
                  query.isNotEmpty
                      ? '${list.length} result${list.length == 1 ? '' : 's'}'
                      : category == null
                      ? ''
                      : '${category.name} · codes from ${category.base + 1}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: CustomColors.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? _Empty(
                        text: query.isNotEmpty
                            ? 'No item matches "$query".'
                            : MenuStore.categories.isEmpty
                            ? 'Your menu is empty. Tap Edit menu to add items.'
                            : 'No items in this category yet.',
                      )
                    : LayoutBuilder(
                        builder: (context, box) {
                          final columns = box.maxWidth >= 720 ? 2 : 1;
                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  mainAxisSpacing: 10,
                                  crossAxisSpacing: 10,
                                  mainAxisExtent: 78,
                                ),
                            itemCount: list.length,
                            itemBuilder: (_, i) => _ItemCard(
                              item: list[i],
                              subtitle: query.isNotEmpty
                                  ? MenuStore.categoryOf(list[i])?.name
                                  : null,
                              qty: _cart[list[i].code] ?? 0,
                              onChanged: (q) => _setQty(list[i].code, q),
                              onTap: () => _orderItem(list[i]),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _count == 0
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Material(
                      color: CustomColors.button,
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: _reviewOrder,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Text(
                                '$_count item${_count == 1 ? '' : 's'}  ·  ₹$_total',
                                style: const TextStyle(
                                  color: CustomColors.onButton,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const Spacer(),
                              const Text(
                                'Add to room',
                                style: TextStyle(
                                  color: CustomColors.onButton,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                color: CustomColors.onButton,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _CodePill extends StatelessWidget {
  const _CodePill(this.code);
  final int code;
  @override
  Widget build(BuildContext context) => Container(
    width: 50,
    padding: const EdgeInsets.symmetric(vertical: 8),
    decoration: BoxDecoration(
      color: CustomColors.neutralTint,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      '$code',
      textAlign: TextAlign.center,
      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
    ),
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.qty, required this.onChanged});
  final int qty;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) {
    if (qty == 0) {
      return OutlinedButton(
        onPressed: () => onChanged(1),
        style: OutlinedButton.styleFrom(
          foregroundColor: CustomColors.text,
          side: const BorderSide(color: CustomColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: const Text('ADD', style: TextStyle(fontWeight: FontWeight.w800)),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: CustomColors.button,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            color: CustomColors.onButton,
            icon: const Icon(Icons.remove_rounded, size: 18),
            onPressed: () => onChanged(qty - 1),
          ),
          Text(
            '$qty',
            style: const TextStyle(
              color: CustomColors.onButton,
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            color: CustomColors.onButton,
            icon: const Icon(Icons.add_rounded, size: 18),
            onPressed: () => onChanged(qty + 1),
          ),
        ],
      ),
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({
    required this.item,
    required this.qty,
    required this.onChanged,
    required this.onTap,
    this.subtitle,
  });
  final VoidCallback onTap;
  final MenuItem item;
  final int qty;
  final ValueChanged<int> onChanged;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: onTap,
    child: _card(),
  );

  Widget _card() => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
    decoration: BoxDecoration(
      color: CustomColors.surface,
      border: Border.all(
        color: qty > 0 ? CustomColors.button : CustomColors.border,
      ),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        _CodePill(item.code),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle == null
                    ? '₹${item.price}'
                    : '₹${item.price} · $subtitle',
                style: const TextStyle(
                  fontSize: 13,
                  color: CustomColors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        _Stepper(qty: qty, onChanged: onChanged),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.restaurant_rounded,
            size: 40,
            color: CustomColors.muted,
          ),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: CustomColors.muted),
          ),
        ],
      ),
    ),
  );
}

/// Edit menu: categories with their items. Add, rename, delete.
class _MenuEditorPage extends StatefulWidget {
  const _MenuEditorPage();
  @override
  State<_MenuEditorPage> createState() => _MenuEditorPageState();
}

class _MenuEditorPageState extends State<_MenuEditorPage> {
  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _addCategory() async {
    final name = await _askText(
      context,
      title: 'New category',
      label: 'Category name',
    );
    if (name == null || name.trim().isEmpty) return;
    final c = await MenuStore.addCategory(name);
    if (!mounted) return;
    setState(() {});
    _snack('${c.name} added. Its item codes start at ${c.base + 1}.');
  }

  Future<void> _renameCategory(MenuCategory c) async {
    final name = await _askText(
      context,
      title: 'Rename category',
      label: 'Category name',
      initial: c.name,
    );
    if (name == null || name.trim().isEmpty) return;
    await MenuStore.renameCategory(c, name);
    if (mounted) setState(() {});
  }

  Future<void> _deleteCategory(MenuCategory c) async {
    final count = MenuStore.itemsOf(c.id).length;
    final ok = await _confirm(
      context,
      'Delete "${c.name}"?',
      'Its $count item${count == 1 ? '' : 's'} will be deleted too.',
    );
    if (!ok) return;
    await MenuStore.deleteCategory(c);
    if (mounted) setState(() {});
  }

  Future<void> _addItem(MenuCategory c) async {
    final result = await _askItem(context, null);
    if (result == null) return;
    final item = await MenuStore.addItem(c, result.$1, result.$2);
    if (!mounted) return;
    setState(() {});
    _snack('${item.name} added with code ${item.code}.');
  }

  Future<void> _editItem(MenuItem item) async {
    final result = await _askItem(context, item);
    if (result == null) return;
    await MenuStore.updateItem(item, result.$1, result.$2);
    if (mounted) setState(() {});
  }

  Future<void> _deleteItem(MenuItem item) async {
    final ok = await _confirm(
      context,
      'Delete ${item.name}?',
      'Code ${item.code} will be removed from the menu.',
    );
    if (!ok) return;
    await MenuStore.deleteItem(item);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CustomColors.background,
    appBar: AppBar(
      backgroundColor: CustomColors.background,
      foregroundColor: CustomColors.text,
      title: const Text(
        'Edit menu',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    floatingActionButton: FloatingActionButton.extended(
      backgroundColor: CustomColors.button,
      foregroundColor: CustomColors.onButton,
      onPressed: _addCategory,
      icon: const Icon(Icons.add_rounded),
      label: const Text('Category'),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: MenuStore.categories.isEmpty
            ? const _Empty(text: 'No categories yet. Tap + Category.')
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                children: [
                  for (final c in MenuStore.categories)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: CustomColors.surface,
                        border: Border.all(color: CustomColors.border),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ExpansionTile(
                        initiallyExpanded: true,
                        shape: const Border(),
                        title: Text(
                          c.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          'Codes from ${c.base + 1} · '
                          '${MenuStore.itemsOf(c.id).length} items',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) => v == 'rename'
                              ? _renameCategory(c)
                              : _deleteCategory(c),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text('Rename category'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(
                                'Delete category',
                                style: TextStyle(color: CustomColors.error),
                              ),
                            ),
                          ],
                        ),
                        children: [
                          for (final item in MenuStore.itemsOf(c.id))
                            ListTile(
                              leading: _CodePill(item.code),
                              title: Text(item.name),
                              subtitle: Text('₹${item.price}'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit item',
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: () => _editItem(item),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete item',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      color: CustomColors.error,
                                    ),
                                    onPressed: () => _deleteItem(item),
                                  ),
                                ],
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => _addItem(c),
                                icon: const Icon(Icons.add_rounded),
                                label: Text('Add item to ${c.name}'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    ),
  );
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
