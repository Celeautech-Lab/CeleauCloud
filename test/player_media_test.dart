import 'dart:convert';

import 'package:celeau_cloud/services/filebrowser/fb_models.dart';
import 'package:celeau_cloud/services/media/resume_store.dart';
import 'package:celeau_cloud/services/media/subtitles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

FbItem _file(String name, {int size = 100, bool dir = false}) =>
    FbItem(path: '/films/$name', name: name, isDir: dir, size: size);

void main() {
  group('the .srt of a video', () {
    test(
      'same name in the same folder, whatever the case of the extension',
      () {
        final folder = [
          _file('Other.srt'),
          _file('Holiday.SRT'),
          _file('Holiday.mkv'),
        ];
        expect(findSubtitle('Holiday.mkv', folder)!.name, 'Holiday.SRT');
      },
    );

    test('none, a longer name, a folder or a huge file do not count', () {
      expect(findSubtitle('Holiday.mkv', [_file('Holiday.fr.srt')]), isNull);
      expect(findSubtitle('Holiday.mkv', [_file('Holiday 2.srt')]), isNull);
      expect(
        findSubtitle('Holiday.mkv', [_file('Holiday.srt', dir: true)]),
        isNull,
      );
      expect(
        findSubtitle('Holiday.mkv', [
          _file('Holiday.srt', size: maxSubtitleBytes + 1),
        ]),
        isNull,
      );
    });

    test('dots in the name; the exact name wins', () {
      final folder = [_file('film.2030.vo.srt'), _file('Film.2030.VO.srt')];
      expect(
        findSubtitle('Film.2030.VO.mkv', folder)!.name,
        'Film.2030.VO.srt',
      );
      expect(
        findSubtitle('FILM.2030.vo.mp4', folder)!.name,
        'film.2030.vo.srt',
      );
    });

    test('is read as UTF-8, UTF-16 or Windows-1252', () {
      const text = 'Straße, ñandú';
      expect(decodeSubtitle(utf8.encode(text)), text);
      expect(decodeSubtitle([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]), text);
      expect(
        decodeSubtitle([
          0xFF,
          0xFE,
          for (final c in text.codeUnits) ...[c & 0xFF, c >> 8],
        ]),
        text,
      );
      expect(
        decodeSubtitle([
          0xFE,
          0xFF,
          for (final c in text.codeUnits) ...[c >> 8, c & 0xFF],
        ]),
        text,
      );
      // 0x92 and 0x9C only exist in Windows-1252, not in Latin-1.
      expect(decodeSubtitle([0x6C, 0x92, 0x9C, 0xF1]), 'l’œñ');
    });
  });

  group('resume', () {
    const length = Duration(hours: 2);
    late ResumeStore store;
    var now = DateTime(2030);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      now = DateTime(2030);
      store = ResumeStore(
        await SharedPreferences.getInstance(),
        now: () => now,
      );
    });

    test('remembers a position per account and file', () async {
      final mine = ResumeStore.key(
        server: 'http://s',
        username: 'alice',
        path: '/a.mkv',
      );
      final theirs = ResumeStore.key(
        server: 'http://s',
        username: 'bob',
        path: '/a.mkv',
      );
      await store.save(
        mine,
        position: const Duration(minutes: 12),
        duration: length,
        size: 7,
      );
      expect(store.position(mine, size: 7), const Duration(minutes: 12));
      expect(store.position(theirs, size: 7), isNull);
    });

    test('forgets a file that changed', () async {
      await store.save(
        'k',
        position: const Duration(minutes: 12),
        duration: length,
        size: 7,
      );
      expect(store.position('k', size: 8), isNull);
    });

    test('nothing at the very beginning, nor once the film is over', () async {
      await store.save(
        'k',
        position: const Duration(seconds: 10),
        duration: length,
      );
      expect(store.position('k'), isNull);
      await store.save(
        'k',
        position: const Duration(minutes: 50),
        duration: length,
      );
      expect(store.position('k'), isNotNull);
      // Into the credits (the last 5 minutes of a long film).
      await store.save(
        'k',
        position: const Duration(minutes: 116),
        duration: length,
      );
      expect(store.position('k'), isNull);
      // A short video: its last 30 seconds.
      const clip = Duration(minutes: 3);
      await store.save(
        'c',
        position: const Duration(seconds: 140),
        duration: clip,
      );
      expect(store.position('c'), isNotNull);
      await store.save(
        'c',
        position: const Duration(seconds: 155),
        duration: clip,
      );
      expect(store.position('c'), isNull);
    });

    test('an unknown duration changes nothing', () async {
      await store.save(
        'k',
        position: const Duration(minutes: 5),
        duration: length,
      );
      await store.save('k', position: Duration.zero, duration: Duration.zero);
      expect(store.position('k'), const Duration(minutes: 5));
    });

    test('keeps the most recent films only', () async {
      for (var i = 0; i < ResumeStore.maxEntries + 5; i++) {
        now = DateTime(2030).add(Duration(minutes: i));
        await store.save(
          'film $i',
          position: const Duration(minutes: 5),
          duration: length,
        );
      }
      expect(store.position('film 4'), isNull);
      expect(store.position('film 5'), isNotNull);
      expect(store.position('film ${ResumeStore.maxEntries + 4}'), isNotNull);
    });

    test('damaged data is ignored', () async {
      SharedPreferences.setMockInitialValues({
        ResumeStore.storageKey: 'not json',
      });
      final damaged = ResumeStore(await SharedPreferences.getInstance());
      expect(damaged.position('k'), isNull);
    });
  });
}
