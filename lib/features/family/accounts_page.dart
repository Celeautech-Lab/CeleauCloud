import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/log_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../data/storage/secure_store.dart';
import '../../providers/core_providers.dart';
import '../../providers/family_provider.dart';
import '../../providers/health_provider.dart';
import '../../data/models/node.dart';
import '../../data/models/system_stats.dart';
import '../../providers/log_provider.dart';
import '../../providers/ssh_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/family/family_admin.dart';
import '../../services/family/family_layout.dart';
import '../../services/family/quota.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/storage/storage_layout.dart';
import '../shell/active_tab.dart';
import 'delete_account_dialog.dart';
import 'password_fields.dart';

/// Family & quotas: create, delete, passwords, quotas. Administrators only.
class AccountsPage extends ConsumerStatefulWidget {
  const AccountsPage({super.key});

  @override
  ConsumerState<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends ConsumerState<AccountsPage> {
  FamilyOverview? _overview;
  Object? _error;

  FamilyAdmin? _admin() => ref.read(familyAdminProvider);

  bool _active = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page is kept alive: usage and accounts may have changed meanwhile.
    final active = ActiveTabScope.isActive(context);
    if (active && !_active) unawaited(Future(_load));
    _active = active;
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _overview = null;
      _error = null;
    });
    try {
      // Changing your own password signs in again first.
      while (mounted && ref.read(sessionProvider).loading) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!mounted) return;
      final admin = _admin();
      if (admin == null) {
        throw const CloudException('Sign in as an administrator.');
      }
      final overview = await admin.overview();
      if (mounted) setState(() => _overview = overview);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(String progress, String done, Future<void> Function(FamilyAdmin) action) async {
    final admin = _admin();
    if (admin == null) return;
    final ok = await runWithProgress<bool>(context, progress, () async {
      await action(admin);
      return true;
    }, errorTitle: 'Account change failed');
    if (ok == true) {
      ref.read(activitySinkProvider)(LogLevel.info, LogCategory.security, done);
      if (mounted) showSnack(context, done);
      // Quotas and accounts changed: the warnings may too.
      ref.invalidate(healthProvider);
      // The folders of this account may exist only now.
      if (mounted) await ref.read(sessionProvider.notifier).refresh();
    }
    if (mounted) await _load();
  }

  /// The server wants it for every account change. The signed-in account's
  /// stored password is used; it is only asked when there is none.
  Future<String?> _ownPassword() async {
    final stored = await ref.read(secureStoreProvider).readFileBrowserCredentials();
    final known = stored.password ?? ref.read(adminPasswordProvider);
    if (known != null && known.isNotEmpty) return known;
    if (!mounted) return null;
    final typed = await promptText(
      context,
      title: 'Your administrator password',
      label: 'Password',
      obscure: true,
      sensitive: true,
      confirmLabel: 'Continue',
      validator: (v) => v.isEmpty ? 'Required' : null,
    );
    if (typed != null) ref.read(adminPasswordProvider.notifier).remember(typed);
    return typed;
  }

  /// A provisional password, typed twice.
  Future<String?> _newPassword(String name) => showDialog<String>(
    context: context,
    builder: (_) => _PasswordDialog(name: name),
  );

  Future<void> _editMargin(int current) async {
    final result = await showDialog<int>(
      context: context,
      builder: (_) => _MarginDialog(current: current),
    );
    if (result == null || !mounted) return;
    await _run('Saving…', 'Safety margin saved', (a) => a.setMargin(result));
  }

  Future<int?> _askQuota(String title, int? current) async {
    final result = await showDialog<({int? bytes})>(
      context: context,
      builder: (_) => _QuotaDialog(title: title, current: current),
    );
    return result == null ? -1 : result.bytes;
  }

  Future<void> _create() async {
    final data = await showDialog<_NewMember>(
      context: context,
      builder: (_) => const _NewMemberDialog(),
    );
    if (data == null || !mounted) return;
    final own = await _ownPassword();
    if (own == null || !mounted) return;
    var useExisting = false;
    final admin = _admin();
    if (admin == null) return;
    try {
      final home = FamilyLayout.homeOf(data.username);
      if (await ref.read(cloudBackendProvider)!.exists(home) && mounted) {
        useExisting = await confirmDialog(
          context,
          title: 'This folder already exists',
          message:
              '$home is already on the server. The new account will see '
              'everything in it. Continue only if it belongs to this person.',
          confirmLabel: 'Give this folder',
        );
        if (!useExisting) return;
      }
    } catch (e) {
      if (mounted) await showErrorDialog(context, e);
      return;
    }
    if (!mounted) return;
    await _run(
      'Creating and checking the account…',
      'Account "${data.username}" created and isolated',
      (a) => a.createMember(
        username: data.username,
        password: data.password,
        actingPassword: own,
        quota: data.quota,
        useExistingFolder: useExisting,
      ),
    );
  }

  Future<void> _action(String action, FamilyMember m) async {
    final name = m.user.username;
    switch (action) {
      case 'quota':
        final bytes = await _askQuota('Quota of $name', m.quota);
        if (bytes == -1 || !mounted) return;
        await _run('Saving…', 'Quota of "$name" saved', (a) => a.setQuota(name, bytes));
      case 'password':
        final password = await _newPassword(name);
        if (password == null || !mounted) return;
        final own = await _ownPassword();
        if (own == null || !mounted) return;
        await _run('Changing…', 'Password of "$name" changed', (a) async {
          await a.setPassword(m.user, password: password, actingPassword: own);
          if (name == a.adminName) {
            await ref
                .read(secureStoreProvider)
                .writeFileBrowserSecret(FileBrowserSecret.password, password);
            ref.read(fileBrowserCredentialsRevisionProvider.notifier).bump();
          }
        });
      case 'isolate':
        final ok = await confirmDialog(
          context,
          title: 'Isolate $name?',
          message:
              'The account will only see ${FamilyLayout.homeOf(name)} and '
              '${FamilyLayout.shared}, with standard permissions. No file is '
              'moved: move their files into their folder yourself if needed.',
          confirmLabel: 'Isolate',
        );
        if (!ok || !mounted) return;
        final own = await _ownPassword();
        if (own == null || !mounted) return;
        await _run(
          'Applying the rules…',
          'Account "$name" isolated',
          (a) => a.isolate(m.user, actingPassword: own),
        );
      case 'share':
        final allow = !m.user.permissions.canShare;
        final own = await _ownPassword();
        if (own == null || !mounted) return;
        await _run(
          'Saving…',
          allow
              ? '"$name" can now share by link'
              : '"$name" can no longer share by link',
          (a) => a.setSharing(m.user, allowed: allow, actingPassword: own),
        );
      case 'delete':
        final files = await showDeleteAccountDialog(
          context,
          name: name,
          used: m.used,
          // Without a personal folder of that name, there is nothing to offer.
          canDeleteFiles: FamilyLayout.validateUsername(name) == null,
        );
        if (files == null || !mounted) return;
        final own = await _ownPassword();
        if (own == null || !mounted) return;
        await _run(
          files ? 'Deleting the account and its files…' : 'Deleting…',
          files
              ? 'Account "$name" and its files deleted (${formatBytes(m.used)})'
              : 'Account "$name" deleted (files kept)',
          (a) => a.deleteMember(
            m.user,
            actingPassword: own,
            deleteFiles: files,
          ),
        );
    }
  }

  Future<void> _deleteLeftover(LeftoverFolder folder) async {
    final name = folder.name;
    final ok = await typedConfirmDialog(
      context,
      title: 'Delete the files of $name?',
      message:
          '${FamilyLayout.homeOf(name)} (${formatBytes(folder.used)}) is '
          'permanently deleted, trash and old versions included. This cannot '
          'be undone.',
      phrase: name,
      confirmLabel: 'Delete files',
      capitalization: TextCapitalization.none,
    );
    if (!ok || !mounted) return;
    await _run(
      'Deleting the files…',
      'Files of "$name" deleted (${formatBytes(folder.used)})',
      (a) => a.deleteLeftover(name),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Never reachable by a standard account, even if the role changes while open.
    if (!ref.watch(isAdminProvider)) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }
    final overview = _overview;
    return PageScaffold(
      title: 'Family & quotas',
      actions: [
        IconButton(
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
          onPressed: _load,
        ),
      ],
      floatingActionButton: overview == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _create,
              icon: const Icon(Icons.person_add_alt),
              label: const Text('New member'),
            ),
      body: _error != null
          ? EmptyState(
              icon: Icons.error_outline,
              title: 'Cannot read the accounts',
              message: describeError(_error!),
              action: OutlinedButton(onPressed: _load, child: const Text('Retry')),
            )
          : overview == null
          ? const Center(child: CircularProgressIndicator())
          : PageBody(
              maxWidth: 860,
              children: [
                const InfoBanner(
                  icon: Icons.privacy_tip_outlined,
                  text:
                      'Only totals are shown here. Quotas are enforced by '
                      'CeleauCloud, not by the FileBrowser web page.',
                ),
                const SizedBox(height: 16),
                ..._allocationCards(overview),
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.folder_shared_outlined),
                    title: const Text('Family folder'),
                    subtitle: Text(
                      '${formatBytes(overview.sharedUsed)} used'
                      '${overview.sharedQuota == null ? ' · no limit' : ' of ${formatBytes(overview.sharedQuota)}'}',
                    ),
                    trailing: const Icon(Icons.edit_outlined, size: 20),
                    onTap: () async {
                      final bytes = await _askQuota(
                        'Quota of the Family folder',
                        overview.sharedQuota,
                      );
                      if (bytes == -1 || !mounted) return;
                      await _run(
                        'Saving…',
                        'Family folder quota saved',
                        (a) => a.setFamilyQuota(bytes),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                for (final m in overview.members) _tile(m),
                if (overview.leftovers.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Text(
                    'Folders without an account',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Their account was deleted, but the files still take '
                    'space.',
                  ),
                  const SizedBox(height: 8),
                  for (final folder in overview.leftovers)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.folder_off_outlined),
                        title: Text(folder.name),
                        subtitle: Text('${formatBytes(folder.used)} used'),
                        trailing: IconButton(
                          tooltip: 'Delete files',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _deleteLeftover(folder),
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 88),
              ],
            ),
    );
  }

  List<Widget> _allocationCards(FamilyOverview overview) {
    final allocation = overview.allocation;
    final unlimited = overview.members.where((m) => m.quota == null).length;
    final left = allocation.assignable < 0 ? 0 : allocation.assignable;
    // The pool as the NAS itself counts it (read already by the Dashboard).
    final poolTotal = ref.watch(
      nodeStatsProvider(NodeKind.nas).select(
        (s) => s.value?.disks
            .where((d) => d.role == DiskRole.pool)
            .firstOrNull
            ?.totalBytes,
      ),
    );
    final disagreement = capacityDisagreement(
      fileBrowserTotal: allocation.capacity,
      poolTotal: poolTotal,
      formatBytes: formatBytes,
    );
    return [
      if (disagreement != null) ...[
        InfoBanner(icon: Icons.help_outline, strong: true, text: disagreement),
        const SizedBox(height: 8),
      ],
      if (allocation.overcommitted) ...[
        InfoBanner(
          icon: Icons.warning_amber_outlined,
          text: allocation.overcommitWarning,
        ),
        const SizedBox(height: 8),
      ],
      Card(
        child: ListTile(
          leading: const Icon(Icons.storage_outlined),
          title: Text(
            allocation.capacity <= 0
                ? 'Capacity unknown'
                : '${formatBytes(left)} can still be given',
          ),
          subtitle: Text(
            'Seen by FileBrowser: ${formatBytes(allocation.capacity)} · given '
            '${formatBytes(allocation.assigned)} · margin '
            '${formatBytes(allocation.margin)}'
            '${allocation.leftover == 0 ? '' : ' · without an account ${formatBytes(allocation.leftover)}'}'
            '${unlimited == 0 ? '' : '\n$unlimited account${unlimited == 1 ? '' : 's'} without a limit: not counted.'}',
          ),
          trailing: const Icon(Icons.edit_outlined, size: 20),
          onTap: () => _editMargin(allocation.margin),
        ),
      ),
    ];
  }

  Widget _tile(FamilyMember m) {
    final quota = m.quota;
    final exposed = m.isolation == Isolation.exposed;
    return Card(
      child: ListTile(
        leading: Icon(
          m.user.isAdmin
              ? Icons.admin_panel_settings_outlined
              : exposed
              ? Icons.gpp_bad_outlined
              : Icons.person_outline,
        ),
        title: Text(m.user.username),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${m.isolation.label} · ${formatBytes(m.used)} used'
              '${quota == null ? ' · no limit' : ' of ${formatBytes(quota)}'}'
              '${m.user.permissions.canShare ? '' : ' · cannot share'}',
              style: exposed ? const TextStyle(fontWeight: FontWeight.w800) : null,
            ),
            if (quota != null) ...[
              const SizedBox(height: 6),
              UsageBar(value: (m.used / quota).clamp(0.0, 1.0)),
            ],
          ],
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'Actions',
          onSelected: (a) => _action(a, m),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'quota', child: Text('Set quota')),
            const PopupMenuItem(value: 'password', child: Text('Change password')),
            if (!m.user.isAdmin)
              PopupMenuItem(
                value: 'share',
                child: Text(
                  m.user.permissions.canShare
                      ? 'Forbid shared links'
                      : 'Allow shared links',
                ),
              ),
            if (!m.user.isAdmin && m.isolation != Isolation.isolated)
              const PopupMenuItem(value: 'isolate', child: Text('Isolate')),
            const PopupMenuItem(value: 'delete', child: Text('Delete account')),
          ],
        ),
      ),
    );
  }
}

