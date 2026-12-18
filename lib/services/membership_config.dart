import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// A membership plan the super admin sells. Stored in
/// `appConfig/membership` and used for license keys and the plans list in
/// the hotel app's settings.
class MembershipPlan {
  const MembershipPlan({
    required this.id,
    required this.label,
    required this.months,
    required this.amount,
    this.description = '',
  });

  final String id;
  final String label;
  final int months;
  final int amount;
  final String description;

  static MembershipPlan? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final String id = (raw['id'] ?? '').toString().trim();
    final String label = (raw['label'] ?? '').toString().trim();
    final dynamic months = raw['months'];
    final dynamic amount = raw['amount'];
    if (id.isEmpty || label.isEmpty || months is! num || amount is! num) {
      return null;
    }
    return MembershipPlan(
      id: id,
      label: label,
      months: months.toInt(),
      amount: amount.toInt(),
      description: (raw['description'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'label': label,
    'months': months,
    'amount': amount,
    'description': description,
  };
}

class MembershipConfig {
  const MembershipConfig({
    required this.plans,
    required this.contactEmail,
    required this.contactPhone,
  });

  final List<MembershipPlan> plans;
  final String contactEmail;
  final String contactPhone;

  /// Used until the saved config loads, or when it was never saved.
  static const MembershipConfig defaults = MembershipConfig(
    plans: <MembershipPlan>[
      MembershipPlan(id: '1m', label: '1 month', months: 1, amount: 1000),
      MembershipPlan(id: '3m', label: '3 months', months: 3, amount: 2500),
      MembershipPlan(id: '6m', label: '6 months', months: 6, amount: 5000),
      MembershipPlan(id: '12m', label: '12 months', months: 12, amount: 10000),
    ],
    contactEmail: 'yankees.res@gmail.com',
    contactPhone: '+91 9893281818',
  );

  MembershipConfig copyWith({
    List<MembershipPlan>? plans,
    String? contactEmail,
    String? contactPhone,
  }) => MembershipConfig(
    plans: plans ?? this.plans,
    contactEmail: contactEmail ?? this.contactEmail,
    contactPhone: contactPhone ?? this.contactPhone,
  );

  static MembershipConfig fromMap(Map<String, dynamic>? data) {
    if (data == null) return defaults;
    final dynamic rawPlans = data['plans'];
    final List<MembershipPlan> plans = rawPlans is List
        ? rawPlans.map(MembershipPlan.fromMap).whereType<MembershipPlan>().toList()
        : defaults.plans;
    String text(String key, String fallback) {
      final String value = (data[key] ?? '').toString().trim();
      return value.isEmpty ? fallback : value;
    }

    return MembershipConfig(
      plans: plans,
      contactEmail: text('contactEmail', defaults.contactEmail),
      contactPhone: text('contactPhone', defaults.contactPhone),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'plans': plans.map((p) => p.toMap()).toList(),
    'contactEmail': contactEmail,
    'contactPhone': contactPhone,
  };
}

class MembershipConfigService {
  MembershipConfigService._();
  static final MembershipConfigService instance = MembershipConfigService._();

  /// Latest known config; screens rebuild when it changes.
  final ValueNotifier<MembershipConfig> config = ValueNotifier<MembershipConfig>(
    MembershipConfig.defaults,
  );

  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('appConfig').doc('membership');

  /// Reads the saved plans and contact. Keeps the last known values when
  /// offline or when Firebase is not available.
  Future<MembershipConfig> load() async {
    try {
      final snap = await _ref.get().timeout(const Duration(seconds: 15));
      config.value = MembershipConfig.fromMap(snap.data());
    } catch (error) {
      debugPrint('[MEMBERSHIP_CONFIG] load failed: $error');
    }
    return config.value;
  }

  /// Super admin only (enforced by Firestore rules).
  Future<void> save(MembershipConfig next) async {
    await _ref.set(<String, dynamic>{
      ...next.toMap(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    config.value = next;
  }
}

String formatPlanPrice(int amount) {
  final String digits = amount.toString();
  if (digits.length <= 3) return '₹$digits';
  final String last3 = digits.substring(digits.length - 3);
  String rest = digits.substring(0, digits.length - 3);
  final List<String> groups = <String>[];
  while (rest.length > 2) {
    groups.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) groups.insert(0, rest);
  return '₹${groups.join(',')},$last3';
}

String planDurationLabel(int months) {
  if (months % 12 == 0) {
    final int years = months ~/ 12;
    return years == 1 ? '1 year' : '$years years';
  }
  return months == 1 ? '1 month' : '$months months';
}
