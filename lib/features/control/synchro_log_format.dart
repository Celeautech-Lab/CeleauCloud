import 'package:material_ui/material_ui.dart';

import '../../core/widgets/dialogs.dart';
import '../../services/parity/synchro_log.dart';

/// The exact lines the app reads in `synchro.log`.
Future<void> showSynchroLogFormat(BuildContext context) => showTextDialog(
  context,
  title: 'Format of synchro.log',
  intro:
      'The night script of the Raspberry Pi writes one block per run. The app '
      "reads these lines (times are the Pi's local time); anything else is "
      'ignored. <code> is the exit code of the command, or a few words.',
  text: synchroLogFormatHelp,
);
