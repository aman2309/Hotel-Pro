import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

/// Refer & earn scheme the super admin edits in `appConfig/referral`.
class ReferralScheme {
  const ReferralScheme({
    this.enabled = true,
    this.requiredInstalls = 1,
    this.rewardDays = 30,
    this.newHotelBonusDays = 0,
    this.appLink = defaultAppLink,
    this.webLink = defaultWebLink,
    this.message = '',
  });

  static const String defaultAppLink =
      'https://play.google.com/store/apps/details?id=com.hotelpro1.app';
  static const String defaultWebLink = 'https://hotelpro.79folds.com';

  final bool enabled;
  final int requiredInstalls;
  final int rewardDays;
  final int newHotelBonusDays;
  final String appLink;
  final String webLink;

  /// Extra line added to the share message. Empty = default text only.
  final String message;

  static int _int(dynamic v, int min, int max, int fallback) {
    final int? n = v is num ? v.toInt() : int.tryParse('$v');
    return n == null || n < min || n > max ? fallback : n;
  }

  static String _text(dynamic v, String fallback) {
    final String t = (v ?? '').toString().trim();
    return t.isEmpty ? fallback : t;
  }

  static ReferralScheme fromMap(Map<String, dynamic>? d) {
    if (d == null) return const ReferralScheme();
    return ReferralScheme(
      enabled: d['enabled'] is bool ? d['enabled'] as bool : true,
      requiredInstalls: _int(d['requiredInstalls'], 1, 100, 1),
      rewardDays: _int(d['rewardDays'], 1, 365, 30),
      newHotelBonusDays: _int(d['newHotelBonusDays'], 0, 90, 0),
      appLink: _text(d['appLink'], defaultAppLink),
      webLink: _text(d['webLink'], defaultWebLink),
      message: (d['message'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'enabled': enabled,
    'requiredInstalls': requiredInstalls,
    'rewardDays': rewardDays,
    'newHotelBonusDays': newHotelBonusDays,
    'appLink': appLink,
    'webLink': webLink,
    'message': message,
  };

  /// "1 hotel" / "5 hotels".
  String get hotelsLabel =>
      requiredInstalls == 1 ? '1 hotel' : '$requiredInstalls hotels';

  /// Text shared on WhatsApp / other apps.
  String shareText(String code) {
    final String web = webLink.contains('?')
        ? '$webLink&ref=$code'
        : '$webLink/?ref=$code';
    return [
      'Main apna hotel *Hotel Pro* app se chalata hoon — rooms, bookings, '
          'guest ID, bills sab ek jagah. Aap bhi try karo!',
      if (message.isNotEmpty) message,
      '',
      'Signup ke time mera referral code daalein: *$code*',
      if (newHotelBonusDays > 0)
        'Code se aapko $newHotelBonusDays din extra free milenge.',
      '',
      'Android app: $appLink',
      'Web: $web',
    ].join('\n');
  }
}

/// My hotel's referral progress, from the `getReferralInfo` callable.
class ReferralInfo {
  const ReferralInfo({
    required this.scheme,
    required this.code,
    required this.count,
    required this.progress,
    required this.rewardsGiven,
    required this.rewardDaysEarned,
    required this.canApply,
    required this.referredBy,
    required this.joins,
    this.lockedUntil,
  });

  final ReferralScheme scheme;
  final String code;
  final int count;
  final int progress;
  final int rewardsGiven;
  final int rewardDaysEarned;
  final bool canApply;
  final String? referredBy;
  final List<({String hotelName, DateTime? at})> joins;

  /// Set when this month's reward is already given: sharing opens again then.
  final DateTime? lockedUntil;
  bool get locked => lockedUntil != null;

  factory ReferralInfo.fromMap(Map<String, dynamic> d) {
    int n(String k) => (d[k] is num) ? (d[k] as num).toInt() : 0;
    return ReferralInfo(
      scheme: ReferralScheme.fromMap(d),
      code: (d['code'] ?? '').toString(),
      count: n('count'),
      progress: n('progress'),
      rewardsGiven: n('rewardsGiven'),
      rewardDaysEarned: n('rewardDaysEarned'),
      canApply: d['canApply'] == true,
      referredBy: d['referredBy']?.toString(),
      lockedUntil: d['lockedUntil'] is num
          ? DateTime.fromMillisecondsSinceEpoch((d['lockedUntil'] as num).toInt())
          : null,
      joins: [
        for (final j in (d['joins'] as List? ?? const []))
          if (j is Map)
            (
              hotelName: (j['hotelName'] ?? 'Hotel').toString(),
              at: j['at'] is num && (j['at'] as num) > 0
                  ? DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt())
                  : null,
            ),
      ],
    );
  }
}

class ReferralService {
  ReferralService._();
  static final ReferralService instance = ReferralService._();

  /// Code entered at hotel setup; applied once the new hotel is ready.
  String? pendingCode;

  /// Latest scheme; screens rebuild when it changes.
  final ValueNotifier<ReferralScheme> scheme = ValueNotifier<ReferralScheme>(
    const ReferralScheme(),
  );

  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('appConfig').doc('referral');

  HttpsCallable _call(String name) => FirebaseFunctions.instanceFor(
    region: 'asia-south1',
  ).httpsCallable(name, options: HttpsCallableOptions(timeout: const Duration(seconds: 30)));

  /// `?ref=CODE` in the web link opened from a shared message.
  static String linkCode() {
    if (!kIsWeb) return '';
    return (Uri.base.queryParameters['ref'] ?? '').trim().toUpperCase();
  }

  Future<ReferralScheme> loadScheme() async {
    try {
      final snap = await _ref.get().timeout(const Duration(seconds: 15));
      scheme.value = ReferralScheme.fromMap(snap.data());
    } catch (error) {
      debugPrint('[REFERRAL] scheme load failed: $error');
    }
    return scheme.value;
  }

  /// Super admin only (enforced by Firestore rules).
  Future<void> saveScheme(ReferralScheme next) async {
    await _ref.set(<String, dynamic>{
      ...next.toMap(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    scheme.value = next;
  }

  Future<ReferralInfo> info() async {
    final result = await _call('getReferralInfo').call();
    final info = ReferralInfo.fromMap(
      Map<String, dynamic>.from(result.data as Map),
    );
    scheme.value = info.scheme;
    return info;
  }

  /// Checks a code without using it. Returns the referring hotel's name.
  Future<String> check(String code) async {
    final result = await _call(
      'applyReferralCode',
    ).call(<String, dynamic>{'code': code, 'dryRun': true});
    return (Map<String, dynamic>.from(result.data as Map)['hotelName'] ?? '')
        .toString();
  }

  /// Adds the code to this hotel. Returns bonus days given to this hotel.
  Future<int> apply(String code) async {
    final result = await _call(
      'applyReferralCode',
    ).call(<String, dynamic>{'code': code});
    final bonus = Map<String, dynamic>.from(result.data as Map)['bonusDays'];
    return bonus is num ? bonus.toInt() : 0;
  }

  /// Applies the code typed at setup. Never blocks opening the hotel.
  Future<void> applyPending() async {
    final code = pendingCode;
    if (code == null || code.isEmpty) return;
    pendingCode = null;
    try {
      await apply(code);
    } catch (error) {
      debugPrint('[REFERRAL] pending code not applied: $error');
    }
  }

  static String errorText(Object error) => error is FirebaseFunctionsException
      ? (error.message ?? 'Could not check the code. Try again.')
      : 'Could not check the code. Check internet and try again.';
}
