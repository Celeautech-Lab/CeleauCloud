import 'dart:io';

import 'package:celeau_cloud/providers/opened_file_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('finds the settings file the app was opened with', () {
    const path = r'C:\Users\example\family profile.celeaucloud';
    expect(settingsFileAmong(const [path]), path);
    expect(settingsFileAmong(const ['/tmp/A.CELEAUCLOUD']), '/tmp/A.CELEAUCLOUD');
  });

  test('ignores everything else', () {
    expect(settingsFileAmong(const []), isNull);
    expect(settingsFileAmong(const ['--verbose']), isNull);
    expect(settingsFileAmong(const ['series.celeau']), isNull);
    expect(
      settingsFileAmong(const ['a.celeaucloud', 'b.celeaucloud']),
      isNull,
    );
  });

  test('is offered once', () {
    final container = ProviderContainer(
      overrides: [
        openedFileProvider.overrideWith(() => OpenedFile('a.celeaucloud')),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(openedFileProvider), 'a.celeaucloud');
    final opened = container.read(openedFileProvider.notifier);
    expect(opened.take(), 'a.celeaucloud');
    expect(opened.take(), isNull);
    expect(container.read(openedFileProvider), isNull);
  });

  test('the Windows installer registers the same extension', () {
    final script = File('installer/celeaucloud.iss').readAsStringSync();
    expect(script, contains(r'Software\Classes\.' '$settingsFileExtension"'));
    expect(script, contains(r'{app}\celeau_cloud.exe"" ""%1"""'));
  });
}
