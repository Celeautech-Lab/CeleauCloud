import 'package:material_ui/material_ui.dart';

import '../../core/widgets/page_scaffold.dart';
import 'snapraid_tab.dart';

class SnapraidPage extends StatelessWidget {
  const SnapraidPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const PageScaffold(title: 'SnapRAID', body: SnapraidTab());
}
