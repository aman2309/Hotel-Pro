import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../services/hotel_firestore_service.dart';
import '../theme/custom_colors.dart';

/// Full-screen "Ask AI" chat: the owner asks about today's report, booked
/// rooms, collection, balances or expenses. Answers come from the
/// `askHotelAi` Cloud Function, which reads only this hotel's data.
Future<void> showAskAiDialog(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const _AskAiPage()));

class _Msg {
  const _Msg(this.role, this.text, {this.error = false});
  final String role; // user | assistant
  final String text;
  final bool error;
}

class _AskAiPage extends StatefulWidget {
  const _AskAiPage();

  @override
  State<_AskAiPage> createState() => _AskAiPageState();
}

class _AskAiPageState extends State<_AskAiPage> {
  static const _suggestions = [
    'Aaj ka collection kitna hai?',
    'Abhi kitne room booked hain?',
    'Kis room ka balance baaki hai?',
    'Aaj kitne checkout hue?',
    'Is mahine ka total collection aur kharcha?',
    'Kal ki report batao',
    'Room kaise book karein?',
    'Aadhaar scan karke details kaise bharein?',
  ];

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final List<_Msg> _messages = [];
  bool _busy = false;
  int? _remaining;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  });

  Future<void> _ask([String? preset]) async {
    final question = (preset ?? _input.text).trim();
    if (question.isEmpty || _busy) return;
    final history = [
      for (final m in _messages.where((m) => !m.error))
        {'role': m.role, 'text': m.text},
    ];
    _input.clear();
    setState(() {
      _messages.add(_Msg('user', question));
      _busy = true;
    });
    _toBottom();
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
          .httpsCallable(
            'askHotelAi',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 90)),
          )
          .call(<String, dynamic>{
            'businessId': HotelFirestoreService.instance.businessId,
            'question': question,
            'history': history,
          });
      final data = Map<String, dynamic>.from(result.data as Map);
      if (!mounted) return;
      setState(() {
        _messages.add(_Msg('assistant', (data['answer'] ?? '').toString()));
        final left = data['remaining'];
        _remaining = left is num ? left.toInt() : _remaining;
      });
    } on FirebaseFunctionsException catch (error) {
      if (!mounted) return;
      setState(
        () => _messages.add(
          _Msg(
            'assistant',
            error.message ?? 'Could not get an answer. Try again.',
            error: true,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _messages.add(
          const _Msg(
            'assistant',
            'Could not reach AI. Check internet and try again.',
            error: true,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
      _toBottom();
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CustomColors.background,
      appBar: AppBar(
        backgroundColor: CustomColors.background,
        surfaceTintColor: CustomColors.transparent,
        title: const Row(
          children: [
            _AiBadge(size: 30),
            SizedBox(width: 10),
            Text('Ask AI', style: TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          if (_remaining != null)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(
                child: Text(
                  '$_remaining left today',
                  style: const TextStyle(
                    fontSize: 12,
                    color: CustomColors.muted,
                  ),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Expanded(
                  child: _messages.isEmpty ? _welcome() : _chat(),
                ),
                _composer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _welcome() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 30, 20, 20),
    children: [
      const Center(child: _AiBadge(size: 64)),
      const SizedBox(height: 16),
      const Text(
        'Apne hotel ke baare me kuch bhi puchiye',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 6),
      const Text(
        'Aaj ki report, booked rooms, collection, balance, kharcha — ya app '
        'kaise use karein, sab puchiye.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: CustomColors.muted, height: 1.4),
      ),
      const SizedBox(height: 24),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final s in _suggestions)
            ActionChip(
              label: Text(s),
              avatar: const Icon(Icons.auto_awesome_rounded, size: 16),
              onPressed: () => _ask(s),
              backgroundColor: CustomColors.surface,
              side: const BorderSide(color: CustomColors.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
        ],
      ),
    ],
  );

  Widget _chat() => ListView.builder(
    controller: _scroll,
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    itemCount: _messages.length + (_busy ? 1 : 0),
    itemBuilder: (_, i) {
      if (i == _messages.length) return _bubble(null);
      return _bubble(_messages[i]);
    },
  );

  Widget _bubble(_Msg? m) {
    final mine = m?.role == 'user';
    final bg = mine
        ? CustomColors.button
        : m?.error == true
        ? CustomColors.error.withValues(alpha: .08)
        : CustomColors.surface;
    final fg = mine
        ? CustomColors.onButton
        : m?.error == true
        ? CustomColors.error
        : CustomColors.text;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .82,
        ),
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: bg,
          border: mine ? null : Border.all(color: CustomColors.border),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(mine ? 16 : 4),
            bottomRight: Radius.circular(mine ? 4 : 16),
          ),
        ),
        child: m == null
            ? const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Data dekh raha hoon…',
                    style: TextStyle(color: CustomColors.muted),
                  ),
                ],
              )
            : SelectableText(
                m.text,
                style: TextStyle(color: fg, fontSize: 14.5, height: 1.45),
              ),
      ),
    );
  }

  Widget _composer() => Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
    decoration: const BoxDecoration(
      color: CustomColors.background,
      border: Border(top: BorderSide(color: CustomColors.border)),
    ),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: _input,
            focusNode: _focus,
            autofocus: true,
            enabled: !_busy,
            minLines: 1,
            maxLines: 4,
            maxLength: 500,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _ask(),
            decoration: InputDecoration(
              hintText: 'Jaise: aaj ka collection kitna hai?',
              counterText: '',
              filled: true,
              fillColor: CustomColors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: const BorderSide(color: CustomColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: const BorderSide(color: CustomColors.border),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          tooltip: 'Send',
          onPressed: _busy ? null : _ask,
          style: IconButton.styleFrom(
            backgroundColor: CustomColors.button,
            foregroundColor: CustomColors.onButton,
            minimumSize: const Size(48, 48),
          ),
          icon: const Icon(Icons.arrow_upward_rounded),
        ),
      ],
    ),
  );
}

class _AiBadge extends StatelessWidget {
  const _AiBadge({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(size * .3),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF7C4DFF), Color(0xFF00B0FF)],
      ),
    ),
    child: Icon(
      Icons.auto_awesome_rounded,
      color: Colors.white,
      size: size * .55,
    ),
  );
}
