import 'package:flutter/material.dart';

import '../theme/custom_colors.dart';

/// Shows a small "working" card over the screen while [work] runs, e.g.
/// while an ID photo is being read.
Future<T> withBusyOverlay<T>(
  BuildContext context,
  String message,
  Future<T> Function() work,
) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final entry = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: ColoredBox(
        color: const Color(0x66000000),
        child: Center(
          child: Material(
            color: CustomColors.surface,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.6),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    message,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay?.insert(entry);
  try {
    return await work();
  } finally {
    entry.remove();
  }
}
