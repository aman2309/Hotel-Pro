import 'package:flutter/material.dart';

import '../services/phone_auth_service.dart';
import '../theme/custom_colors.dart';
import 'app_icon.dart';
import 'custom_button.dart';
import 'hotel_setup_form.dart';
import 'phone_otp_form.dart';

/// App login and signup: mobile number (+91) and OTP only.
class HotelAuthForm extends StatefulWidget {
  const HotelAuthForm({
    super.key,
    required this.onReady,
    required this.isSignup,
    this.service,
  });

  final bool isSignup;
  final VoidCallback onReady;
  final PhoneAuthService? service;

  @override
  State<HotelAuthForm> createState() => _HotelAuthFormState();
}

class _HotelAuthFormState extends State<HotelAuthForm> {
  bool get _register => widget.isSignup;
  bool _busy = false;

  Widget _header(BuildContext context) => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [CustomColors.splashStart, Color(0xFF2E3038)],
      ),
      borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Stack(
      children: [
        Positioned(
          right: -70,
          top: -70,
          child: Container(
            width: 220,
            height: 220,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x14FFFFFF), width: 34),
            ),
          ),
        ),
        Positioned(
          left: -40,
          bottom: -60,
          child: Container(
            width: 160,
            height: 160,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0x0AFFFFFF),
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 64),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 44,
                  child: _register
                      ? IconButton(
                          tooltip: 'Back to login',
                          padding: EdgeInsets.zero,
                          alignment: Alignment.centerLeft,
                          onPressed: _busy
                              ? null
                              : () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Icons.arrow_back_rounded,
                            color: CustomColors.onButton,
                          ),
                        )
                      : null,
                ),
                const Row(
                  children: [
                    AppIcon(size: 46, radius: 13, color: CustomColors.onButton),
                    SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Hotel Pro',
                          style: TextStyle(
                            color: CustomColors.onButton,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'HOTEL WORKSPACE',
                          style: TextStyle(
                            color: Color(0x99FFFFFF),
                            fontSize: 9,
                            letterSpacing: 2,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 26),
                Text(
                  _register
                      ? 'Your hotel,\nset up in a minute.'
                      : 'Run your hotel,\nbeautifully simple.',
                  style: const TextStyle(
                    color: CustomColors.onButton,
                    fontSize: 27,
                    height: 1.18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.7,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Rooms · Guests · Bills · Reports',
                  style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: CustomColors.background,
        body: ValueListenableBuilder<bool>(
          valueListenable: PhoneAuthService.instance.signingIn,
          builder: (context, signingIn, form) => Stack(
            fit: StackFit.expand,
            children: [
              form!,
              if (signingIn)
                ValueListenableBuilder<bool>(
                  valueListenable: PhoneAuthService.instance.needsSetup,
                  builder: (context, setup, loader) =>
                      setup ? HotelSetupForm(service: widget.service) : loader!,
                  child: const ColoredBox(
                    color: CustomColors.background,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(size: 56, radius: 15),
                          SizedBox(height: 22),
                          SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(strokeWidth: 2.6),
                          ),
                          SizedBox(height: 16),
                          Text(
                            'Logging you in…',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(context),
                Transform.translate(
                  offset: const Offset(0, -36),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: CustomColors.surface,
                            borderRadius: BorderRadius.circular(26),
                            border: Border.all(color: CustomColors.border),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x1418181B),
                                blurRadius: 30,
                                offset: Offset(0, 12),
                              ),
                            ],
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  _register
                                      ? 'Make yourself at home.'
                                      : 'Welcome to Hotel Pro',
                                  style: const TextStyle(
                                    fontSize: 23,
                                    color: CustomColors.text,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -.6,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _register
                                      ? 'Create an account for your hotel. No password needed.'
                                      : 'Enter your mobile number. New here? We will set up your hotel right after the OTP.',
                                  style: const TextStyle(
                                    color: CustomColors.muted,
                                    fontSize: 13,
                                    height: 1.45,
                                  ),
                                ),
                                const SizedBox(height: 22),
                                PhoneOtpForm(
                                  isSignup: _register,
                                  service: widget.service,
                                  onBusyChanged: (busy) =>
                                      setState(() => _busy = busy),
                                  buttonStyle: FilledButton.styleFrom(
                                    backgroundColor: CustomColors.button,
                                    foregroundColor: CustomColors.onButton,
                                    disabledBackgroundColor:
                                        CustomColors.disabledBackground,
                                    disabledForegroundColor: CustomColors.muted,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 18,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                if (_register)
                                  CustomButton.text(
                                    onPressed: _busy
                                        ? null
                                        : () => Navigator.of(context).pop(),
                                    child: const Text(
                                      'Already a member? Sign in',
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 14,
                        color: CustomColors.muted,
                      ),
                      SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Secure OTP login · Your data stays private',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: CustomColors.muted,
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
      ),
    );
  }
}
