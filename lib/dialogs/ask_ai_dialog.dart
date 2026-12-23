import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../services/hotel_data_buffer.dart';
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

  // Voice: answers are read aloud (speaker toggle in the app bar) and
  // questions can be asked with the mic.
  static const _speakKey = 'ask_ai_speak';
  final FlutterTts _tts = FlutterTts();
  final SpeechToText _stt = SpeechToText();
  bool _speak = true;
  bool _sttReady = false;
  bool _listening = false;
  bool _voiceSent = false;
  String? _speaking; // text being read aloud

  @override
  void initState() {
    super.initState();
    _initVoice();
  }

  Future<void> _initVoice() async {
    final prefs = await HotelDataBuffer.getInstance();
    final on = prefs.getBool(_speakKey) ?? true;
    if (mounted) setState(() => _speak = on);
    void done() {
      if (mounted) setState(() => _speaking = null);
    }

    try {
      _tts.setCompletionHandler(done);
      _tts.setCancelHandler(done);
      _tts.setErrorHandler((_) => done());
      await _tts.setSpeechRate(kIsWeb ? 0.7 : 0.35);
      await _tts.setPitch(1.0);
    } catch (_) {}
  }

  Future<void> _toggleSpeak() async {
    final on = !_speak;
    setState(() => _speak = on);
    if (!on) await _stopSpeaking();
    final prefs = await HotelDataBuffer.getInstance();
    await prefs.setBool(_speakKey, on);
  }

  static const _hinglish = {
    'hai', 'hain', 'ka', 'ki', 'ke', 'ko', 'se', 'aur', 'aaj', 'kal', 'abhi',
    'mein', 'nahi', 'nahin', 'kitna', 'kitne', 'kitni', 'liye', 'karo',
    'karein', 'kul', 'baaki', 'hua', 'hue', 'hui', 'aap', 'aapke', 'koi',
    'par', 'tha', 'rupaye',
  };

  /// Hindi letters, or Hindi written in English letters.
  static bool _isHindi(String text) {
    if (text.runes.any((r) => r >= 0x0900 && r <= 0x097F)) return true;
    final words = text.toLowerCase().split(RegExp('[^a-z]+'));
    return words.where(_hinglish.contains).length >= 2;
  }

  static const _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July',
    'August', 'September', 'October', 'November', 'December',
  ];

  /// The answer as it should be read out: amounts and dates in words the
  /// voice says properly, no symbols, and a pause after each line.
  static String _spoken(String text, {required bool hindi}) {
    final rupees = hindi ? 'रुपये' : 'rupees';
    return text
        // 1,25,000 → 125000 (not room lists like 101,102); 500.00 → 500
        .replaceAllMapped(
          RegExp(r'(?<![\d,])\d{1,2}(?:,\d{2})*,\d{3}(?![\d,]*\d)'),
          (m) => m[0]!.replaceAll(',', ''),
        )
        .replaceAll(RegExp(r'(?<=\d)\.00?(?!\d)'), '')
        .replaceAllMapped(
          RegExp(r'(?:₹|\bRs\.?|\bINR)\s*(-?\d+(?:\.\d+)?)', caseSensitive: false),
          (m) => '${m[1]} $rupees',
        )
        .replaceAllMapped(RegExp(r'\b(\d{1,2})[-/](\d{1,2})[-/](\d{4})\b'), (m) {
          final month = int.parse(m[2]!);
          return month < 1 || month > 12
              ? m[0]!
              : '${int.parse(m[1]!)} ${_monthNames[month - 1]} ${m[3]}';
        })
        .replaceAll('%', ' percent')
        .replaceAll('&', hindi ? ' और ' : ' and ')
        // List marks at the start of a line, then markdown and emoji.
        .replaceAll(RegExp(r'^\s*[-•*]\s+', multiLine: true), '')
        .replaceAll(RegExp(r'[*#_`|•→]'), ' ')
        .replaceAll(
          RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]', unicode: true),
          '',
        )
        .replaceAll(RegExp(r'\s+[-–—]\s+'), ', ')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => RegExp(r'[.!?।:,]$').hasMatch(line) ? line : '$line.')
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  final Map<String, Map<String, String>> _voices = {};

  /// The most natural voice this phone or browser has for [locale].
  Future<Map<String, String>?> _bestVoice(String locale) async {
    final known = _voices[locale];
    if (known != null) return known;
    final all = await _tts.getVoices;
    if (all is! List) return null;
    Map<String, String>? best;
    var bestScore = -1;
    for (final v in all.whereType<Map>()) {
      final name = '${v['name'] ?? ''}';
      final tag = '${v['locale'] ?? ''}';
      if (tag.replaceAll('_', '-').toLowerCase() != locale.toLowerCase()) {
        continue;
      }
      if ('${v['features'] ?? ''}'.contains('notInstalled')) continue;
      final n = name.toLowerCase();
      var score = switch ('${v['quality'] ?? ''}') {
        'very high' => 4,
        'high' => 3,
        'normal' => 2,
        _ => 0,
      };
      if (RegExp('natural|neural|premium|enhanced|online').hasMatch(n)) {
        score += 10;
      }
      if (n.contains('google')) score += 5;
      if (n.contains('network')) score += 2;
      if (score > bestScore) {
        bestScore = score;
        best = {'name': name, 'locale': tag};
      }
    }
    if (best != null) _voices[locale] = best;
    return best;
  }

  Future<void> _say(String text) async {
    final hindi = _isHindi(text);
    final clean = _spoken(text, hindi: hindi);
    if (clean.isEmpty) return;
    try {
      await _tts.stop();
      // Hindi and Hinglish: Hindi voice. English: Indian English voice.
      final voice = await _bestVoice(hindi ? 'hi-IN' : 'en-IN');
      await _tts.setLanguage(hindi && voice != null ? 'hi-IN' : 'en-IN');
      if (voice != null) await _tts.setVoice(voice);
      if (mounted) setState(() => _speaking = text);
      await _tts.speak(clean);
    } catch (_) {
      if (mounted) setState(() => _speaking = null);
    }
  }

  Future<void> _stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
    if (mounted) setState(() => _speaking = null);
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _toggleMic() async {
    if (_listening) {
      await _stt.stop();
      return;
    }
    if (_busy) return;
    await _stopSpeaking();
    if (!_sttReady) {
      try {
        _sttReady = await _stt.initialize(
          onStatus: (status) {
            if ((status == 'done' || status == 'notListening') && mounted) {
              setState(() => _listening = false);
              _sendVoice();
            }
          },
          onError: (error) {
            if (!mounted) return;
            setState(() => _listening = false);
            if (error.errorMsg != 'error_no_match' &&
                error.errorMsg != 'error_speech_timeout') {
              _snack('Voice error: ${error.errorMsg}');
            }
          },
        );
      } catch (_) {
        _sttReady = false;
      }
      if (!_sttReady) {
        _snack('Mic is not available. Allow microphone permission and try again.');
        return;
      }
    }
    _input.clear();
    _voiceSent = false;
    setState(() => _listening = true);
    await _stt.listen(
      localeId: kIsWeb ? 'hi-IN' : 'hi_IN',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 3),
      listenOptions: SpeechListenOptions(partialResults: true),
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _input.text = result.recognizedWords;
          _input.selection = TextSelection.collapsed(
            offset: _input.text.length,
          );
        });
        if (result.finalResult) _sendVoice();
      },
    );
  }

  /// Sends what the mic heard, once.
  void _sendVoice() {
    if (_voiceSent || _input.text.trim().isEmpty) return;
    _voiceSent = true;
    _ask();
  }

  @override
  void dispose() {
    _tts.stop();
    _stt.cancel();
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
      final answer = (data['answer'] ?? '').toString();
      setState(() {
        _messages.add(_Msg('assistant', answer));
        final left = data['remaining'];
        _remaining = left is num ? left.toInt() : _remaining;
      });
      if (_speak) _say(answer);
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
      if (!_listening) _focus.requestFocus();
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
              padding: const EdgeInsets.only(right: 4),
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
          IconButton(
            tooltip: _speak ? 'Voice on — tap to mute' : 'Voice off — tap to hear answers',
            onPressed: _toggleSpeak,
            icon: Icon(
              _speak ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              color: _speak ? const Color(0xFF7C4DFF) : CustomColors.muted,
            ),
          ),
          const SizedBox(width: 6),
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
            : mine || m.error
            ? SelectableText(
                m.text,
                style: TextStyle(color: fg, fontSize: 14.5, height: 1.45),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    m.text,
                    style: TextStyle(color: fg, fontSize: 14.5, height: 1.45),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () =>
                          _speaking == m.text ? _stopSpeaking() : _say(m.text),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 6, 2, 0),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _speaking == m.text
                                  ? Icons.stop_circle_rounded
                                  : Icons.volume_up_rounded,
                              size: 18,
                              color: const Color(0xFF7C4DFF),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _speaking == m.text ? 'Stop' : 'Suno',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF7C4DFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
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
              hintText: _listening
                  ? 'Boliye… sun raha hoon'
                  : 'Likhiye ya mic dabakar boliye',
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
          tooltip: _listening ? 'Stop listening' : 'Ask by voice',
          onPressed: _busy ? null : _toggleMic,
          style: IconButton.styleFrom(
            backgroundColor: _listening
                ? CustomColors.error
                : const Color(0xFF7C4DFF),
            foregroundColor: Colors.white,
            minimumSize: const Size(48, 48),
          ),
          icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
        ),
        const SizedBox(width: 6),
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