/// A number with a GB / TB unit.
class _QuotaField extends StatelessWidget {
  const _QuotaField({
    required this.controller,
    required this.terabytes,
    required this.onUnit,
  });

  final TextEditingController controller;
  final bool terabytes;
  final ValueChanged<bool> onUnit;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: TextFormField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Quota (empty = no limit)',
          ),
          validator: (v) {
            try {
              parseQuota(v ?? '', terabytes: terabytes);
              return null;
            } on FormatException catch (e) {
              return e.message;
            }
          },
        ),
      ),
      const SizedBox(width: 12),
      DropdownButton<bool>(
        value: terabytes,
        items: const [
          DropdownMenuItem(value: false, child: Text('GB')),
          DropdownMenuItem(value: true, child: Text('TB')),
        ],
        onChanged: (v) => onUnit(v ?? false),
      ),
    ],
  );
}

class _QuotaDialog extends StatefulWidget {
  const _QuotaDialog({required this.title, required this.current});

  final String title;
  final int? current;

  @override
  State<_QuotaDialog> createState() => _QuotaDialogState();
}

class _QuotaDialogState extends State<_QuotaDialog> {
  final _form = GlobalKey<FormState>();
  late bool _tb = (widget.current ?? 0) >= tebibyte;
  late final _value = TextEditingController(
    text: widget.current == null
        ? ''
        : (widget.current! / (_tb ? tebibyte : gibibyte))
              .toStringAsFixed(2)
              .replaceFirst(RegExp(r'\.?0+$'), ''),
  );

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: _QuotaField(
        controller: _value,
        terabytes: _tb,
        onUnit: (v) => setState(() => _tb = v),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, (bytes: parseQuota(_value.text, terabytes: _tb)));
        },
        child: const Text('Save'),
      ),
    ],
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.name});

  final String name;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, _password.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('New password for ${widget.name}'),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Form(
        key: _form,
        child: PasswordPair(controller: _password, onSubmitted: _submit),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Save')),
    ],
  );
}

