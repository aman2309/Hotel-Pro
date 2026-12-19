import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/referral_service.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';

/// Full-screen Refer & earn: my code, share on WhatsApp, progress to the
/// next free days, hotels that joined, and adding a friend's code.
Future<void> showReferralDialog(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const _ReferralPage()));

class _ReferralPage extends StatefulWidget {
  const _ReferralPage();

  @override
  State<_ReferralPage> createState() => _ReferralPageState();
}

class _ReferralPageState extends State<_ReferralPage> {
  final _service = ReferralService.instance;
  final _friendCode = TextEditingController();
  ReferralInfo? _info;
  String? _error, _applyError;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _friendCode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final info = await _service.info();
      if (mounted) setState(() => _info = info);
    } catch (error) {
      if (mounted) setState(() => _error = ReferralService.errorText(error));
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copy(String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _toast(done);
  }

  Future<void> _whatsApp(ReferralInfo info) async {
    final text = info.scheme.shareText(info.code);
    final uri = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) await _copy(text, 'Message copied. Paste it in any app.');
  }

  Future<void> _apply() async {
    final code = _friendCode.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() => _applyError = 'Enter the referral code.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _applying = true;
      _applyError = null;
    });
    try {
      final bonus = await _service.apply(code);
      _friendCode.clear();
      if (!mounted) return;
      _toast(
        bonus > 0
            ? 'Code added. $bonus free days added to your membership.'
            : 'Referral code added. Thank you!',
      );
      await _load();
    } catch (error) {
      if (mounted) setState(() => _applyError = ReferralService.errorText(error));
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        title: const Text(
          'Refer & earn',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: CustomColors.background,
        surfaceTintColor: CustomColors.transparent,
      ),
      body: info == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: CustomColors.muted),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: info.scheme.enabled
                            ? [
                                _hero(info),
                                const SizedBox(height: 14),
                                _progress(info),
                                const SizedBox(height: 14),
                                _howItWorks(info.scheme),
                                if (info.canApply) ...[
                                  const SizedBox(height: 14),
                                  _friendCodeCard(),
                                ],
                                if (info.joins.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  _joined(info),
                                ],
                              ]
                            : const [
                                SizedBox(height: 60),
                                Icon(
                                  Icons.card_giftcard_rounded,
                                  size: 54,
                                  color: CustomColors.muted,
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'Refer & earn is not available right now.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: CustomColors.muted),
                                ),
                              ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _hero(ReferralInfo info) {
    final s = info.scheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [CustomColors.splashStart, Color(0xFF2E3038)],
        ),
      ),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: CustomColors.gold.withValues(alpha: .18),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.card_giftcard_rounded,
              color: CustomColors.gold,
              size: 30,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Refer ${s.hotelsLabel},\nget ${s.rewardDays} days free',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              height: 1.25,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Share Hotel Pro with hotel owners you know. '
            '${s.requiredInstalls == 1 ? 'When a new hotel signs up' : 'When ${s.requiredInstalls} new hotels sign up'} '
            'with your code, ${s.rewardDays} free days are added to your '
            'membership automatically.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'YOUR CODE',
            style: TextStyle(
              color: Colors.white54,
              fontSize: 10.5,
              letterSpacing: 1.6,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _copy(info.code, 'Code ${info.code} copied'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white38, width: 1.2),
                color: Colors.white.withValues(alpha: .06),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    info.code,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      letterSpacing: 4,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Icon(Icons.copy_rounded, color: Colors.white70, size: 20),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          if (info.locked)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: CustomColors.gold.withValues(alpha: .16),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  const Text(
                    '🎉 This month\'s reward is earned',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'You can refer again from ${_date(info.lockedUntil!)}.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                ],
              ),
            )
          else
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _whatsApp(info),
                  icon: const Icon(Icons.chat_rounded, size: 20),
                  label: const Text('Share on WhatsApp'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF25D366),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    textStyle: const TextStyle(fontWeight: FontWeight.w700),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              IconButton.filled(
                tooltip: 'Copy message',
                onPressed: () => _copy(
                  info.scheme.shareText(info.code),
                  'Message copied. Paste it in any app.',
                ),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: .12),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(50, 50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.ios_share_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _date(DateTime d) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep',
      'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]} ${d.year}';
  }

  Widget _progress(ReferralInfo info) {
    final need = info.scheme.requiredInstalls;
    final left = need - info.progress;
    return CustomSurface(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${info.progress} of $need ${need == 1 ? 'hotel' : 'hotels'} joined',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '${info.scheme.rewardDays} days',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: CustomColors.available,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < need; i++)
                Expanded(
                  child: Container(
                    height: 10,
                    margin: EdgeInsets.only(right: i == need - 1 ? 0 : 5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      color: i < info.progress
                          ? CustomColors.available
                          : CustomColors.border,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            info.locked
                ? 'Reward added. 1 reward per month — next opens on '
                      '${_date(info.lockedUntil!)}.'
                : '$left more ${left == 1 ? 'hotel' : 'hotels'} for this '
                      'month\'s ${info.scheme.rewardDays} free days',
            style: const TextStyle(fontSize: 12.5, color: CustomColors.muted),
          ),
          const Divider(height: 26),
          Row(
            children: [
              _stat('${info.count}', 'Total joined'),
              _stat('${info.rewardDaysEarned}', 'Free days earned'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(String value, String label) => Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: CustomColors.muted),
        ),
      ],
    ),
  );

  Widget _howItWorks(ReferralScheme s) {
    Widget step(IconData icon, String title, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: CustomColors.availableTint,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: CustomColors.available),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: CustomColors.muted,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return CustomSurface(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'How it works',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          step(
            Icons.share_rounded,
            'Share your code',
            'Send the app link with your code on WhatsApp.',
          ),
          step(
            Icons.app_registration_rounded,
            'Friend signs up',
            'They install the app or open the website and enter your code '
                'while creating their hotel'
                '${s.newHotelBonusDays > 0 ? ' — they get ${s.newHotelBonusDays} extra free days' : ''}.',
          ),
          step(
            Icons.workspace_premium_rounded,
            'You get free days',
            '${s.requiredInstalls == 1 ? '1 new hotel' : '${s.requiredInstalls} new hotels'} = '
                '${s.rewardDays} days added to your membership.',
          ),
          step(
            Icons.event_repeat_rounded,
            'Once a month',
            'You can earn 1 reward per month. After it, referral opens again '
                'next month.',
          ),
        ],
      ),
    );
  }

  Widget _friendCodeCard() => CustomSurface(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Have a friend\'s code?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        const Text(
          'New hotels can add a referral code within 7 days of signing up.',
          style: TextStyle(fontSize: 12.5, color: CustomColors.muted),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _friendCode,
                enabled: !_applying,
                textCapitalization: TextCapitalization.characters,
                onSubmitted: (_) => _apply(),
                decoration: InputDecoration(
                  hintText: 'Referral code',
                  errorText: _applyError,
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: _applying ? null : _apply,
              style: FilledButton.styleFrom(
                backgroundColor: CustomColors.button,
                foregroundColor: CustomColors.onButton,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 15,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _applying
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Apply'),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _joined(ReferralInfo info) {
    String date(DateTime? d) =>
        d == null ? '' : '${d.day}/${d.month}/${d.year}';
    return CustomSurface(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Hotels that joined',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          for (final j in info.joins)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const CircleAvatar(
                radius: 17,
                backgroundColor: CustomColors.availableTint,
                child: Icon(
                  Icons.apartment_rounded,
                  size: 18,
                  color: CustomColors.available,
                ),
              ),
              title: Text(
                j.hotelName,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              trailing: Text(
                date(j.at),
                style: const TextStyle(fontSize: 12, color: CustomColors.muted),
              ),
            ),
        ],
      ),
    );
  }
}
