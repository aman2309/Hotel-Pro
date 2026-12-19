import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/referral_service.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'admin_widgets.dart';

/// Super admin: Refer & earn scheme (how many sign-ups, how many free days)
/// and the hotels that referred the most.
class AdminReferralPage extends StatefulWidget {
  const AdminReferralPage({super.key});

  @override
  State<AdminReferralPage> createState() => _AdminReferralPageState();
}

class _AdminReferralPageState extends State<AdminReferralPage> {
  final _service = ReferralService.instance;
  final _installs = TextEditingController();
  final _days = TextEditingController();
  final _bonus = TextEditingController();
  final _appLink = TextEditingController();
  final _webLink = TextEditingController();
  final _message = TextEditingController();
  bool _enabled = true, _loading = true, _saving = false;
  String? _error, _notice;
  List<Map<String, dynamic>> _top = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_installs, _days, _bonus, _appLink, _webLink, _message]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final s = await _service.loadScheme();
    _enabled = s.enabled;
    _installs.text = '${s.requiredInstalls}';
    _days.text = '${s.rewardDays}';
    _bonus.text = '${s.newHotelBonusDays}';
    _appLink.text = s.appLink;
    _webLink.text = s.webLink;
    _message.text = s.message;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('referralStats')
          .orderBy('count', descending: true)
          .limit(50)
          .get();
      _top = [
        for (final d in snap.docs)
          if ((d.data()['count'] ?? 0) is num && (d.data()['count'] as num) > 0)
            {'id': d.id, ...d.data()},
      ];
    } catch (error) {
      debugPrint('[ADMIN_REFERRAL] list failed: $error');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final installs = int.tryParse(_installs.text.trim());
    final days = int.tryParse(_days.text.trim());
    final bonus = int.tryParse(_bonus.text.trim().isEmpty ? '0' : _bonus.text.trim());
    String? error;
    if (installs == null || installs < 1 || installs > 100) {
      error = 'Hotels needed must be 1 to 100.';
    } else if (days == null || days < 1 || days > 365) {
      error = 'Free days must be 1 to 365.';
    } else if (bonus == null || bonus < 0 || bonus > 90) {
      error = 'New hotel bonus must be 0 to 90 days.';
    } else if (!_appLink.text.trim().startsWith('http') ||
        !_webLink.text.trim().startsWith('http')) {
      error = 'Links must start with http.';
    }
    if (error != null) {
      setState(() {
        _error = error;
        _notice = null;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await _service.saveScheme(
        ReferralScheme(
          enabled: _enabled,
          requiredInstalls: installs!,
          rewardDays: days!,
          newHotelBonusDays: bonus!,
          appLink: _appLink.text.trim(),
          webLink: _webLink.text.trim().replaceAll(RegExp(r'/+$'), ''),
          message: _message.text.trim(),
        ),
      );
      if (mounted) setState(() => _notice = 'Referral scheme saved.');
    } catch (error) {
      debugPrint('[ADMIN_REFERRAL] save failed: $error');
      if (mounted) {
        setState(() => _error = 'Could not save. Check internet and try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    TextEditingController c,
    String label,
    IconData icon, {
    bool number = false,
    int lines = 1,
  }) => TextField(
    controller: c,
    enabled: !_saving,
    maxLines: lines,
    keyboardType: number ? TextInputType.number : null,
    inputFormatters: number ? [FilteringTextInputFormatter.digitsOnly] : null,
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(70),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final wide = MediaQuery.sizeOf(context).width >= 760;
    Widget pair(Widget a, Widget b) => wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 14),
              Expanded(child: b),
            ],
          )
        : Column(children: [a, const SizedBox(height: 14), b]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AdminSectionTitle(
          'Refer & earn',
          subtitle:
              'A hotel shares its code. When new hotels sign up with it, '
              'free days are added to its membership automatically.',
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              style: const TextStyle(color: CustomColors.error),
            ),
          ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _notice!,
              style: const TextStyle(color: CustomColors.available),
            ),
          ),
        AdminCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _enabled,
                onChanged: _saving ? null : (v) => setState(() => _enabled = v),
                thumbColor: const WidgetStatePropertyAll(Colors.white),
                trackColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? CustomColors.available
                      : CustomColors.muted,
                ),
                trackOutlineColor: const WidgetStatePropertyAll(
                  Colors.transparent,
                ),
                title: const Text(
                  'Scheme on',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  _enabled
                      ? 'Hotels see Refer & earn and can use codes'
                      : 'Hidden from hotels; new codes are not accepted',
                ),
              ),
              const SizedBox(height: 14),
              pair(
                _field(
                  _installs,
                  'New hotels needed',
                  Icons.group_add_outlined,
                  number: true,
                ),
                _field(
                  _days,
                  'Free days for the referrer',
                  Icons.workspace_premium_outlined,
                  number: true,
                ),
              ),
              const SizedBox(height: 14),
              _field(
                _bonus,
                'Extra free days for the new hotel (0 = none)',
                Icons.card_giftcard_outlined,
                number: true,
              ),
              const SizedBox(height: 14),
              pair(
                _field(_appLink, 'Android app link', Icons.android_rounded),
                _field(_webLink, 'Web app link', Icons.language_rounded),
              ),
              const SizedBox(height: 14),
              _field(
                _message,
                'Extra line in the share message (optional)',
                Icons.chat_outlined,
                lines: 3,
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: CustomButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving…' : 'Save scheme'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const AdminSectionTitle(
          'Top referrers',
          subtitle: 'Hotels with the most sign-ups from their code',
        ),
        if (_top.isEmpty)
          const AdminCard(child: Text('No referrals yet.'))
        else
          for (final r in _top)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: CustomSurface(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (r['hotelName'] ?? r['id']).toString(),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Code ${r['code'] ?? '-'}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: CustomColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${r['count'] ?? 0} joined',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${r['rewardDaysEarned'] ?? 0} free days earned',
                          style: const TextStyle(
                            fontSize: 12,
                            color: CustomColors.available,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