class _MarginDialog extends StatefulWidget {
  const _MarginDialog({required this.current});

  final int current;

  @override
  State<_MarginDialog> createState() => _MarginDialogState();
}

class _MarginDialogState extends State<_MarginDialog> {
  final _form = GlobalKey<FormState>();
  late final _value = TextEditingController(
    text: '${(widget.current / gibibyte).round()}',
  );

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, int.parse(_value.text.trim()) * gibibyte);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Safety margin'),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _value,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Space never promised',
                  suffixText: 'GB',
                ),
                validator: (v) {
                  final n = int.tryParse((v ?? '').trim());
                  return n == null || n < 0 || n > 1000000
                      ? 'Enter a whole number of GB'
                      : null;
                },
                onFieldSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 12),
              const Text(
                'The margin covers the size differences between disks and the '
                'overhead of SnapRAID parity. SnapRAID rounds every file up to '
                'its block size (256 KiB by default): with many small files '
                'the overhead can exceed this margin on a data disk as large '
                'as the parity disk.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Save')),
    ],
  );
}

class _NewMember {
  const _NewMember(this.username, this.password, this.quota);
  final String username;
  final String password;
  final int? quota;
}

class _NewMemberDialog extends StatefulWidget {
  const _NewMemberDialog();

  @override
  State<_NewMemberDialog> createState() => _NewMemberDialogState();
}

class _NewMemberDialogState extends State<_NewMemberDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _quota = TextEditingController();
  bool _tb = false;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    _quota.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New family member'),
    content: SingleChildScrollView(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'User name'),
                validator: (v) => FamilyLayout.validateUsername(v ?? ''),
              ),
              const SizedBox(height: 12),
              PasswordPair(controller: _password, label: 'Provisional password'),
              const SizedBox(height: 4),
              const Text(
                'They must replace it the first time they sign in with this app.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              _QuotaField(
                controller: _quota,
                terabytes: _tb,
                onUnit: (v) => setState(() => _tb = v),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(
            context,
            _NewMember(
              _name.text,
              _password.text,
              parseQuota(_quota.text, terabytes: _tb),
            ),
          );
        },
        child: const Text('Create'),
      ),
    ],
  );
}
