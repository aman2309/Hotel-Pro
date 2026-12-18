import 'package:flutter/material.dart';

/// Light sweeping placeholder shown while something (like a saved ID photo)
/// is loading.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({super.key, this.child, this.borderRadius = 8});

  final Widget? child;
  final double borderRadius;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color base = dark ? const Color(0xFF2A2D33) : const Color(0xFFE6E8EC);
    final Color shine = dark
        ? const Color(0xFF3A3E46)
        : const Color(0xFFF7F8FA);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final double t = _controller.value * 3 - 1;
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: LinearGradient(
              begin: Alignment(t - 1, -0.3),
              end: Alignment(t + 1, 0.3),
              colors: [base, shine, base],
              stops: const [0.25, 0.5, 0.75],
            ),
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
