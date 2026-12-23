import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import 'admin_dialog.dart';
import 'admin_widgets.dart';

// Same limits as firestore.rules and cloud/functions/hotel_ai.js.
const _maxAnswers = 100;
const _maxQuestion = 300;
const _maxAnswer = 1000;

/// A question and answer Ask AI must use. Stored in `appConfig/aiAnswers`.
class _AiAnswer {
  const _AiAnswer({
    required this.id,
    required this.question,
    required this.answer,
    this.enabled = true,
  });
  final String id, question, answer;
  final bool enabled;

  static _AiAnswer? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final question = '${raw['question'] ?? ''}'.trim();
    final answer = '${raw['answer'] ?? ''}'.trim();
    if (id.isEmpty || question.isEmpty || answer.isEmpty) return null;
    return _AiAnswer(
      id: id,
      question: question,
      answer: answer,
      enabled: raw['enabled'] != false,
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'question': question,
    'answer': answer,
    'enabled': enabled,
  };
}

/// Super admin: questions and answers Ask AI uses for every hotel.
class AdminAiAnswersPage extends StatefulWidget {
  const AdminAiAnswersPage({super.key});

  @override
  State<AdminAiAnswersPage> createState() => _AdminAiAnswersPageState();
}

class _AdminAiAnswersPageState extends State<AdminAiAnswersPage> {
  final _search = TextEditingController();
  // Null until loaded, so a failed load can never overwrite saved answers.
  List<_AiAnswer>? _items;
  bool _loading = true, _saving = false;
  String? _error, _notice;

  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('appConfig').doc('aiAnswers');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snap = await _ref
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 15));
      final items = snap.data()?['items'];
      _items = items is List
          ? items.map(_AiAnswer.fromMap).whereType<_AiAnswer>().toList()
          : <_AiAnswer>[];
    } catch (error) {
      debugPrint('[ADMIN_AI_ANSWERS] load failed: $error');
      _error = 'Could not load answers. Check internet and try again.';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save(List<_AiAnswer> items, String done) async {
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await _ref
          .set({
            'items': items.map((a) => a.toMap()).toList(),
            'updatedAt': FieldValue.serverTimestamp(),
          })
          .timeout(const Duration(seconds: 20));
      if (mounted) {
        setState(() {
          _items = items;
          _notice = done;
        });
      }
    } catch (error) {
      debugPrint('[ADMIN_AI_ANSWERS] save failed: $error');
      if (mounted) {
        setState(() => _error = 'Could not save. Check internet and try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([_AiAnswer? old]) async {
    final result = await showAdminDialog<_AiAnswer>(
      context: context,
      builder: (_) => _AnswerDialog(old: old),
    );
    if (result == null || !mounted) return;
    await _save(
      old == null
          ? [result, ..._items!]
          : [for (final a in _items!) a.id == result.id ? result : a],
      old == null ? 'Answer added.' : 'Answer updated.',
    );
  }

  Future<void> _delete(_AiAnswer a) async {
    final ok = await showAdminDialog<bool>(
      context: context,
      builder: (dialogContext) => AdminDialog(
        title: const Text('Delete this answer?'),
        content: Text('Ask AI will stop using the answer to "${a.question}".'),
        actions: [
          CustomButton.text(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          CustomButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Delete answer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _save([
      for (final x in _items!)
        if (x.id != a.id) x,
    ], 'Answer deleted.');
  }

  Widget _tile(_AiAnswer a) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CustomSurface(
      padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.question,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: a.enabled ? CustomColors.text : CustomColors.muted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  a.answer,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: CustomColors.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: a.enabled ? 'On: Ask AI uses this' : 'Off',
            child: Switch(
              value: a.enabled,
              onChanged: _saving
                  ? null
                  : (on) => _save([
                      for (final x in _items!)
                        x.id == a.id
                            ? _AiAnswer(
                                id: a.id,
                                question: a.question,
                                answer: a.answer,
                                enabled: on,
                              )
                            : x,
                    ], on ? 'Answer turned on.' : 'Answer turned off.'),
            ),
          ),
          IconButton(
            tooltip: 'Edit answer',
            onPressed: _saving ? null : () => _edit(a),
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
          IconButton(
            tooltip: 'Delete answer',
            onPressed: _saving ? null : () => _delete(a),
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 20,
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
    final items = _items;
    final q = _search.text.trim().toLowerCase();
    final shown = [
      for (final a in items ?? const <_AiAnswer>[])
        if (q.isEmpty ||
            a.question.toLowerCase().contains(q) ||
            a.answer.toLowerCase().contains(q))
          a,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdminSectionTitle(
          'AI answers',
          subtitle:
              'Ask AI uses these answers for every hotel · '
              '${items?.length ?? 0} of $_maxAnswers',
          action: items == null
              ? CustomButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                )
              : CustomButton.icon(
                  onPressed: _saving || items.length >= _maxAnswers
                      ? null
                      : () => _edit(),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add question'),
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
        if (items != null) ...[
          if (items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: CustomTextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Search question or answer',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
              ),
            ),
          if (items.isEmpty)
            const AdminCard(
              child: Text(
                'No answers yet. Add a question hotels ask and the answer '
                'Ask AI should give.',
              ),
            )
          else if (shown.isEmpty)
            const AdminCard(child: Text('No answer matches your search.'))
          else
            for (final a in shown) _tile(a),
        ],
      ],
    );
  }
}

class _AnswerDialog extends StatefulWidget {
  const _AnswerDialog({this.old});
  final _AiAnswer? old;

  @override
  State<_AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<_AnswerDialog> {
  late final _question = TextEditingController(text: widget.old?.question);
  late final _answer = TextEditingController(text: widget.old?.answer);
  String? _error;

  @override
  void dispose() {
    _question.dispose();
    _answer.dispose();
    super.dispose();
  }

  void _submit() {
    final question = _question.text.trim();
    final answer = _answer.text.trim();
    final error = question.isEmpty
        ? 'Enter the question.'
        : answer.isEmpty
        ? 'Enter the answer.'
        : question.length > _maxQuestion
        ? 'Question is too long: ${question.length} of $_maxQuestion letters.'
        : answer.length > _maxAnswer
        ? 'Answer is too long: ${answer.length} of $_maxAnswer letters.'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(
      context,
      _AiAnswer(
        id: widget.old?.id ?? 'a${DateTime.now().millisecondsSinceEpoch}',
        question: question,
        answer: answer,
        enabled: widget.old?.enabled ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AdminDialog(
    title: Text(widget.old == null ? 'Add question' : 'Edit answer'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomTextField(
          controller: _question,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Question',
            hintText: 'e.g. Membership kaise renew karein?',
          ),
        ),
        const SizedBox(height: 14),
        CustomTextField(
          controller: _answer,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(
            labelText: 'Answer Ask AI should give',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'All hotels see this. Do not write private details here.',
          style: TextStyle(fontSize: 12, color: CustomColors.muted),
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
        label: Text(widget.old == null ? 'Add answer' : 'Save answer'),
      ),
    ],
  );
}
