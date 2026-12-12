import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme/app_theme.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'admin_console.dart';
import '../app_navigator.dart';
import '../screens/cloud_gate.dart';
import '../widgets/hotel_setup_form.dart';
import '../services/phone_auth_service.dart';
import '../widgets/phone_otp_form.dart';

/// Each web site serves exactly one portal: hotel owners (mobile OTP) or
/// the super admin console (email + password). Chosen at build time with
/// `--dart-define=WEB_PORTAL=superadmin`; anything else is the hotel site.
enum WebPortal {
  hotel,
  superAdmin;

  static WebPortal fromEnvironment() =>
      const String.fromEnvironment('WEB_PORTAL') == 'superadmin'
      ? WebPortal.superAdmin
      : WebPortal.hotel;
}

class HotelAdminApp extends StatelessWidget {
  const HotelAdminApp({super.key, this.portal = WebPortal.hotel});
  final WebPortal portal;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: portal == WebPortal.superAdmin ? 'Hotel Pro Admin' : 'Hotel Pro',
    navigatorKey: appNavigatorKey,
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light,
    home: _AdminGate(portal: portal),
  );
}

class _AdminGate extends StatelessWidget {
  const _AdminGate({required this.portal});
  final WebPortal portal;
  bool get _hotel => portal == WebPortal.hotel;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: PhoneAuthService.instance.signingIn,
    builder: (context, signingIn, _) => StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) => _route(context, snapshot, signingIn),
    ),
  );

  Widget _route(
    BuildContext context,
    AsyncSnapshot<User?> snapshot,
    bool signingIn,
  ) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // While an OTP login maps its hotel the form stays, so a rejected
    // number keeps its message on screen.
    if (snapshot.data == null || (_hotel && signingIn)) {
      // The form stays mounted (so a rejected number keeps its message);
      // while the OTP is checked and the hotel loads, a loader covers it.
      return Stack(
        fit: StackFit.expand,
        children: [
          AdminLogin(key: const ValueKey('portal-login'), hotelMode: _hotel),
          if (_hotel && signingIn)
            ValueListenableBuilder<bool>(
              valueListenable: PhoneAuthService.instance.needsSetup,
              builder: (context, setup, _) => setup
                  ? const Positioned.fill(child: HotelSetupForm())
                  : const _SigningInOverlay(),
            ),
        ],
      );
    }
    return FutureBuilder<IdTokenResult>(
      future: snapshot.data!.getIdTokenResult(true),
      builder: (context, token) {
        if (token.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (token.hasError) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Could not verify access. Check your connection and sign in again.',
                  ),
                  TextButton(
                    onPressed: () => FirebaseAuth.instance.signOut(),
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          );
        }
        final isAdmin = token.data?.claims?['admin'] == true;
        if (_hotel && isAdmin) {
          return const _WrongPortal(
            'This is the hotel login. Super admin uses the separate admin website.',
          );
        }
        if (!_hotel && !isAdmin) {
          return const _WrongPortal(
            'This account does not have admin access. Hotel owners log in on the hotel website with their mobile number.',
          );
        }
        if (_hotel) {
          return CloudGate(
            key: ValueKey(snapshot.data!.uid),
            firebaseReady: true,
          );
        }
        return AdminConsole(
          onSignOut: () => FirebaseAuth.instance.signOut(),
          email: snapshot.data!.email ?? 'Admin',
        );
      },
    );
  }
}

