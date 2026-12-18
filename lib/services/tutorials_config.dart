import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// A YouTube tutorial the super admin adds; hotels see it in Settings →
/// Tutorials. Stored in `appConfig/tutorials`.
class Tutorial {
  const Tutorial({
    required this.id,
    required this.title,
    required this.url,
    this.description = '',
  });

  final String id;
  final String title;
  final String url;
  final String description;

  /// The 11-character YouTube video id, or null for a non-YouTube link.
  String? get videoId => youtubeVideoId(url);

  String? get thumbnailUrl {
    final id = videoId;
    return id == null ? null : 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
  }

  static Tutorial? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final String id = (raw['id'] ?? '').toString().trim();
    final String title = (raw['title'] ?? '').toString().trim();
    final String url = (raw['url'] ?? '').toString().trim();
    if (id.isEmpty || title.isEmpty || url.isEmpty) return null;
    return Tutorial(
      id: id,
      title: title,
      url: url,
      description: (raw['description'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'title': title,
    'url': url,
    'description': description,
  };
}

/// Video id from youtube.com/watch?v=, youtu.be/, /shorts/, /embed/ and
/// /live/ links.
String? youtubeVideoId(String url) {
  final Uri? uri = Uri.tryParse(url.trim());
  if (uri == null) return null;
  final String host = uri.host.toLowerCase().replaceFirst('www.', '');
  String? id;
  if (host == 'youtu.be') {
    id = uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
  } else if (host.endsWith('youtube.com')) {
    id = uri.queryParameters['v'];
    final segments = uri.pathSegments;
    if (id == null &&
        segments.length >= 2 &&
        const {'shorts', 'embed', 'live', 'v'}.contains(segments.first)) {
      id = segments[1];
    }
  }
  if (id == null || !RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) return null;
  return id;
}

class TutorialsService {
  TutorialsService._();
  static final TutorialsService instance = TutorialsService._();

  final ValueNotifier<List<Tutorial>> tutorials = ValueNotifier<List<Tutorial>>(
    const <Tutorial>[],
  );
  bool loaded = false;

  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('appConfig').doc('tutorials');

  Future<List<Tutorial>> load() async {
    try {
      final snap = await _ref.get().timeout(const Duration(seconds: 15));
      final dynamic items = snap.data()?['items'];
      tutorials.value = items is List
          ? items.map(Tutorial.fromMap).whereType<Tutorial>().toList()
          : const <Tutorial>[];
      loaded = true;
    } catch (error) {
      debugPrint('[TUTORIALS] load failed: $error');
    }
    return tutorials.value;
  }

  /// Super admin only (enforced by Firestore rules).
  Future<void> save(List<Tutorial> items) async {
    await _ref.set(<String, dynamic>{
      'items': items.map((t) => t.toMap()).toList(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    tutorials.value = List<Tutorial>.unmodifiable(items);
  }
}
