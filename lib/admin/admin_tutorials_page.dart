import 'package:flutter/material.dart';

import '../services/tutorials_config.dart';
import '../theme/custom_colors.dart';
import '../widgets/hotel_ui.dart';
import '../widgets/settings_footer.dart';
import '../widgets/tutorials_list.dart';
import 'admin_dialog.dart';
import 'admin_widgets.dart';

/// Super admin: YouTube tutorials shown to hotels in Settings → Tutorials.
class AdminTutorialsPage extends StatefulWidget {
  const AdminTutorialsPage({super.key});

  @override
  State<AdminTutorialsPage> createState() => _AdminTutorialsPageState();
}

class _AdminTutorialsPageState extends State<AdminTutorialsPage> {
  final _service = TutorialsService.instance;
  bool _loading = true, _saving = false;
  String? _error, _notice;

  @override
  void initState() {
    super.initState();
    _service.load().whenComplete(() {
      if (mounted) setState(() => _loading = false);
    });
  }

  Future<void> _save(List<Tutorial> items, String done) async {
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await _service.save(items);
      if (mounted) setState(() => _notice = done);
    } catch (error) {
      debugPrint('[ADMIN_TUTORIALS] save failed: $error');
      if (mounted) {
        setState(() => _error = 'Could not save. Check internet and try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([Tutorial? tutorial]) async {
    final result = await showAdminDialog<Tutorial>(
      context: context,
      builder: (_) => _TutorialDialog(tutorial: tutorial),
    );
    if (result == null) return;
    final items = [..._service.tutorials.value];
    final index = items.indexWhere((t) => t.id == result.id);
    if (index >= 0) {
      items[index] = result;
    } else {
      items.add(result);
    }
    await _save(items, tutorial == null ? 'Video added.' : 'Video updated.');
  }

  Future<void> _delete(Tutorial tutorial) async {
    final ok = await showAdminDialog<bool>(
      context: context,
      builder: (dialogContext) => AdminDialog(
        title: const Text('Delete video?'),
        content: Text('"${tutorial.title}" will no longer show to hotels.'),
        actions: [
          CustomButton.text(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          CustomButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Delete video'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _save(
      _service.tutorials.value.where((t) => t.id != tutorial.id).toList(),
      'Video deleted.',
    );
  }

  Future<void> _move(int index, int delta) async {
    final items = [..._service.tutorials.value];
    final target = index + delta;
    if (target < 0 || target >= items.length) return;
    final item = items.removeAt(index);
    items.insert(target, item);
    await _save(items, 'Order updated.');
  }

  Widget _tile(Tutorial t, int index, int count) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CustomSurface(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        children: [
          TutorialThumbnail(tutorial: t, width: 112),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (t.description.isNotEmpty)
                  Text(
                    t.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CustomColors.muted,
                    ),
                  ),
                Text(
                  t.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: CustomColors.muted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Move up',
            onPressed: _saving || index == 0 ? null : () => _move(index, -1),
            icon: const Icon(Icons.arrow_upward_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Move down',
            onPressed: _saving || index == count - 1
                ? null
                : () => _move(index, 1),
            icon: const Icon(Icons.arrow_downward_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Open on YouTube',
            onPressed: () => openExternalLink(t.url),
            icon: const Icon(Icons.open_in_new_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Edit video',
            onPressed: _saving ? null : () => _edit(t),
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
          IconButton(
            tooltip: 'Delete video',
            onPressed: _saving ? null : () => _delete(t),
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
    return ValueListenableBuilder<List<Tutorial>>(
      valueListenable: _service.tutorials,
      builder: (context, items, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminSectionTitle(
            'Tutorials',
            subtitle: 'YouTube videos shown in the hotel app and website',
            action: CustomButton.icon(
              onPressed: _saving ? null : () => _edit(),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add video'),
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
          if (items.isEmpty)
            const AdminCard(
              child: Text('No videos yet. Add a YouTube link to get started.'),
            )
          else
            for (var i = 0; i < items.length; i++)
              _tile(items[i], i, items.length),
        ],
      ),
    );
  }
}

class _TutorialDialog extends StatefulWidget {
  const _TutorialDialog({this.tutorial});
  final Tutorial? tutorial;

  @override
  State<_TutorialDialog> createState() => _TutorialDialogState();
}

class _TutorialDialogState extends State<_TutorialDialog> {
  late final _title = TextEditingController(text: widget.tutorial?.title);
  late final _url = TextEditingController(text: widget.tutorial?.url);
  late final _description = TextEditingController(
    text: widget.tutorial?.description,
  );
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _title.text.trim();
    final url = _url.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Enter a title.');
      return;
    }
    if (youtubeVideoId(url) == null) {
      setState(
        () => _error =
            'Paste a YouTube video link, e.g. https://youtu.be/abc123XYZ00',
      );
      return;
    }
    Navigator.pop(
      context,
      Tutorial(
        id: widget.tutorial?.id ?? 't${DateTime.now().millisecondsSinceEpoch}',
        title: title.length > 100 ? title.substring(0, 100) : title,
        url: url,
        description: _description.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AdminDialog(
    title: Text(widget.tutorial == null ? 'Add video' : 'Edit video'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomTextField(
          controller: _title,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Title',
            hintText: 'e.g. How to book a room',
          ),
        ),
        const SizedBox(height: 14),
        CustomTextField(
          controller: _url,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'YouTube link',
            hintText: 'https://youtu.be/…',
            prefixIcon: Icon(Icons.smart_display_outlined),
          ),
        ),
        const SizedBox(height: 14),
        CustomTextField(
          controller: _description,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Short description (optional)',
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
        label: Text(widget.tutorial == null ? 'Add video' : 'Save video'),
      ),
    ],
  );
}
