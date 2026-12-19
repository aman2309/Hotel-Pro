import '../theme/custom_colors.dart';
import '../widgets/app_icon.dart';
import 'package:flutter/material.dart';

/// Branded launch transition; the destination starts its normal session checks.
///
/// The destination is mounted underneath immediately so the login/cloud read
/// runs while the splash animation plays instead of after it.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.destination});
  final Widget destination;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..forward();
  bool _finished = false;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (mounted) setState(() => _finished = true);
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.destination,
        if (!_hidden)
          Positioned.fill(
            child: AbsorbPointer(
              child: AnimatedOpacity(
                opacity: _finished ? 0 : 1,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
                onEnd: () {
                  if (_finished && mounted) setState(() => _hidden = true);
                },
                child: _SplashBody(animation: _animation),
              ),
            ),
          ),
      ],
    );
  }
}

class _SplashBody extends StatelessWidget {
  const _SplashBody({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    return Scaffold(
      backgroundColor: CustomColors.splashStart,
      body: SafeArea(
        child: SizedBox.expand(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Spacer(),
              FadeTransition(
                opacity: fade,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, .04),
                    end: Offset.zero,
                  ).animate(fade),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x40000000),
                              blurRadius: 24,
                              offset: Offset(0, 10),
                            ),
                          ],
                        ),
                        child: const AppIcon(size: 88, radius: 22),
                      ),
                      const SizedBox(height: 22),
                      const Text(
                        'Hotel Pro',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.3,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Hotel management',
                        style: TextStyle(
                          color: Color(0x99FFFFFF),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0x80FFFFFF),
                ),
              ),
              const SizedBox(height: 28),
              const Text(
                'by 79folds',
                style: TextStyle(
                  color: Color(0x66FFFFFF),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 22),
            ],
          ),
        ),
      ),
    );
  }
}
