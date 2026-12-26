import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/phone_auth_service.dart';
import '../theme/custom_colors.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_dialog.dart';
import '../widgets/custom_text_field.dart';

/// Settings > Delete account. True when the server deleted the account.
Future<bool> showDeleteAccountDialog(BuildContext context) async =>
    await showCustomBottomSheet<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _DeleteAccountSheet(),
    ) ==
    true;

class _DeleteAccountSheet extends StatefulWidget {
  const _DeleteAccountSheet();

  @override
  State<_DeleteAccountSheet> createState() => _DeleteAccountSheetState();
}

class _DeleteAccountSheetState extends State<_DeleteAccountSheet> {
  final _confirm = TextEditingController();
  final _otp = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  String? _error;

  /// The signed-in number without +91; the OTP always goes there.
  String get _mobile =>
      (PhoneAuthSession.phoneNumber ?? '').replaceFirst('+91', '');

  @override
  void dispose() {
    _confirm.dispose();
    _otp.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = PhoneAuthService.signInMessage(error);
          _otp.clear();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendOtp() async {
    if (_confirm.text.trim().toUpperCase() != 'DELETE') {
      setState(() => _error = 'Type DELETE to continue.');
      return;
    }
    if (!PhoneAuthService.isValidIndianMobile(_mobile)) {
      setState(
        () => _error = 'Sign in with your mobile number, then try again.',
      );
      return;
    }
    await _run(() async {
      await PhoneAuthService.instance.sendOtp(mobile: _mobile);
      if (mounted) setState(() => _sent = true);
    });
  }

  Future<void> _delete() async {
    if (!RegExp(r'^\d{4}$').hasMatch(_otp.text.trim())) {
      setState(() => _error = 'Enter the 4-digit OTP.');
      return;
    }
    await _run(() async {
      await PhoneAuthService.instance.deleteAccount(code: _otp.text);
      if (mounted) Navigator.pop(context, true);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: CustomDialog(
      title: const Text('Delete account'),
      canClose: !_busy,
      notice: _error == null
          ? null
          : Text(_error!, style: const TextStyle(color: CustomColors.error)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'This permanently deletes your hotel for every device:\n\n'
            '• Rooms, bookings and OTA bookings\n'
            '• Guests and their ID photos\n'
            '• Bills, payments, expenses and reports\n'
            '• Remaining membership days\n'
            '• Your mobile number login\n\n'
            'It cannot be undone. Save any bills you need first.',
          ),
          const SizedBox(height: 16),
          CustomTextField(
            controller: _confirm,
            label: 'Type DELETE to confirm',
            icon: Icons.warning_amber_rounded,
            enabled: !_busy && !_sent,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
          ),
          if (_sent) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('OTP sent to +91 $_mobile'),
            ),
            CustomTextField(
              controller: _otp,
              label: '4-digit OTP',
              icon: Icons.password_rounded,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(PhoneAuthService.otpLength),
              ],
            ),
          ],
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
      actions: [
        CustomButton.text(
          onPressed: _busy
              ? null
              : _sent
              ? _sendOtp
              : () => Navigator.pop(context, false),
          child: Text(_sent ? 'Resend OTP' : 'Keep my account'),
        ),
        CustomButton.icon(
          onPressed: _busy ? null : (_sent ? _delete : _sendOtp),
          icon: const Icon(Icons.delete_forever_outlined),
          label: Text(_sent ? 'Delete permanently' : 'Send OTP'),
        ),
      ],
    ),
  );
}