class _SigningInOverlay extends StatelessWidget {
  const _SigningInOverlay();
  @override
  Widget build(BuildContext context) => const Positioned.fill(
    child: ColoredBox(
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
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 4),
            Text(
              'Opening your hotel',
              style: TextStyle(fontSize: 12, color: CustomColors.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

class _WrongPortal extends StatelessWidget {
  const _WrongPortal(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => FirebaseAuth.instance.signOut(),
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    ),
  );
}

class AdminLogin extends StatefulWidget {
  const AdminLogin({
    super.key,
    this.signIn,
    this.hotelMode = false,
    this.phoneService,
  });

  /// true: hotel owner OTP login. false: super admin email + password.
  final bool hotelMode;

  /// Super admin email/password sign-in override (tests).
  final Future<void> Function(String email, String password)? signIn;

  /// Hotel owner OTP service override (tests).
  final PhoneAuthService? phoneService;
  @override
  State<AdminLogin> createState() => _AdminLoginState();
}

class _AdminLoginState extends State<AdminLogin> {
  final _email = TextEditingController(), _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _busy = false, _visible = false;
  String? _error;
  bool get _hotelMode => widget.hotelMode;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_busy) return;
    if (!_email.text.trim().contains('@') || _password.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.signIn != null) {
        await widget.signIn!(_email.text.trim(), _password.text);
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.code == 'too-many-requests'
              ? 'Too many attempts. Try again later.'
              : 'Email or password is incorrect.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not sign in. Check internet and retry.');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_error != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _passwordFocus.requestFocus();
            _password.selection = TextSelection(
              baseOffset: 0,
              extentOffset: _password.text.length,
            );
          });
        }
      }
    }
  }

  static const List<(IconData, String, String)> _features = [
    (
      Icons.space_dashboard_rounded,
      'Every room at a glance',
      'Live status, bookings and timers',
    ),
    (
      Icons.badge_rounded,
      'Guests saved with ID photos',
      'Enter a number, details fill in',
    ),
    (
      Icons.receipt_long_rounded,
      'Bills, slips and reports',
      'Print or share in one tap',
    ),
  ];

  Widget _brandPanel({required bool compact}) => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [CustomColors.splashStart, Color(0xFF2E3038)],
      ),
    ),
    child: Stack(
      children: [
        Positioned(
          right: -90,
          top: -90,
          child: Container(
            width: 280,
            height: 280,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x14FFFFFF), width: 40),
            ),
          ),
        ),
        Positioned(
          left: -60,
          bottom: -80,
          child: Container(
            width: 220,
            height: 220,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0x0AFFFFFF),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 24 : 56,
            compact ? 28 : 56,
            compact ? 24 : 56,
            compact ? 56 : 40,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            children: [
              Row(
                children: [
                  const AppIcon(
                    size: 44,
                    radius: 12,
                    color: CustomColors.onButton,
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Hotel Pro',
                        style: TextStyle(
                          color: CustomColors.onButton,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _hotelMode ? 'HOTEL WORKSPACE' : 'ADMIN WORKSPACE',
                        style: const TextStyle(
                          color: Color(0x99FFFFFF),
                          fontSize: 9,
                          letterSpacing: 2,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (!compact) const Spacer(),
              SizedBox(height: compact ? 22 : 0),
              Text(
                _hotelMode
                    ? 'Run your hotel,\nbeautifully simple.'
                    : 'Every hotel,\none control room.',
                style: TextStyle(
                  color: CustomColors.onButton,
                  fontSize: compact ? 24 : 40,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.8,
                ),
              ),
              if (!compact) ...[
                const SizedBox(height: 14),
                Text(
                  _hotelMode
                      ? 'Bookings, guests, bills and reports — on your phone and laptop.'
                      : 'Hotels, memberships, license keys and revenue in one place.',
                  style: const TextStyle(
                    color: Color(0xB3FFFFFF),
                    fontSize: 15,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 36),
                if (_hotelMode)
                  for (final f in _features)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: const Color(0x14FFFFFF),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0x1FFFFFFF),
                              ),
                            ),
                            child: Icon(
                              f.$1,
                              color: CustomColors.onButton,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                f.$2,
                                style: const TextStyle(
                                  color: CustomColors.onButton,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                f.$3,
                                style: const TextStyle(
                                  color: Color(0x99FFFFFF),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                const Spacer(),
                const Text(
                  'Designed and developed by 79folds',
                  style: TextStyle(color: Color(0x80FFFFFF), fontSize: 11),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  Widget _form() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        _hotelMode ? 'Welcome to Hotel Pro' : 'Admin sign in',
        style: const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -.6,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        _hotelMode
            ? 'Enter your mobile number. New here? We will set up your hotel right after the OTP.'
            : 'Restricted area. Authorised admins only.',
        style: const TextStyle(color: CustomColors.muted, height: 1.45),
      ),
      const SizedBox(height: 28),
      AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_hotelMode) ...[
              PhoneOtpForm(
                isSignup: false,
                service: widget.phoneService,
                onBusyChanged: (busy) => setState(() => _busy = busy),
              ),
            ] else ...[
              CustomTextField(
                controller: _email,
                label: 'Admin email',
                icon: Icons.alternate_email_rounded,
                keyboardType: TextInputType.emailAddress,
                enabled: !_busy,
                autofillHints: const [AutofillHints.username],
              ),
              CustomTextField(
                controller: _password,
                focusNode: _passwordFocus,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                label: 'Password',
                icon: Icons.lock_outline_rounded,
                enabled: !_busy,
                obscureText: !_visible,
                onToggleVisibility: () => setState(() => _visible = !_visible),
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _login(),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: CustomColors.error),
                  ),
                ),
              CustomButton(
                onPressed: _busy ? null : _login,
                child: Text(_busy ? 'Signing in…' : 'Sign in'),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 26),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.verified_user_outlined,
            size: 14,
            color: CustomColors.muted,
          ),
          const SizedBox(width: 6),
          Text(
            _hotelMode
                ? 'Secure OTP login · Your data stays private'
                : 'Private admin access',
            style: const TextStyle(fontSize: 12, color: CustomColors.muted),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final bool wide = MediaQuery.sizeOf(context).width >= 900;
    if (wide) {
      return Scaffold(
        backgroundColor: CustomColors.surface,
        body: Row(
          children: [
            Expanded(flex: 5, child: _brandPanel(compact: false)),
            Expanded(
              flex: 4,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(40),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: _form(),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      backgroundColor: CustomColors.background,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SafeArea(bottom: false, child: _brandPanel(compact: true)),
            Transform.translate(
              offset: const Offset(0, -28),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: CustomSurface(
                      padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
                      child: _form(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
