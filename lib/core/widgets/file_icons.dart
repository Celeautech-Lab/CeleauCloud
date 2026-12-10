import 'package:material_ui/material_ui.dart';

import '../../data/models/remote_entry.dart';

/// Icon for a file or folder.
IconData fileIcon({
  required String name,
  required bool isDir,
  bool isSymlink = false,
  MediaKind? kind,
}) {
  if (isDir) return isSymlink ? Icons.folder_special_outlined : Icons.folder_outlined;
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (kind ?? mediaKindOf(name)) {
    MediaKind.image => Icons.image_outlined,
    MediaKind.video => Icons.movie_outlined,
    MediaKind.audio => Icons.audiotrack_outlined,
    MediaKind.text => Icons.description_outlined,
    MediaKind.other => switch (ext) {
      'zip' || 'tar' || 'gz' || 'xz' || 'bz2' || '7z' || 'rar' || 'zst' =>
        Icons.folder_zip_outlined,
      'pdf' => Icons.picture_as_pdf_outlined,
      'doc' || 'docx' || 'odt' || 'rtf' || 'epub' => Icons.article_outlined,
      'xls' || 'xlsx' || 'ods' => Icons.table_chart_outlined,
      'ppt' || 'pptx' || 'odp' => Icons.slideshow_outlined,
      'iso' || 'img' => Icons.album_outlined,
      _ => isSymlink ? Icons.link : Icons.insert_drive_file_outlined,
    },
  };
}
