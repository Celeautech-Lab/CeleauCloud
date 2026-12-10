/// USB drives of the NAS: scan, mount, eject and transfers. Everything goes
/// through [UsbShell], so that it can be tested without a NAS.
library;

import 'dart:math';

import '../../core/utils/file_names.dart';
import '../../data/models/remote_entry.dart';
import '../cloud/cloud_backend.dart';
import '../family/family_layout.dart';
import '../ssh/remote_command.dart';
import '../ssh/shell_fs.dart';
import '../storage/cloud_root.dart';
import '../storage/storage_layout.dart';
import 'usb_backup.dart';
import 'usb_scanner.dart';
import 'usb_scripts.dart';

/// Commands on the NAS.
abstract interface class UsbShell {
  Future<CommandResult> run(String script, {required bool asRoot});
  Future<LiveCommand> stream(String script, {required bool asRoot});
}

class UsbException implements Exception {
  const UsbException(this.message);
  final String message;

  @override
  String toString() => message;
}

class UsbService {
  UsbService(
    this.shell, {
    required this.cloudRoot,
    required this.transfersAsRoot,
    this.snapraidConfig = '',
  });

  final UsbShell shell;

  /// A SnapRAID configuration outside the usual places, also read to protect
  /// its disks.
  final String snapraidConfig;

  /// The folder of the NAS that FileBrowser serves; empty when not set.
  final String cloudRoot;
  final bool transfersAsRoot;

  Future<UsbScan> scan() async {
    final result = await shell.run(
      usbScanScript(snapraidConfig: snapraidConfig),
      asRoot: false,
    );
    return UsbScanner.parse(result.stdout, protected: [cloudRoot]);
  }

  /// Removes the mounts the app made twice and the folders left behind. False
  /// when it could not (no root rights).
  Future<bool> cleanup() async =>
      (await shell.run(usbCleanupScript(), asRoot: true)).ok;

  /// The volume as it is now. Throws when it was unplugged or replaced, so
  /// that nothing is ever done to another disk that took its place.
  Future<UsbVolume> current(UsbVolume volume) async =>
      _find(await scan(), volume);

  UsbVolume _find(UsbScan scan, UsbVolume volume) {
    final same = scan.volumes.where((v) => v.id == volume.id).toList();
    // Two cloned drives share their identity: the name tells them apart.
    final now =
        same.where((v) => v.device == volume.device).firstOrNull ??
        (same.length == 1 ? same.single : null);
    if (now == null) {
      throw UsbException(scan.problem ?? 'The USB drive is no longer there.');
    }
    return now;
  }

  /// Mounts the volume if needed. The script reuses an existing mount, so the
  /// same drive is never mounted twice.
  Future<UsbVolume> mount(UsbVolume volume) async {
    final now = await current(volume);
    // Mounted by the NAS itself: use it as it is.
    if (now.mounted &&
        (!now.supported || !now.mountPoint!.startsWith('$usbMountBase/'))) {
      return now;
    }
    final result = await shell.run(usbMountScript(now), asRoot: true);
    if (!result.ok) {
      throw UsbException(usbMountError(result.output, now.fsType));
    }
    final mounted = await current(volume);
    if (!mounted.mounted) {
      throw const UsbException('The drive was not mounted.');
    }
    return mounted;
  }

  /// Unmounts every volume of the disk holding [volume], as far as the app
  /// mounted them. A mount made by the NAS itself stays, and is reported.
  Future<void> eject(UsbVolume volume) async {
    final disk = (await current(volume)).disk;
    final points = [
      for (final v in (await scan()).volumes)
        if (v.disk == disk) ...v.mountPoints,
    ];
    final ours = points.where((p) => p.startsWith('$usbMountBase/')).toList();
    if (ours.isNotEmpty) {
      final result = await shell.run(usbEjectScript(ours), asRoot: true);
      if (!result.ok) {
        throw UsbException(
          result.output.contains('busy')
              ? 'The drive is still in use. Wait for the copies to finish, then '
                    'eject again.'
              : 'The drive could not be ejected: ${result.output}',
        );
      }
    }
    final others = points.where((p) => !ours.contains(p)).toList();
    if (others.isNotEmpty) {
      throw UsbException(
        'Do not unplug yet: the NAS itself mounted this drive on '
        '${others.join(', ')}. CeleauCloud only unmounts what it mounted: '
        'unmount it in OpenMediaVault.',
      );
    }
  }

