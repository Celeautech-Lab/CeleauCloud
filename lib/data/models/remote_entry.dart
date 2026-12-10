import 'package:path/path.dart' as p;

/// A file or folder on the NAS, as listed over SSH (USB import).
class RemoteEntry {
  const RemoteEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.isSymlink = false,
    this.size,
    this.modified,
    this.permissions,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final bool isSymlink;
  final int? size;
  final DateTime? modified;
  final String? permissions;

  bool get isHidden => name.startsWith('.');

  String get extension => p.extension(name).toLowerCase().replaceFirst('.', '');

  MediaKind get mediaKind => mediaKindOf(name);

  @override
  bool operator ==(Object other) => other is RemoteEntry && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

enum MediaKind { image, video, audio, text, other }

const _image = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'wbmp', 'ico'};
const _video = {
  'mp4', 'm4v', 'mkv', 'webm', 'avi', 'mov', 'wmv', 'flv', 'mpg', 'mpeg', //
  'ts', 'm2ts', '3gp', 'ogv',
};
const _audio = {
  'mp3', 'flac', 'wav', 'ogg', 'oga', 'opus', 'm4a', 'aac', 'wma', 'alac', //
  'aiff', 'ape',
};
const _text = {
  'txt', 'log', 'md', 'conf', 'cfg', 'ini', 'json', 'yaml', 'yml', 'xml', //
  'sh', 'py', 'csv', 'toml', 'service', 'env', 'list', 'nfo', 'srt',
};

MediaKind mediaKindOf(String fileName) {
  final ext = p.extension(fileName).toLowerCase().replaceFirst('.', '');
  if (_image.contains(ext)) return MediaKind.image;
  if (_video.contains(ext)) return MediaKind.video;
  if (_audio.contains(ext)) return MediaKind.audio;
  if (_text.contains(ext)) return MediaKind.text;
  return MediaKind.other;
}

String mimeTypeOf(String fileName) {
  final ext = p.extension(fileName).toLowerCase().replaceFirst('.', '');
  return switch (ext) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'mp4' || 'm4v' => 'video/mp4',
    'mkv' => 'video/x-matroska',
    'webm' => 'video/webm',
    'avi' => 'video/x-msvideo',
    'mov' => 'video/quicktime',
    'mp3' => 'audio/mpeg',
    'flac' => 'audio/flac',
    'wav' => 'audio/wav',
    'ogg' || 'oga' => 'audio/ogg',
    'opus' => 'audio/opus',
    'm4a' || 'aac' => 'audio/mp4',
    'txt' || 'log' || 'md' || 'conf' || 'ini' || 'csv' => 'text/plain',
    'json' => 'application/json',
    _ => 'application/octet-stream',
  };
}
