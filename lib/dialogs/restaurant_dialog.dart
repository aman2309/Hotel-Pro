import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/room.dart';
import '../stores/menu_store.dart';
import '../stores/restaurant_bill_store.dart';
import 'restaurant_bills_page.dart';
import 'restaurant_reports.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';
import '../widgets/custom_text_field.dart';

typedef AddFoodToRoom =
    Future<void> Function(Room room, List<Map<String, dynamic>> food);

/// Restaurant: full screen. Search the menu by code or name, pick food with
/// quantities, then choose a booked room (food goes on that room's bill) or a
/// dining table (food goes on the table's own restaurant bill).
/// "Edit menu" manages categories and items, "Tables" the dining tables and
/// "Bills" the restaurant bill history.
Future<void> showRestaurantDialog(
  BuildContext context, {
  required List<Room> Function() bookedRooms,
  required AddFoodToRoom addToRoom,
}) async {
  await MenuStore.load();
  await RestaurantTableStore.load();
  await RestaurantTaxStore.load();
  RestaurantBillStore.listen();
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _ServePickerPage(bookedRooms: bookedRooms, addToRoom: addToRoom),
    ),
  );
}

/// Warm restaurant colours.
class _R {
  // Soft, warm tones: easy on the eyes, still feel like a restaurant.
  static const cream = Color(0xFFFFFAF5);
  static const tomato = Color(0xFFDC7A5E);
  static const tomatoDark = Color(0xFF9E5340);
  static const saffron = Color(0xFFF2C48D);
  static const ink = Color(0xFF4A3329);
  static const inkMuted = Color(0xFF8A7064);
  static const leaf = Color(0xFF4C9473);
  static const leafTint = Color(0xFFEDF6F0);
  static const amber = Color(0xFF9C6B2A);
  static const amberTint = Color(0xFFFDF1DC);
  static const berry = Color(0xFFA35C72);
  static const berryTint = Color(0xFFF9EDF1);
  static const header = LinearGradient(
    colors: [Color(0xFFFCE6DC), Color(0xFFFDF0DE)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const categories = [
    Color(0xFFD47F64),
    Color(0xFF4C9473),
    Color(0xFFC08D45),
    Color(0xFF8A76C2),
    Color(0xFF4F93B5),
    Color(0xFFB06A80),
  ];
  static Color category(String? id) {
    final i = MenuStore.categories.indexWhere((c) => c.id == id);
    return categories[(i < 0 ? 0 : i) % categories.length];
  }
}

/// Where food is served: a booked room or a dining table.
class _Target {
  const _Target.room(Room this.room) : table = null;
  const _Target.table(String this.table) : room = null;
  final Room? room;
  final String? table;
  String get label => room != null ? 'Room ${room!.roomNumber}' : table!;
}

class _RestaurantPage extends StatefulWidget {
  const _RestaurantPage({
    required this.target,
    required this.addToRoom,
    required this.bookedRooms,
  });
  final _Target target;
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
                style: FilledButton.styleFrom(backgroundColor: _R.tomato),
                icon: const Icon(Icons.room_service_rounded),
                label: Text('Add to ${widget.target.label}'),
              ),
            ],
          );
        },
      ),
    );
    if (placed == true && mounted) await _serveCart();
  }

  /// Keyboard flow: search → Enter → quantity → Enter. The item goes
  /// straight to the picked room or table bill.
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

  /// One item: ask quantity, then add it to the picked room or table bill.
  /// Used by Enter in search (web) and by tapping an item card (phone).
  Future<void> _orderItem(MenuItem item) async {
    final qty = await _askQuantity(item);
    if (qty == null || !mounted) {
      if (kIsWeb) _searchFocus.requestFocus();
      return;
    }
    final target = widget.target;
    if (!await _serve(target, {item.code: qty})) return;
    if (!mounted) return;
    _snack(
      '${item.name} × $qty (₹${item.price * qty}) added to ${target.label}.',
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

  /// Adds the food to the room bill or to the table's restaurant bill.
  Future<bool> _serve(_Target target, Map<int, int> cart) async {
    try {
      if (target.room != null) {
        final now = DateTime.now().toIso8601String();
        await widget.addToRoom(target.room!, [
          for (final e in cart.entries)
            if (_item(e.key) case final item?) _foodEntry(item, e.value, now),
        ]);
      } else {
        await RestaurantBillStore.addToTable(target.table!, [
          for (final e in cart.entries)
            if (_item(e.key) case final item?)
              RestaurantBillItem(
                code: item.code,
                name: item.name,
                rate: item.price,
                quantity: e.value,
              ),
        ]);
      }
      return true;
    } catch (e) {
      _snack('Could not add food: $e');
      return false;
    }
  }

  Future<void> _serveCart() async {
    final total = _total;
    final target = widget.target;
    if (!await _serve(target, Map.of(_cart))) return;
    if (!mounted) return;
    setState(_cart.clear);
    _snack('₹$total food added to ${target.label}.');
  }

  /// The picked room as it is now: a sync replaces the room objects.
  Room? get _liveRoom {
    for (final r in widget.bookedRooms()) {
      if (r.roomNumber == widget.target.room?.roomNumber) return r;
    }
    return null;
  }

  void _openBill() {
    final open = RestaurantBillStore.openBillFor(widget.target.table ?? '');
    if (open == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => RestaurantBillPage(billId: open.id)),
    );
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

    final target = widget.target;
    return Scaffold(
      backgroundColor: _R.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFCE6DC),
        foregroundColor: _R.ink,
        surfaceTintColor: Colors.transparent,
        iconTheme: const IconThemeData(color: _R.ink),
        actionsIconTheme: const IconThemeData(color: _R.ink),
        titleTextStyle: const TextStyle(
          fontFamily: 'Poppins',
          fontSize: 18,
          color: _R.ink,
        ),
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(gradient: _R.header),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              target.room != null
                  ? 'Room ${target.room!.roomNumber}'
                  : 'Table ${target.table}',
              style: const TextStyle(
                color: _R.ink,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              target.room != null
                  ? '${target.room!.guestName.trim().isEmpty ? 'Guest' : target.room!.guestName} · food goes on the room bill'
                  : 'Restaurant bill · separate from rooms',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: _R.inkMuted),
            ),
          ],
        ),
        actions: [
          if (_liveRoom case final room? when roomFoodOf(room).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _R.tomato,
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RoomFoodBillPage(room: room),
                  ),
                ),
                icon: const Icon(Icons.receipt_long_rounded, size: 18),
                label: Text('Bill ₹${roomFoodTotal(room)}'),
              ),
            ),
          if (target.table != null)
            ValueListenableBuilder<List<RestaurantBill>>(
              valueListenable: RestaurantBillStore.bills,
              builder: (context, _, __) {
                final open = RestaurantBillStore.openBillFor(target.table!);
                if (open == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _R.tomato,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _openBill,
                    icon: const Icon(Icons.receipt_long_rounded, size: 18),
                    label: Text('Bill ₹${open.total}'),
                  ),
                );
              },
            ),
          IconButton(
            tooltip: 'Edit menu',
            onPressed: _openMenuEditor,
            icon: const Icon(Icons.edit_note_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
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
              const SizedBox(height: 4),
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
                      final color = _R.category(c.id);
                      return ChoiceChip(
                        showCheckmark: false,
                        selected: selected,
                        selectedColor: color,
                        backgroundColor: color.withValues(alpha: 0.08),
                        side: BorderSide.none,
                        labelStyle: TextStyle(
                          color: selected ? Colors.white : color,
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
                    color: _R.amber,
                    fontWeight: FontWeight.w700,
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
                              color: _R.category(list[i].categoryId),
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
                      color: _R.tomato,
                      elevation: 4,
                      shadowColor: _R.tomato.withValues(alpha: 0.25),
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
                              Text(
                                'Add to ${target.label}',
                                style: const TextStyle(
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
  const _CodePill(this.code, {this.color});
  final int code;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
    width: 50,
    padding: const EdgeInsets.symmetric(vertical: 8),
    decoration: BoxDecoration(
      color: (color ?? _R.tomato).withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      '$code',
      textAlign: TextAlign.center,
      style: TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 14,
        color: color ?? _R.tomato,
      ),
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
          foregroundColor: _R.tomato,
          side: const BorderSide(color: _R.tomato),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: const Text('ADD', style: TextStyle(fontWeight: FontWeight.w800)),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: _R.tomato,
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
    required this.color,
    required this.item,
    required this.qty,
    required this.onChanged,
    required this.onTap,
    this.subtitle,
  });
  final Color color;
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
        color: qty > 0 ? _R.tomato : const Color(0xFFF1E4D6),
        width: qty > 0 ? 1.6 : 1,
      ),
      borderRadius: BorderRadius.circular(16),
      boxShadow: const [
        BoxShadow(color: Color(0x0F8A4B10), blurRadius: 10, offset: Offset(0, 3)),
      ],
    ),
    child: Row(
      children: [
        _CodePill(item.code, color: color),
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
                  color: _R.leaf,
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
  // Not disposed after the await: the sheet is still animating closed then, and
  // its fields would rebuild with a disposed controller and crash.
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
  return result;
}

/// Returns (name, price) or null when cancelled.
Future<(String, int)?> _askItem(BuildContext context, MenuItem? item) async {
  // Not disposed after the await: the sheet is still animating closed then, and
  // its fields would rebuild with a disposed controller and crash.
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
  return result;
}

/// Restaurant start screen: pick a dining table or a booked room first, then
/// the menu opens for it. Search on top, then two half sections of small
/// cards (Tables | Rooms).
class _ServePickerPage extends StatefulWidget {
  const _ServePickerPage({required this.bookedRooms, required this.addToRoom});
  final List<Room> Function() bookedRooms;
  final AddFoodToRoom addToRoom;

  @override
  State<_ServePickerPage> createState() => _ServePickerPageState();
}

class _ServePickerPageState extends State<_ServePickerPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) setState(() {});
  }

  void _start(_Target target) {
    _search.clear();
    _push(
      _RestaurantPage(
        target: target,
        addToRoom: widget.addToRoom,
        bookedRooms: widget.bookedRooms,
      ),
    );
  }

  void _openBill(RestaurantBill bill) =>
      _push(RestaurantBillPage(billId: bill.id));

  String get _q => _search.text.trim().toLowerCase();

  List<String> _tables() => [
    for (final t in RestaurantTableStore.tables)
      if (_q.isEmpty || t.toLowerCase().contains(_q)) t,
  ];

  List<Room> _rooms() => [
    for (final r in widget.bookedRooms()
      ..sort((a, b) => a.roomNumber.compareTo(b.roomNumber)))
      if (_q.isEmpty ||
          '${r.roomNumber}'.startsWith(_q) ||
          r.guestName.toLowerCase().contains(_q))
        r,
  ];

  /// Enter: open the exact table / room, or the only match.
  void _submit() {
    final q = _q;
    if (q.isEmpty) return;
    final tables = _tables();
    final rooms = _rooms();
    for (final t in tables) {
      if (t.toLowerCase() == q) return _start(_Target.table(t));
    }
    for (final r in rooms) {
      if ('${r.roomNumber}' == q) return _start(_Target.room(r));
    }
    if (tables.length + rooms.length == 1) {
      return tables.isNotEmpty
          ? _start(_Target.table(tables.first))
          : _start(_Target.room(rooms.first));
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tables.isEmpty && rooms.isEmpty
              ? 'No table or booked room matches "${_search.text.trim()}".'
              : 'Tap a table or room below.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _R.cream,
      body: ValueListenableBuilder<List<RestaurantBill>>(
        valueListenable: RestaurantBillStore.bills,
        builder: (context, _, __) {
          final running = RestaurantBillStore.openBills;
          final runningTotal = running.fold(0, (a, b) => a + b.total);
          final tables = _tables();
          final rooms = _rooms();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(running.length, runningTotal),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1000),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _tablesSection(tables, running.length)),
                          const SizedBox(width: 10),
                          Expanded(child: _roomsSection(rooms)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _header(int running, int runningTotal) => Container(
    decoration: const BoxDecoration(
      gradient: _R.header,
      borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
    ),
    child: SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 8, right: 10),
                      child: Material(
                        color: Colors.white,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.maybePop(context),
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(
                              Icons.arrow_back_rounded,
                              color: _R.ink,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Restaurant',
                            style: TextStyle(
                              color: _R.ink,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            running == 0
                                ? 'All tables free'
                                : '$running running · ₹$runningTotal',
                            style: const TextStyle(
                              color: _R.inkMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _headerIcon(
                      Icons.insights_rounded,
                      'Reports',
                      () async {
                        await showRestaurantReports(context);
                        if (mounted) setState(() {});
                      },
                    ),
                    _headerIcon(
                      Icons.receipt_long_rounded,
                      'Bills',
                      () => _push(const RestaurantBillsHistoryPage()),
                    ),
                    _headerIcon(
                      Icons.table_restaurant_rounded,
                      'Tables',
                      () => _push(const RestaurantTablesPage()),
                    ),
                    _headerIcon(
                      Icons.menu_book_rounded,
                      'Edit menu',
                      () => _push(const _MenuEditorPage()),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: TextField(
                    controller: _search,
                    focusNode: _searchFocus,
                    autofocus: kIsWeb,
                    textInputAction: TextInputAction.go,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _submit(),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      hintText: 'Search table, room no. or guest — Enter',
                      hintStyle: const TextStyle(
                        color: CustomColors.muted,
                        fontWeight: FontWeight.w500,
                      ),
                      prefixIcon: const Icon(Icons.search_rounded, color: _R.tomato),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => setState(_search.clear),
                            ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _headerIcon(IconData icon, String tooltip, VoidCallback onTap) =>
      Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Tooltip(
          message: tooltip,
          child: Material(
            color: Colors.white,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(9),
                child: Icon(icon, size: 20, color: _R.tomatoDark),
              ),
            ),
          ),
        ),
      );

  Widget _section({
    required IconData icon,
    required String title,
    required String count,
    required String hint,
    required Color color,
    required Widget child,
  }) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFF3E6D8)),
      boxShadow: const [
        BoxShadow(color: Color(0x108A4B10), blurRadius: 12, offset: Offset(0, 4)),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 3, color: color.withValues(alpha: 0.55)),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  count,
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Text(
            hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: CustomColors.muted, fontSize: 11),
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );

  Widget _grid(List<Widget> cards) => LayoutBuilder(
    builder: (context, box) {
      // Phone half: 2 cards a row; wider screens: more.
      final columns = (box.maxWidth / 92).floor().clamp(2, 6);
      return GridView.count(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
        crossAxisCount: columns,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 0.92,
        children: cards,
      );
    },
  );

  Widget _tablesSection(List<String> tables, int running) => _section(
    icon: Icons.table_restaurant_rounded,
    title: 'Tables',
    count: '${RestaurantTableStore.tables.length}',
    hint: running == 0 ? 'Separate restaurant bill' : '$running running',
    color: _R.leaf,
    child: RestaurantTableStore.tables.isEmpty
        ? _emptyHint(
            'No tables yet',
            'Add tables',
            () => _push(const RestaurantTablesPage()),
          )
        : tables.isEmpty
        ? _emptyHint('No match', null, null)
        : _grid([
            for (final t in tables)
              () {
                final open = RestaurantBillStore.openBillFor(t);
                return _MiniCard(
                  title: t,
                  subtitle: open == null ? 'Free' : '₹${open.total}',
                  icon: Icons.table_restaurant_rounded,
                  color: open == null ? _R.leaf : _R.amber,
                  tint: open == null ? _R.leafTint : _R.amberTint,
                  badge: open != null,
                  onTap: () => _start(_Target.table(t)),
                  onLongPress: open == null ? null : () => _openBill(open),
                );
              }(),
          ]),
  );

  Widget _roomsSection(List<Room> rooms) => _section(
    icon: Icons.bed_rounded,
    title: 'Rooms',
    count: '${widget.bookedRooms().length}',
    hint: 'Added to room bill',
    color: _R.berry,
    child: widget.bookedRooms().isEmpty
        ? _emptyHint('No room is booked', null, null)
        : rooms.isEmpty
        ? _emptyHint('No match', null, null)
        : _grid([
            for (final r in rooms)
              _MiniCard(
                title: '${r.roomNumber}',
                subtitle: r.guestName.trim().isEmpty ? 'Guest' : r.guestName,
                icon: Icons.bed_rounded,
                color: _R.berry,
                tint: _R.berryTint,
                badge: roomFoodOf(r).isNotEmpty,
                onTap: () => _start(_Target.room(r)),
                onLongPress: roomFoodOf(r).isEmpty
                    ? null
                    : () => _push(RoomFoodBillPage(room: r)),
              ),
          ]),
  );

  Widget _emptyHint(String text, String? action, VoidCallback? onTap) => Center(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: CustomColors.muted),
          ),
          if (action != null) ...[
            const SizedBox(height: 8),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _R.leaf),
              onPressed: onTap,
              child: Text(action),
            ),
          ],
        ],
      ),
    ),
  );
}

/// Small card for a table or room: icon, big name, status line.
class _MiniCard extends StatelessWidget {
  const _MiniCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.tint,
    required this.onTap,
    this.onLongPress,
    this.badge = false,
  });
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final Color tint;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool badge;

  @override
  Widget build(BuildContext context) => Material(
    color: tint,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: color.withValues(alpha: 0.75)),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      title,
                      maxLines: 1,
                      style: TextStyle(
                        color: color,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (badge)
            Positioned(
              top: 7,
              right: 7,
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: _R.tomato,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
