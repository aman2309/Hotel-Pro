import 'package:flutter/material.dart';

import '../dialogs/contact_us_dialog.dart';
import '../services/membership_config.dart';
import '../theme/custom_colors.dart';
import 'custom_bottom_sheet.dart';
import 'hotel_ui.dart';

/// Settings → Membership plans card opens this sheet.
Future<void> showMembershipPlansSheet(BuildContext context) =>
    showCustomBottomSheet<void>(
      context: context,
      builder: (_) => const CustomDialog(
        title: Text('Membership plans'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Tap a plan to contact us. We will send your license key.',
                style: TextStyle(color: CustomColors.muted),
              ),
            ),
            MembershipPlansList(),
            Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                '* All prices are exclusive of GST. GST will be charged extra.',
                style: TextStyle(fontSize: 12, color: CustomColors.muted),
              ),
            ),
          ],
        ),
      ),
    );

/// Settings → Membership plans. Plans are set by the super admin; tapping
/// one opens Contact us (plans are bought through support).
class MembershipPlansList extends StatefulWidget {
  const MembershipPlansList({super.key});

  @override
  State<MembershipPlansList> createState() => _MembershipPlansListState();
}

class _MembershipPlansListState extends State<MembershipPlansList> {
  @override
  void initState() {
    super.initState();
    MembershipConfigService.instance.load();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<MembershipConfig>(
        valueListenable: MembershipConfigService.instance.config,
        builder: (context, config, _) {
          if (config.plans.isEmpty) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CustomSurface(
                padding: const EdgeInsets.all(16),
                child: InkWell(
                  onTap: () => showContactUsDialog(context),
                  child: const Text(
                    'Contact us for membership plans.',
                    style: TextStyle(color: CustomColors.muted),
                  ),
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final plan in config.plans) _tile(context, plan)],
          );
        },
      );

  Widget _tile(BuildContext context, MembershipPlan plan) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: CustomSurface(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => showContactUsDialog(context, plan: plan),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: CustomColors.neutralTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.workspace_premium_outlined,
                  color: CustomColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.label,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      plan.description.isEmpty
                          ? planDurationLabel(plan.months)
                          : '${planDurationLabel(plan.months)} · ${plan.description}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: CustomColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatPlanPrice(plan.amount),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: CustomColors.primary,
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 18),
            ],
          ),
        ),
      ),
    ),
  );
}
