import 'dart:io';

import 'package:celeau_cloud/core/constants.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app version matches pubspec.yaml', () {
    final version = RegExp(r'^version:\s*([0-9.]+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    expect(AppInfo.version, version);
  });
}