  Future<List<RemoteEntry>> list(String path, {bool showHidden = false}) async {
    final result = await shell.run(
      ShellFs.listCommand(path),
      asRoot: transfersAsRoot,
    );
    if (!result.ok) throw UsbException(result.output);
    return ShellFs.parse(path, result.stdout, showHidden: showHidden);
  }

  Future<int> sizeOf(List<String> paths) async {
    final result = await shell.run(
      usbSizeCommand(paths),
      asRoot: transfersAsRoot,
    );
    final bytes = int.tryParse(result.stdout.trim());
    if (bytes == null) {
      throw UsbException('The size could not be read: ${result.output}');
    }
    return bytes;
  }

  /// Free bytes on the NAS where the cloud folder [folder] is stored.
  Future<int> freeSpace(String folder) async {
    final result = await shell.run(
      usbFreeCommand(hostPath(folder)),
      asRoot: transfersAsRoot,
    );
    final bytes = int.tryParse(result.stdout.trim());
    if (bytes == null) {
      throw UsbException('The free space could not be read: ${result.output}');
    }
    return bytes;
  }

  /// The host path of a FileBrowser path.
  String hostPath(String cloudPath, {String? root}) {
    final base = (root ?? cloudRoot).trim().replaceFirst(RegExp(r'/+$'), '');
    if (!base.startsWith('/')) {
      throw const UsbException('Choose the cloud folder of the NAS first.');
    }
    final path = normalizeFbPath(cloudPath);
    if (path.split('/').contains('..')) {
      throw const UsbException('Invalid folder.');
    }
    return path == '/' ? base : '$base$path';
  }

  /// Checks that [root] really is the folder FileBrowser serves: everything
  /// at the top of the server ([serverNames]) must be there.
  Future<void> checkCloudRoot(
    Iterable<String> serverNames, {
    String? root,
  }) async {
    final path = hostPath('/', root: root);
    if (path == '' || path == '/') {
      throw const UsbException('The whole system cannot be the cloud folder.');
    }
    _refuseBranch(path, await scan());
    final names = {for (final e in await list(path, showHidden: true)) e.name};
    if (serverNames.isEmpty || !serverNames.every(names.contains)) {
      throw UsbException(
        '$path does not hold the files shown by FileBrowser. Enter the folder '
        'mounted as the root of FileBrowser (the left side of ":/srv" in its '
        'Docker configuration).',
      );
    }
  }

  Future<List<String>> detectCloudRoots() async => parseServedFolders(
    (await shell.run(detectCloudRootScript, asRoot: true)).stdout,
  );

  /// The saved folder against what FileBrowser serves. Anything that cannot be
  /// read says "unknown", never "different".
  Future<CloudRootCheck> checkSavedRoot() async {
    try {
      return compareCloudRoot(cloudRoot, await detectCloudRoots());
    } catch (_) {
      return compareCloudRoot(cloudRoot, const []);
    }
  }

  /// Throws when [root] lies on a disk of the pool instead of on the pool.
  void _refuseBranch(String root, UsbScan scan) {
    final branch = branchHoldingRoot(root, scan.poolBranches);
    if (branch == null) return;
    throw UsbException(
      '$root is on a disk of the pool ($branch), not on the pool itself: '
      'files written there would skip the pool. Choose the folder that '
      'FileBrowser serves (Settings, Cloud folder on the NAS, Detect).',
    );
  }

  /// Names the [sources] will take in [hostFolder], never one that exists.
  Future<List<UsbItem>> _plan(List<String> sources, String hostFolder) async {
    final taken = {
      for (final e in await list(hostFolder, showHidden: true)) e.name,
    };
    return [
      for (final source in sources)
        () {
          final name = uniqueFileName(taken, source.split('/').last);
          taken.add(name);
          return (source: source, name: name);
        }(),
    ];
  }

