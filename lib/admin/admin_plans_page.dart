import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/membership_config.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'admin_dialog.dart';
import 'admin_widgets.dart';

/// Super admin: add, edit and delete membership plans, and change the
/// support email and phone shown in the hotel app's Contact us.
class AdminPlansPage extends StatefulWidget {
  const AdminPlansPage({super.key});

  @override
  State<AdminPlansPage> createState() => _AdminPlansPageState();
}

class _AdminPlansPageState extends State<AdminPlansPage> {
  final _service = MembershipConfigService.instance;
  final _email = TextEditingController();
  final _phone = TextEditingController();
  bool _loading = true, _saving = false;
  String? _error, _notice;

  MembershipConfig get _config => _service.config.value;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final config = await _service.load();
    if (!mounted) return;
    _email.text = config.contactEmail;
    _phone.text = config.contactPhone;
    setState(() => _loading = false);
  }

  Future<bool> _save(MembershipConfig next, String done) async {
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await _service.save(next);
      if (mounted) setState(() => _notice = done);
      return true;
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not save. Check internet and try again.');
      }
      debugPrint('[ADMIN_PLANS] save failed: $error');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editPlan([MembershipPlan? plan]) async {
    final result = await showAdminDialog<MembershipPlan>(
      context: context,
      builder: (_) => _PlanDialog(plan: plan),
    );
    if (result == null) return;
    final plans = [..._config.plans];
    final index = plans.indexWhere((p) => p.id == result.id);
    if (index >= 0) {
      plans[index] = result;
    } else {
      plans.add(result);
    }
    plans.sort((a, b) => a.months.compareTo(b.months));
    await _save(
      _config.copyWith(plans: plans),
      plan == null ? 'Plan added.' : 'Plan updated.',
    );
  }

  Future<void> _deletePlan(MembershipPlan plan) async {
    final ok = await showAdminDialog<bool>(
      context: context,
      builder: (dialogContext) => AdminDialog(
        title: const Text('Delete plan?'),
        content: Text(
          '"${plan.label}" will no longer be shown to hotels or offered for new '
          'license keys. Keys already issued keep working.',
        ),
        actions: [
          CustomButton.text(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          CustomButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Delete plan'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _save(
      _config.copyWith(
        plans: _config.plans.where((p) => p.id != plan.id).toList(),
      ),
      'Plan deleted.',
    );
  }

  Future<void> _saveContact() async {
    final email = _email.text.trim();
    final phone = _phone.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email.');
      return;
    }
    if (phone.replaceAll(RegExp(r'\D'), '').length < 10) {
      setState(() => _error = 'Enter a valid phone number.');
      return;
    }
    await _save(
      _config.copyWith(contactEmail: email, contactPhone: phone),
      'Contact details saved.',
    );
  }

  Widget _planTile(MembershipPlan plan) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CustomSurface(
      padding: const EdgeInsets.fromLTRB(18, 14, 8, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plan.label,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatPlanPrice(plan.amount)} · ${planDurationLabel(plan.months)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: CustomColors.primary,
                  ),
                ),
                if (plan.description.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      plan.description,
                      style: const TextStyle(
                        fontSize: 12,
                        color: CustomColors.muted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit plan',
            onPressed: _saving ? null : () => _editPlan(plan),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'Delete plan',
            onPressed: _saving ? null : () => _deletePlan(plan),
            icon: const Icon(
              Icons.delete_outline_rounded,
              color: CustomColors.error,
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(70),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final plans = _config.plans;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdminSectionTitle(
          'Membership plans',
          subtitle: 'Shown in the hotel app and website under Settings',
          action: CustomButton.icon(
            onPressed: _saving ? null : () => _editPlan(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add plan'),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              style: const TextStyle(color: CustomColors.error),
            ),
          ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _notice!,
              style: const TextStyle(color: CustomColors.available),
            ),
          ),
        if (plans.isEmpty)
          const AdminCard(
            child: Text('No plans yet. Add a plan so hotels can see it.'),
          )
        else
          for (final p in plans) _planTile(p),
        const SizedBox(height: 24),
        const AdminSectionTitle(
          'Contact us',
          subtitle: 'Shown when a hotel taps a plan or Contact us',
        ),
        AdminCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CustomTextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Support email',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              ),
              const SizedBox(height: 14),
              CustomTextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Support phone number',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: CustomButton.icon(
                  onPressed: _saving ? null : _saveContact,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving…' : 'Save contact'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlanDialog extends StatefulWidget {
  const _PlanDialog({this.plan});
  final MembershipPlan? plan;

  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  late final _label = TextEditingController(text: widget.plan?.label ?? '');
  late final _months = TextEditingController(
    text: widget.plan == null ? '' : '${widget.plan!.months}',
  );
  late final _amount = TextEditingController(
    text: widget.plan == null ? '' : '${widget.plan!.amount}',
  );
  late final _description = TextEditingController(
    text: widget.plan?.description ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _months.dispose();
    _amount.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    final label = _label.text.trim();
    final months = int.tryParse(_months.text.trim());
    final amount = int.tryParse(_amount.text.trim());
    if (label.isEmpty) {
      setState(() => _error = 'Enter a plan name.');
      return;
    }
    if (months == null || months < 1 || months > 120) {
      setState(() => _error = 'Duration must be 1 to 120 months.');
      return;
    }
    if (amount == null || amount < 0 || amount > 10000000) {
      setState(() => _error = 'Enter a valid price in rupees.');
      return;
    }
    Navigator.pop(
      context,
      MembershipPlan(
        id: widget.plan?.id ?? 'p${DateTime.now().millisecondsSinceEpoch}',
        label: label.length > 60 ? label.substring(0, 60) : label,
        months: months,
        amount: amount,
        description: _description.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AdminDialog(
    title: Text(widget.plan == null ? 'Add plan' : 'Edit plan'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomTextField(
          controller: _label,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Plan name',
            hintText: 'e.g. 6 months',
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: CustomTextField(
                controller: _months,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Duration (months)',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CustomTextField(
                controller: _amount,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Price (₹)',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        CustomTextField(
          controller: _description,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Short description (optional)',
            hintText: 'e.g. Best value · save ₹2,000',
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              style: const TextStyle(color: CustomColors.error),
            ),
          ),
      ],
    ),
    actions: [
      CustomButton.icon(
        onPressed: _submit,
        icon: const Icon(Icons.check_rounded),
        label: Text(widget.plan == null ? 'Add plan' : 'Save plan'),
      ),
    ],
  );
}
