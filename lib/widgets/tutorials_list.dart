import 'package:flutter/material.dart';

import '../services/tutorials_config.dart';
import '../theme/custom_colors.dart';
import 'custom_bottom_sheet.dart';
import 'hotel_ui.dart';
import 'settings_footer.dart';

/// Settings → Tutorials card opens this sheet. Tapping a video opens it on
/// YouTube (the app on phones, a new tab on the website).
Future<void> showTutorialsSheet(BuildContext context) {
  TutorialsService.instance.load();
  return showCustomBottomSheet<void>(
    context: context,
    builder: (_) => CustomDialog(
      title: const Text('Tutorials'),
      content: ValueListenableBuilder<List<Tutorial>>(
        valueListenable: TutorialsService.instance.tutorials,
        builder: (context, items, _) {
          if (items.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: TutorialsService.instance.loaded
                    ? const Text(
                        'Videos coming soon.',
                        style: TextStyle(color: CustomColors.muted),
                      )
                    : const CircularProgressIndicator(),
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '${items.length} video${items.length == 1 ? '' : 's'} · '
                  'Tap a video to watch it on YouTube.',
                  style: const TextStyle(color: CustomColors.muted),
                ),
              ),
              for (var i = 0; i < items.length; i++)
                _TutorialTile(tutorial: items[i], number: i + 1),
            ],
          );
        },
      ),
    ),
  );
}

class _TutorialTile extends StatelessWidget {
  const _TutorialTile({required this.tutorial, required this.number});
  final Tutorial tutorial;
  final int number;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CustomSurface(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => openExternalLink(tutorial.url),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              TutorialThumbnail(tutorial: tutorial, width: 128),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'VIDEO $number',
                      style: const TextStyle(
                        fontSize: 10,
                        letterSpacing: 1,
                        fontWeight: FontWeight.w600,
                        color: CustomColors.muted,
                      ),
                    ),
                    Text(
                      tutorial.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (tutorial.description.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          tutorial.description,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: CustomColors.muted,
                          ),
                        ),
                      ),
                    const SizedBox(height: 4),
                    const Row(
                      children: [
                        Icon(
                          Icons.play_circle_outline_rounded,
                          size: 15,
                          color: Color(0xFFCC0000),
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Watch on YouTube',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFCC0000),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 16:9 YouTube thumbnail with a play badge; a plain tile if it can't load.
class TutorialThumbnail extends StatelessWidget {
  const TutorialThumbnail({
    super.key,
    required this.tutorial,
    required this.width,
  });
  final Tutorial tutorial;
  final double width;

  @override
  Widget build(BuildContext context) {
    final String? thumb = tutorial.thumbnailUrl;
    const placeholder = ColoredBox(
      color: CustomColors.neutralTint,
      child: Center(
        child: Icon(Icons.smart_display_outlined, color: CustomColors.muted),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (thumb == null)
              placeholder
            else
              Image.network(
                thumb,
                fit: BoxFit.cover,
                webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                errorBuilder: (_, _, _) => placeholder,
              ),
            const Center(
              child: CircleAvatar(
                radius: 15,
                backgroundColor: Color(0xCC000000),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
