import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants.dart';
import '../services/update/update_service.dart';

final updateServiceProvider = Provider<UpdateService>(
  (ref) => UpdateService(repository: AppInfo.repository),
);

/// Checked once per launch. A failure is silent: "Check for updates" in
/// Settings reports it.
final updateCheckProvider = FutureProvider<Release?>((ref) async {
  try {
    return await ref
        .watch(updateServiceProvider)
        .newerThan(AppInfo.version);
  } on UpdateException {
    return null;
  }
});
