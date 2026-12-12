import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/membership_config.dart';
import '../theme/custom_colors.dart';
import '../widgets/app_toast.dart';
import '../widgets/custom_bottom_sheet.dart';
import '../widgets/custom_dialog.dart';

/// Contact sheet. Email and phone come from the super admin panel
/// (Plans & contact); [plan] is set when opened from a membership plan.
Future<void> showContactUsDialog(BuildContext context, {MembershipPlan? plan}) {
  // Show the last known details at once and refresh them in the background.
  MembershipConfigService.instance.load();
  return showCustomBottomSheet<void>(
    context: context,
    builder: (context) => ValueListenableBuilder<MembershipConfig>(
      valueListenable: MembershipConfigService.instance.config,
      builder: (context, config, _) => CustomDialog(
        title: Text(plan == null ? 'Contact us' : 'Get ${plan.label} plan'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                plan == null
                    ? 'Need help with Hotel Pro? Reach us here. Tap to copy.'
                    : '${plan.label} · ${formatPlanPrice(plan.amount)} '
                          '+ GST. '
                          'Contact us to buy this plan; we will send your '
                          'license key. Tap to copy.',
                style: const TextStyle(color: CustomColors.muted),
              ),
            ),
            for (final c in [
              ('Email', config.contactEmail, Icons.email_outlined),
              ('Mobile number', config.contactPhone, Icons.phone_outlined),
            ])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(c.$3, color: CustomColors.primary),
                title: Text(c.$1),
                subtitle: SelectableText(c.$2),
                trailing: const Icon(Icons.copy_rounded, size: 18),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: c.$2));
                  if (context.mounted) {
                    showAppToast(context, '${c.$1} copied', error: false);
                  }
                },
              ),
          ],
        ),
      ),
    ),
  );
}
