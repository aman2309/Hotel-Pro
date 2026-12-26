import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/custom_colors.dart';
import 'hotel_ui.dart';

const String hotelProWebLink = 'https://hotelpro.79folds.com/';
const String hotelProWebLabel = 'hotelpro.79folds.com';
const String privacyPolicyLink =
    'https://hotelpro.79folds.com/privacy-policy.html';
const String developerLink = 'https://79folds.com/';

Future<void> openExternalLink(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

/// Mobile only: points the owner to the web app for laptop use.
class UseOnLaptopCard extends StatelessWidget {
  const UseOnLaptopCard({super.key});

  static const Color _infoTint = Color(0xFFE6F0FB);
  static const Color _info = Color(0xFF2F6FB5);

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: CustomSurface(
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => openExternalLink(hotelProWebLink),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _infoTint,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.laptop_mac_rounded,
                    color: _info,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Use on laptop',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Same login, same data.',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: CustomColors.muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
                        decoration: BoxDecoration(
                          color: CustomColors.fieldBackground,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: CustomColors.border),
                        ),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                hotelProWebLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: CustomColors.primary,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Copy link',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.copy_rounded, size: 18),
                              onPressed: () async {
                                await Clipboard.setData(
                                  const ClipboardData(text: hotelProWebLink),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Link copied')),
                                );
                              },
                            ),
                          ],
                        ),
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
}

/// "Hotel Pro · v1.x" with the developer credit under it.
class AppCreditFooter extends StatefulWidget {
  const AppCreditFooter({super.key});

  @override
  State<AppCreditFooter> createState() => _AppCreditFooterState();
}

class _AppCreditFooterState extends State<AppCreditFooter> {
  late final TapGestureRecognizer _link = TapGestureRecognizer()
    ..onTap = () => openExternalLink(developerLink);
  String _version = '';

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform()
        .then((info) {
          if (mounted) setState(() => _version = info.version);
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18),
    child: Column(
      children: [
        Text(
          _version.isEmpty ? 'Hotel Pro' : 'Hotel Pro · v$_version',
          style: const TextStyle(fontSize: 12.5, color: CustomColors.muted),
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            style: const TextStyle(fontSize: 11.5, color: CustomColors.muted),
            children: [
              const TextSpan(text: 'Designed and developed by '),
              TextSpan(
                text: '79folds',
                recognizer: _link,
                style: const TextStyle(
                  color: CustomColors.primary,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                ),
              ),
            ],
          ),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}
