import 'dart:convert';

import '../services/hotel_cloud_sync_service.dart';
import '../services/hotel_data_buffer.dart';

/// One menu category. Its items get codes from [base] + 1 (101, 102… for
/// the first category, 201, 202… for the second).
class MenuCategory {
  MenuCategory({required this.id, required this.name, required this.base});

  final String id;
  String name;
  final int base;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'base': base};

  factory MenuCategory.fromJson(Map<String, dynamic> json) => MenuCategory(
    id: '${json['id']}',
    name: '${json['name'] ?? ''}',
    base: (json['base'] as num?)?.toInt() ?? 100,
  );
}

class MenuItem {
  MenuItem({
    required this.code,
    required this.name,
    required this.price,
    required this.categoryId,
  });

  final int code;
  String name;
  int price;
  final String categoryId;

  Map<String, dynamic> toJson() => {
    'code': code,
    'name': name,
    'price': price,
    'categoryId': categoryId,
  };

  factory MenuItem.fromJson(Map<String, dynamic> json) => MenuItem(
    code: (json['code'] as num?)?.toInt() ?? 0,
    name: '${json['name'] ?? ''}',
    price: (json['price'] as num?)?.toInt() ?? 0,
    categoryId: '${json['categoryId'] ?? ''}',
  );
}

/// Restaurant menu of the hotel. Saved with the hotel settings, so it is
/// backed up to the cloud and shared by the app and the web app.
class MenuStore {
  MenuStore._();

  static const String storageKey = 'hotel_restaurant_menu';

  static final List<MenuCategory> categories = [];
  static final List<MenuItem> items = [];

  static Future<void> load() async {
    final prefs = await HotelDataBuffer.getInstance();
    final raw = prefs.getString(storageKey);
    categories.clear();
    items.clear();
    if (raw == null || raw.trim().isEmpty) {
      // First open: start with a ready sample menu the owner can edit.
      _seed();
      await _save();
      return;
    }
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      for (final c in (data['categories'] as List? ?? const [])) {
        categories.add(MenuCategory.fromJson(Map<String, dynamic>.from(c)));
      }
      for (final i in (data['items'] as List? ?? const [])) {
        items.add(MenuItem.fromJson(Map<String, dynamic>.from(i)));
      }
    } catch (_) {
      categories.clear();
      items.clear();
    }
    categories.sort((a, b) => a.base.compareTo(b.base));
  }

  static String encode() => jsonEncode({
    'categories': categories.map((c) => c.toJson()).toList(),
    'items': items.map((i) => i.toJson()).toList(),
  });

  static Future<void> _save() async {
    final prefs = await HotelDataBuffer.getInstance();
    await prefs.setString(storageKey, encode());
    await HotelCloudSyncService.instance.notifyLocalChanged();
  }

  static List<MenuItem> itemsOf(String categoryId) =>
      items.where((i) => i.categoryId == categoryId).toList()
        ..sort((a, b) => a.code.compareTo(b.code));

  static MenuCategory? categoryOf(MenuItem item) {
    for (final c in categories) {
      if (c.id == item.categoryId) return c;
    }
    return null;
  }

  /// Code or name search ("101", "dosa").
  static List<MenuItem> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return items
        .where(
          (i) => '${i.code}'.startsWith(q) || i.name.toLowerCase().contains(q),
        )
        .toList()
      ..sort((a, b) => a.code.compareTo(b.code));
  }

  static int _nextBase() {
    var max = 0;
    for (final c in categories) {
      if (c.base > max) max = c.base;
    }
    return max + 100;
  }

  static int _nextCode(MenuCategory category) {
    var code = category.base;
    for (final i in items) {
      if (i.categoryId == category.id && i.code > code) code = i.code;
    }
    code += 1;
    while (items.any((i) => i.code == code)) {
      code += 1;
    }
    return code;
  }

  static Future<MenuCategory> addCategory(String name) async {
    final category = MenuCategory(
      id: 'cat_${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      base: _nextBase(),
    );
    categories.add(category);
    await _save();
    return category;
  }

  static Future<void> renameCategory(MenuCategory category, String name) async {
    category.name = name.trim();
    await _save();
  }

  /// Deletes the category and every item in it.
  static Future<void> deleteCategory(MenuCategory category) async {
    categories.removeWhere((c) => c.id == category.id);
    items.removeWhere((i) => i.categoryId == category.id);
    await _save();
  }

  static Future<MenuItem> addItem(
    MenuCategory category,
    String name,
    int price,
  ) async {
    final item = MenuItem(
      code: _nextCode(category),
      name: name.trim(),
      price: price,
      categoryId: category.id,
    );
    items.add(item);
    await _save();
    return item;
  }

  static Future<void> updateItem(MenuItem item, String name, int price) async {
    item
      ..name = name.trim()
      ..price = price;
    await _save();
  }

  static Future<void> deleteItem(MenuItem item) async {
    items.removeWhere((i) => i.code == item.code);
    await _save();
  }

  static void _seed() {
    const sample = <String, List<(String, int)>>{
      'South Indian': [
        ('Masala Dosa', 120),
        ('Plain Dosa', 90),
        ('Idli Sambar', 70),
        ('Medu Vada', 70),
        ('Onion Uttapam', 110),
      ],
      'North Indian': [
        ('Paneer Butter Masala', 220),
        ('Shahi Paneer', 220),
        ('Dal Makhani', 180),
        ('Dal Tadka', 150),
        ('Mix Veg', 160),
        ('Jeera Rice', 120),
      ],
      'Breads': [
        ('Tandoori Roti', 15),
        ('Butter Roti', 20),
        ('Butter Naan', 45),
        ('Lachha Paratha', 50),
      ],
      'Chinese': [
        ('Veg Noodles', 140),
        ('Veg Fried Rice', 140),
        ('Veg Manchurian', 150),
        ('Chilli Paneer', 200),
      ],
      'Breakfast': [
        ('Aloo Paratha', 60),
        ('Poha', 50),
        ('Bread Omelette', 60),
        ('Veg Sandwich', 70),
      ],
      'Beverages': [
        ('Tea', 20),
        ('Coffee', 30),
        ('Lassi', 50),
        ('Cold Drink', 40),
        ('Mineral Water', 20),
      ],
    };
    var base = 100;
    var n = 0;
    sample.forEach((name, list) {
      final category = MenuCategory(id: 'cat_${n++}', name: name, base: base);
      categories.add(category);
      var code = base;
      for (final (itemName, price) in list) {
        items.add(
          MenuItem(
            code: ++code,
            name: itemName,
            price: price,
            categoryId: category.id,
          ),
        );
      }
      base += 100;
    });
  }
}
