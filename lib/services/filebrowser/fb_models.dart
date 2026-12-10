import 'package:path/path.dart' as p;

import '../../data/models/remote_entry.dart';

/// Paths inside FileBrowser are POSIX paths relative to the user's scope,
/// always starting with `/`.
final fbPath = p.posix;

String normalizeFbPath(String path) {
  final cleaned = fbPath.normalize('/${path.trim()}');
  return cleaned == '.' ? '/' : cleaned;
}

/// Quick filters of the Cloud page, mapped to FileBrowser search conditions
/// (several `type:` conditions are OR'ed by the server, and AND'ed with the
/// search terms).
enum FbCategory {
  all('All files', []),
  photos('Photos', ['image']),
  videos('Videos', ['video']),
  documents('Documents', [
    'pdf', 'doc', 'docx', 'odt', 'rtf', 'txt', 'md', 'xls', 'xlsx', 'ods', //
    'csv', 'ppt', 'pptx', 'odp', 'epub',
  ]);

  const FbCategory(this.label, this.types);
  final String label;

  /// `image` / `video` are MIME families; other values are extensions.
  final List<String> types;

  /// Search query selecting this category combined with the user's [terms],
  /// or null for plain folder browsing.
  String? query([String terms = '']) {
    final t = terms.trim();
    if (types.isEmpty) return t.isEmpty ? null : t;
    // Extension matching is case sensitive on the server: add PDF, DOCX...
    final conditions = {
      for (final type in types) ...[
        'type:$type',
        if (type != 'image' && type != 'video') 'type:${type.toUpperCase()}',
      ],
    };
    return [...conditions, if (t.isNotEmpty) t].join(' ');
  }

  bool matches(FbItem item) => switch (this) {
    FbCategory.all => true,
    FbCategory.photos => item.mediaKind == MediaKind.image,
    FbCategory.videos => item.mediaKind == MediaKind.video,
    FbCategory.documents => !item.isDir,
  };
}

/// A file or folder as returned by `GET /api/resources/...` or a search.
class FbItem {
  const FbItem({
    required this.path,
    required this.name,
    required this.isDir,
    this.isSymlink = false,
    this.size,
    this.modified,
    this.type = '',
  });

  /// Absolute path in the FileBrowser scope (`/photos/2026/img.jpg`).
  final String path;
  final String name;
  final bool isDir;
  final bool isSymlink;
  final int? size;
  final DateTime? modified;

  /// FileBrowser type: image, video, audio, text, textImmutable, pdf, blob,
  /// or empty for search hits.
  final String type;

  bool get isHidden => name.startsWith('.');

  String get extension => fbPath.extension(name).toLowerCase().replaceFirst('.', '');

  MediaKind get mediaKind {
    if (isDir) return MediaKind.other;
    return switch (type) {
      'image' => MediaKind.image,
      'video' => MediaKind.video,
      'audio' => MediaKind.audio,
      'text' || 'textImmutable' => MediaKind.text,
      _ => mediaKindOf(name),
    };
  }

  /// FileBrowser only generates previews for images.
  bool get hasThumbnail => mediaKind == MediaKind.image;

  /// Identifies this exact version of the file (for the thumbnail cache).
  String get versionKey =>
      '$path|${modified?.toUtc().millisecondsSinceEpoch ?? ''}|${size ?? ''}';

  factory FbItem.fromJson(Map<String, Object?> json) {
    final path = normalizeFbPath(json['path'] as String? ?? '/');
    final name = json['name'] as String? ?? fbPath.basename(path);
    return FbItem(
      path: path,
      name: name.isEmpty ? '/' : name,
      isDir: json['isDir'] == true,
      isSymlink: json['isSymlink'] == true,
      size: (json['size'] as num?)?.toInt(),
      modified: DateTime.tryParse(json['modified'] as String? ?? '')?.toLocal(),
      type: json['type'] as String? ?? '',
    );
  }

  /// A line of the streamed search response: `{"dir":false,"path":"a/b.jpg"}`
  /// where `path` is relative to the search [scope].
  static FbItem? fromSearchHit(String scope, Map<String, Object?> json) {
    final relative = json['path'];
    if (relative is! String || relative.isEmpty) return null;
    final path = normalizeFbPath(fbPath.join(scope, relative));
    return FbItem(
      path: path,
      name: fbPath.basename(path),
      isDir: json['dir'] == true,
    );
  }

  @override
  bool operator ==(Object other) => other is FbItem && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

/// Content of a folder.
class FbListing {
  const FbListing({required this.folder, required this.items});

  final FbItem folder;
  final List<FbItem> items;

  factory FbListing.fromJson(Map<String, Object?> json) {
    final folder = FbItem.fromJson(json);
    final raw = json['items'];
    final items = <FbItem>[
      if (raw is List)
        for (final e in raw.whereType<Map<String, Object?>>()) FbItem.fromJson(e),
    ];
    items.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return FbListing(folder: folder, items: items);
  }
}

/// `GET /api/usage/<path>`
class FbUsage {
  const FbUsage({required this.total, required this.used});

  final int total;
  final int used;

  double? get fraction => total <= 0 ? null : (used / total).clamp(0.0, 1.0);

  factory FbUsage.fromJson(Map<String, Object?> json) => FbUsage(
    total: (json['total'] as num?)?.toInt() ?? 0,
    used: (json['used'] as num?)?.toInt() ?? 0,
  );
}
