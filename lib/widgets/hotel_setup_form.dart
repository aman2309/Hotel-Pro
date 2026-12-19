import 'package:flutter/material.dart';

import '../services/phone_auth_service.dart';
import '../services/referral_service.dart';
import '../theme/custom_colors.dart';
import 'app_icon.dart';
import 'custom_button.dart';
import 'custom_text_field.dart';

/// Shown after OTP when the verified number has no hotel yet: asks owner and
/// hotel name, then the login continues, creates the hotel and opens it.
class HotelSetupForm extends StatefulWidget {
  const HotelSetupForm({super.key, this.service});
  final PhoneAuthService? service;

  @override
  State<HotelSetupForm> createState() => _HotelSetupFormState();
}

class _HotelSetupFormState extends State<HotelSetupForm> {
  final _formKey = GlobalKey<FormState>();
  final _owner = TextEditingController();
  final _hotel = TextEditingController();
  final _code = TextEditingController(text: ReferralService.linkCode());
  bool _sent = false;
  String? _codeError;

  PhoneAuthService get _service => widget.service ?? PhoneAuthService.instance;

  @override
  void dispose() {
    _owner.dispose();
    _hotel.dispose();
    _code.dispose();
    super.dispose();
  }

  String? _required(String? v, String label) =>
      v == null || v.trim().isEmpty ? 'Please enter $label' : null;

  Future<void> _continue() async {
    if (_sent || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _sent = true;
      _codeError = null;
    });
    // Optional referral code: checked now, applied once the hotel is ready.
    final code = _code.text.trim().toUpperCase();
    ReferralService.instance.pendingCode = null;
    if (code.isNotEmpty) {
      try {
        await ReferralService.instance.check(code);
        ReferralService.instance.pendingCode = code;
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _sent = false;
          _codeError = ReferralService.errorText(error);
        });
        return;
      }
    }
    if (!mounted) return;
    _service.completeSetup(
      ownerName: _owner.text.trim(),
      hotelName: _hotel.text.trim(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = PhoneAuthSession.phoneNumber;
    return Scaffold(
      backgroundColor: CustomColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: AppIcon(size: 52, radius: 14),
                    ),
                    const SizedBox(height: 22),
                    const Text(
                      'Set up your hotel',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.6,
                        color: CustomColors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${phone == null || phone.isEmpty ? 'Your number' : phone} '
                      'is verified. Tell us your hotel details to get started '
                      '— it takes a few seconds.',
                      style: const TextStyle(
                        color: CustomColors.muted,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 24),
                    CustomTextField(
                      controller: _owner,
                      margin: const EdgeInsets.only(bottom: 16),
                      label: 'Owner name',
                      icon: Icons.person_outline_rounded,
                      enabled: !_sent,
                      autofocus: true,
                      textCapitalization: TextCapitalization.words,
                      autofillHints: const [AutofillHints.name],
                      validator: (v) => _required(v, 'Owner name'),
                    ),
                    CustomTextField(
                      controller: _hotel,
                      margin: const EdgeInsets.only(bottom: 20),
                      label: 'Hotel name',
                      icon: Icons.apartment_rounded,
                      enabled: !_sent,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.organizationName],
                      validator: (v) => _required(v, 'Hotel name'),
                    ),
                    CustomTextField(
                      controller: _code,
                      margin: EdgeInsets.only(
                        bottom: _codeError == null ? 20 : 6,
                      ),
                      label: 'Referral code (optional)',
                      icon: Icons.card_giftcard_rounded,
                      enabled: !_sent,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _continue(),
                    ),
                    if (_codeError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16, left: 4),
                        child: Text(
                          _codeError!,
                          style: const TextStyle(
                            color: CustomColors.error,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    FilledButton(
                      onPressed: _sent ? null : _continue,
                      style: FilledButton.styleFrom(
                        backgroundColor: CustomColors.button,
                        foregroundColor: CustomColors.onButton,
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _sent
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: CustomColors.onButton,
                              ),
                            )
                          : const Text(
                              'Create hotel & open dashboard',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                    ),
                    const SizedBox(height: 10),
                    CustomButton.text(
                      onPressed: _sent ? null : _service.cancelSetup,
                      child: const Text('Use a different number'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
