/// The subtitle file that goes with a video: the `.srt` of the same name in the
/// same folder. Pure logic, tested on its own.
library;

import 'dart:convert';

import '../filebrowser/fb_models.dart';

/// Larger than any real subtitle file.
const maxSubtitleBytes = 5 << 20;

String _stem(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}

/// The `.srt` file of [folder] named like [video], ignoring case, or null.
/// `Film.srt` goes with `Film.mkv`. An exact match wins over one that differs
/// in case only.
FbItem? findSubtitle(String video, Iterable<FbItem> folder) {
  final stem = _stem(video);
  FbItem? loose;
  for (final item in folder) {
    if (item.isDir || !item.name.toLowerCase().endsWith('.srt')) continue;
    if ((item.size ?? 0) > maxSubtitleBytes) continue;
    final other = _stem(item.name);
    if (other == stem) return item;
    if (other.toLowerCase() == stem.toLowerCase()) loose ??= item;
  }
  return loose;
}

/// What Windows-1252 puts where Latin-1 has control characters.
const _cp1252 = <int, int>{
  0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, //
  0x86: 0x2020, 0x87: 0x2021, 0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, //
  0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018, 0x92: 0x2019, //
  0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, //
  0x98: 0x02DC, 0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153, //
  0x9E: 0x017E, 0x9F: 0x0178,
};

/// The text of a subtitle file. Many are not UTF-8: UTF-16 is recognised by its
/// byte order mark, and anything that is not valid UTF-8 is read as
/// Windows-1252, the usual encoding of Western European `.srt` files.
String decodeSubtitle(List<int> bytes) {
  if (bytes.length >= 2) {
    final little = bytes[0] == 0xFF && bytes[1] == 0xFE;
    final big = bytes[0] == 0xFE && bytes[1] == 0xFF;
    if (little || big) {
      return String.fromCharCodes([
        for (var i = 2; i + 1 < bytes.length; i += 2)
          little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
      ]);
    }
  }
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? 3
      : 0;
  try {
    return utf8.decode(bytes.sublist(start));
  } on FormatException {
    return String.fromCharCodes([for (final b in bytes) _cp1252[b] ?? b]);
  }
}