  /// Name of one import, to follow and stop it.
  static String newJob() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 8; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  /// Copies [sources] of the drive into the cloud folder [folder].
  Future<LiveCommand> importToCloud(
    UsbVolume volume,
    List<String> sources,
    String folder, {
    required String job,
  }) async {
    final scan = await this.scan();
    final now = _find(scan, volume);
    final mount = now.mountPoint;
    if (mount == null || mount != volume.mountPoint) {
      throw const UsbException('The USB drive is no longer mounted there.');
    }
    final destination = hostPath(folder);
    // Into the pool, never straight onto one of its disks.
    _refuseBranch(hostPath('/'), scan);
    return shell.stream(
      usbImportScript(
        cloudRoot: hostPath('/'),
        folder: destination,
        mount: mount,
        items: await _plan(sources, destination),
        job: job,
        stopFlag: usbStopFlag(job),
      ),
      asRoot: transfersAsRoot,
    );
  }

  /// What can be backed up: the folders of the cloud folder, with the members'
  /// folders listed one by one (so that each is reported on its own). Names
  /// only, never what is inside.
  Future<List<String>> backupUnits() async {
    final users = FamilyLayout.usersRoot.substring(1);
    final units = <String>[];
    for (final e in await list(hostPath('/'))) {
      if (!e.isDirectory || e.isSymlink) continue;
      if (e.name == users) {
        for (final m in await list(e.path)) {
          if (m.isDirectory && !m.isSymlink) units.add('${e.name}/${m.name}');
        }
      } else {
        units.add(e.name);
      }
    }
    return units;
  }

  /// How many files of [units] are too large for a FAT32 drive. Only reads the
  /// cloud folder, and never says which files.
  Future<int> backupBigFiles(
    List<String> units, {
    bool includeTrash = false,
  }) async {
    final String script;
    try {
      script = usbBigFilesScript(
        cloudRoot: hostPath('/'),
        units: units,
        includeTrash: includeTrash,
      );
    } on ArgumentError catch (e) {
      throw UsbException('${e.message}');
    }
    final result = await shell.run(script, asRoot: transfersAsRoot);
    final count = parseBigFiles(result.stdout);
    if (!result.ok || count == null) {
      throw UsbException(
        'The files could not be checked: ${result.output.trim()}',
      );
    }
    return count;
  }

  /// Backs up [units] (see [backupUnits], or [usbBackupTopFiles]) of the cloud
  /// folder to the drive. Stopped like an import: [stopImport] with the same job.
  Future<LiveCommand> backupToUsb(
    UsbVolume volume,
    List<String> units, {
    required String job,
    bool mirrorDeletions = false,
    bool includeTrash = false,
  }) async {
    final scan = await this.scan();
    final now = _find(scan, volume);
    final mount = now.mountPoint;
    if (mount == null || mount != volume.mountPoint) {
      throw const UsbException('The USB drive is no longer mounted there.');
    }
    final root = hostPath('/');
    _refuseBranch(root, scan);
    final String script;
    try {
      script = usbBackupScript(
        cloudRoot: root,
        mount: mount,
        units: units,
        job: job,
        stopFlag: usbStopFlag(job),
        mirrorDeletions: mirrorDeletions,
        includeTrash: includeTrash,
        fat32: now.fsType == 'vfat',
      );
    } on ArgumentError catch (e) {
      throw UsbException('${e.message}');
    }
    return shell.stream(script, asRoot: transfersAsRoot);
  }

  /// Asks the import [job] to stop, with the rights it runs with.
  Future<void> stopImport(String job) async {
    final result = await shell.run(
      usbStopCommand(usbStopFlag(job)),
      asRoot: transfersAsRoot,
    );
    if (!result.ok) {
      throw UsbException('The copy could not be stopped: ${result.output}');
    }
  }
}
