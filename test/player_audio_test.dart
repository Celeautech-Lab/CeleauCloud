import 'package:celeau_cloud/core/widgets/player_audio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mpv pseudo choices are not tracks', () {
    expect(realTracks(['auto', 'no'], (t) => t), isEmpty);
    expect(realTracks(['auto', 'no', '1', '2'], (t) => t), ['1', '2']);
  });

  test('keeps audio errors only, without addresses', () {
    expect(
      audioProblem(prefix: 'ao/wasapi', level: 'error', text: 'No device\n'),
      'ao/wasapi: No device',
    );
    expect(
      audioProblem(
        prefix: 'ad',
        level: 'fatal',
        text: 'bad http://127.0.0.1:4/token/id/a.mp4 packet',
      ),
      'ad: bad <url> packet',
    );
    expect(audioProblem(prefix: 'ao', level: 'info', text: 'ready'), isNull);
    expect(audioProblem(prefix: 'ao', level: 'warn', text: 'underrun'), isNull);
    expect(audioProblem(prefix: 'vd', level: 'error', text: 'x'), isNull);
  });

  test('says why a file is silent', () {
    expect(soundNote(loaded: false, audioTracks: 0), isNull);
    expect(soundNote(loaded: true, audioTracks: 1), isNull);
    expect(
      soundNote(loaded: true, audioTracks: 0),
      'This file has no sound track.',
    );
    expect(
      soundNote(loaded: true, audioTracks: 1, problem: 'ao: no device'),
      'Sound problem: ao: no device',
    );
  });
}
