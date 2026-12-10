import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/device_files.dart';
import '../core/utils/file_names.dart';
import '../core/utils/format.dart';
import '../core/utils/picker_cache.dart';
import '../data/models/log_entry.dart';
import '../data/models/remote_entry.dart';
import '../services/cloud/cloud_backend.dart';
import '../services/cloud/explorer.dart';
import '../services/cloud/safe_upload.dart';
import '../services/ssh/ssh_errors.dart';
import 'cloud_providers.dart';
import 'log_provider.dart';
import 'session_provider.dart';
import 'versions_provider.dart';

enum TransferDirection { upload, download }

enum TransferStatus { queued, running, done, failed, cancelled }

class TransferTask {
  const TransferTask({
    required this.id,
    required this.title,
    required this.direction,
    required this.token,
    this.totalBytes = 0,
    this.doneBytes = 0,
    this.status = TransferStatus.queued,
    this.error,
    this.destination,
    this.resumable = false,
    this.offline = false,
  });

  final int id;
  final String title;
  final TransferDirection direction;
  final CancelToken token;
  final int totalBytes;
  final int doneBytes;
  final TransferStatus status;
  final String? error;

  /// Where the data ended up (local path, or path in FileBrowser).
  final String? destination;

  /// A failed transfer that "Resume" (upload) or "Retry" can run again.
  final bool resumable;

  /// Failed because the server stopped answering.
  final bool offline;

  bool get isActive =>
      status == TransferStatus.queued || status == TransferStatus.running;

  double? get progress =>
      totalBytes <= 0 ? null : (doneBytes / totalBytes).clamp(0.0, 1.0);

  TransferTask copyWith({
    int? totalBytes,
    int? doneBytes,
    TransferStatus? status,
    String? error,
    String? destination,
    bool? resumable,
    bool? offline,
  }) => TransferTask(
    id: id,
    title: title,
    direction: direction,
    token: token,
    totalBytes: totalBytes ?? this.totalBytes,
    doneBytes: doneBytes ?? this.doneBytes,
    status: status ?? this.status,
    error: error ?? this.error,
    destination: destination ?? this.destination,
    resumable: resumable ?? this.resumable,
    offline: offline ?? this.offline,
  );
}

/// Where downloads go.
sealed class DownloadTarget {
  const DownloadTarget();
}

/// Desktop: straight into a local folder (streamed, any size).
class FolderTarget extends DownloadTarget {
  const FolderTarget(this.path);
  final String path;
}

/// Mobile: the Downloads folder (Android), else the system "save as" dialog.
class SaveDialogTarget extends DownloadTarget {
  const SaveDialogTarget();
}

/// Mobile: temporary copies handed to the share sheet.
class ShareTarget extends DownloadTarget {
  const ShareTarget();
}

/// A temporary copy opened with the application of the system.
class OpenTarget extends DownloadTarget {
  const OpenTarget();
}

final deviceFilesProvider = Provider<DeviceFiles>((_) => const DeviceFiles());

final transfersProvider =
    NotifierProvider<TransfersNotifier, List<TransferTask>>(
      TransfersNotifier.new,
    );

/// Uploads to and downloads from FileBrowser, two at a time, with progress
/// and cancellation.
class TransfersNotifier extends Notifier<List<TransferTask>> {
  static const _maxParallel = 2;

  /// Above this size the save dialog (which needs the bytes in memory) is
  /// not used on mobile; the file is kept in the app's storage instead.
  static const _saveDialogLimit = 200 << 20;

  int _nextId = 1;
  int _running = 0;
  final List<Future<void> Function()> _queue = [];

  /// Jobs of unfinished uploads, kept so they can be resumed.
  final Map<int, Future<void> Function()> _jobs = {};

  @override
  List<TransferTask> build() {
    unawaited(ref.read(deviceFilesProvider).clearTemporary());
    return const [];
  }

  CloudBackend get _fb {
    final client = ref.read(cloudBackendProvider);
    if (client == null) {
      throw const CloudException(
        'No FileBrowser server configured (Settings > Connections > FileBrowser).',
      );
    }
    return client;
  }

  SafeUploader get _uploader {
    final guard = ref.read(quotaGuardProvider);
    return SafeUploader(
      _fb,
      atomic: ref.read(sessionProvider).session?.canRename ?? true,
      checkRoom:
          guard?.checkRoom ??
          (_, _) async => throw const CloudException(
            'Not signed in yet. Try again in a moment.',
          ),
    );
  }

  void _log(LogLevel level, String message) =>
      ref.read(activitySinkProvider)(level, LogCategory.files, message);

  // --- Public API -------------------------------------------------------------

  /// Uploads files picked with file_picker (documents, photos, videos) into
  /// [folder].
  void uploadFiles(List<PlatformFile> files, String folder) {
    for (final file in files) {
      final path = file.uri.isScheme('file') ? file.uri.toFilePath() : null;
      _uploadOne(file.name, folder, () async {
        final size = await file.length() ?? 0;
        return path != null
            ? UploadSource.file(File(path), size)
            : UploadSource.stream(file.readAsByteStream, size);
      });
    }
  }

  void _uploadOne(
    String name,
    String folder,
    Future<UploadSource> Function() open,
    {FbItem? replacing}
  ) {
    final task = _add(name, TransferDirection.upload);
    final id = newUploadId();
    _enqueue(() async {
      final source = await open();
      _update(task.id, (t) => t.copyWith(totalBytes: source.length, status: TransferStatus.running));
      final target = await _uploader.upload(
        folder: folder,
        name: name,
        source: source,
        id: id,
        cancel: task.token,
        onProgress: (b) => _progress(task.id, b),
      );
      if (replacing != null) {
        final versions = ref.read(versionServiceProvider);
        if (versions == null) {
          throw const CloudException('Not signed in yet. Try again in a moment.');
        }
        // The new content is complete: only now does it take the place of the old.
        await versions.replace(
          replacing.path,
          target,
          device: Platform.operatingSystem,
        );
        _finish(task.id, destination: replacing.path);
        _log(
          LogLevel.info,
          'Replaced "$name" (${formatBytes(source.length)}); the old content is a version',
        );
        return;
      }
      _finish(task.id, destination: target);
      _log(LogLevel.info, 'Uploaded "$name" (${formatBytes(source.length)}) to $folder');
    }, task);
  }

  /// Uploads [file] in place of [target], which becomes a version of itself.
  void replaceFile(PlatformFile file, FbItem target) {
    final path = file.uri.isScheme('file') ? file.uri.toFilePath() : null;
    _uploadOne(target.name, fbPath.dirname(target.path), () async {
      final size = await file.length() ?? 0;
      return path != null
          ? UploadSource.file(File(path), size)
          : UploadSource.stream(file.readAsByteStream, size);
    }, replacing: target);
  }

  /// Uploads local files and folders (dropped on the window) into [folder].
  Future<void> uploadPaths(List<String> paths, String folder) async {
    for (final path in paths) {
      switch (await FileSystemEntity.type(path)) {
        case FileSystemEntityType.directory:
          uploadLocalFolder(path, folder);
        case FileSystemEntityType.file:
          _uploadOne(p.basename(path), folder, () async {
            final file = File(path);
            return UploadSource.file(file, await file.length());
          });
        default:
          _log(LogLevel.error, 'Skipped "${p.basename(path)}": not a file');
      }
    }
  }

  /// Uploads a whole local folder (desktop) into [folder].
  void uploadLocalFolder(String localFolder, String folder) {
    final name = p.basename(localFolder);
    final task = _add('$name/', TransferDirection.upload);
    String? root;
    final done = <String>{};
    final ids = <String, String>{};
    _enqueue(() async {
      final files = await Directory(localFolder)
          .list(recursive: true, followLinks: false)
          .where((e) => e is File)
          .cast<File>()
          .toList();
      var total = 0;
      for (final f in files) {
        total += await f.length();
      }
      _update(task.id, (t) => t.copyWith(totalBytes: total, status: TransferStatus.running));
      final fb = _fb;
      if (root == null) {
        final existing = (await fb.list(folder)).items.map((i) => i.name).toSet();
        final chosen = fbPath.join(folder, uniqueFileName(existing, name));
        await fb.createFolder(chosen);
        root = chosen;
      }
      final remoteRoot = root!;
      var doneBefore = 0;
      final created = <String>{remoteRoot};
      for (final f in files) {
        task.token.throwIfCancelled();
        final length = await f.length();
        final relative = p.split(p.relative(f.path, from: localFolder));
        final target = fbPath.joinAll([remoteRoot, ...relative]);
        final parent = fbPath.dirname(target);
        if (!done.contains(f.path)) {
          if (created.add(parent)) await fb.createFolder(parent);
          final base = doneBefore;
          await _uploader.upload(
            folder: parent,
            name: fbPath.basename(target),
            source: UploadSource.file(f, length),
            id: ids.putIfAbsent(f.path, newUploadId),
            cancel: task.token,
            onProgress: (b) => _progress(task.id, base + b),
          );
          done.add(f.path);
        }
        doneBefore += length;
      }
      _finish(task.id, destination: remoteRoot);
      _log(
        LogLevel.info,
        'Uploaded folder "$name" (${files.length} files, ${formatBytes(total)}) to $folder',
      );
    }, task);
  }

  /// Downloads FileBrowser files and folders to [target]. A folder, or several
  /// items, arrive as one ZIP archive (except when sharing separate files).
  void download(List<FbItem> items, DownloadTarget target) {
    if (items.isEmpty) return;
    final archive =
        needsArchive(items) &&
        (target is! ShareTarget || items.any((i) => i.isDir));
    final title = archive
        ? archiveName(items)
        : items.length == 1
        ? items.single.name
        : '${items.length} files';
    final task = _add(title, TransferDirection.download);
    _enqueue(() => _download(items, target, task, archive: archive), task);
  }

  void cancel(int id) {
    for (final t in state) {
      if (t.id == id && t.isActive) t.token.cancel();
    }
  }

  void cancelAll() {
    for (final t in state) {
      if (t.isActive) t.token.cancel();
    }
  }

  void clearFinished() {
    state = state.where((t) => t.isActive).toList();
    _jobs.removeWhere((id, _) => !state.any((t) => t.id == id));
  }

  /// Continues a failed upload where it stopped, or restarts a download.
  void resume(int id) {
    final job = _jobs[id];
    final task = state.where((t) => t.id == id).firstOrNull;
    if (job == null || task == null || !task.resumable) return;
    _update(id, (t) => TransferTask(
      id: t.id,
      title: t.title,
      direction: t.direction,
      token: t.token,
      totalBytes: t.totalBytes,
      doneBytes: t.doneBytes,
    ));
    _enqueue(job, task);
  }

  // --- Downloads ------------------------------------------------------------------

  Future<void> _download(
    List<FbItem> items,
    DownloadTarget target,
    TransferTask task, {
    required bool archive,
  }) async {
    final device = ref.read(deviceFilesProvider);
    var total = 0;
    if (!archive) {
      for (final item in items) {
        total += item.size ?? (await _fb.stat(item.path)).size ?? 0;
      }
    }
    // The size of an archive is only known once it has arrived.
    _update(task.id, (t) => t.copyWith(totalBytes: total, status: TransferStatus.running));

    /// Fetches the whole selection into [folder]; returns the local files.
    Future<List<File>> fetch(String folder) async {
      if (archive) {
        final file = File(await _uniqueLocalPath(folder, task.title));
        await _fetchArchive(items, file, task);
        return [file];
      }
      final files = <File>[];
      var before = 0;
      for (final item in items) {
        final file = File(await _uniqueLocalPath(folder, item.name));
        final base = before;
        await _fb.download(
          path: item.path,
          target: file,
          onProgress: (b) => _progress(task.id, base + b),
          cancel: task.token,
        );
        before += item.size ?? await file.length();
        files.add(file);
      }
      return files;
    }

    Future<Directory> temporary(String kind) async {
      final dir = Directory(p.join((await device.temporary(kind)).path, '${task.id}'));
      await dir.create(recursive: true);
      return dir;
    }

    String destination;
    switch (target) {
      case FolderTarget(:final path):
        final files = await fetch(path);
        destination = files.length == 1 ? files.single.path : path;
        total = await _sizeOf(files);
      case OpenTarget():
        final files = await fetch((await temporary('open')).path);
        total = await _sizeOf(files);
        if (!await device.open(files.first.path)) {
          throw const CloudException(
            'No application on this device can open this type of file. '
            'Download it instead.',
          );
        }
        destination = 'opened';
      case ShareTarget():
        final files = await fetch((await temporary('share')).path);
        total = await _sizeOf(files);
        await device.share([for (final f in files) f.path]);
        destination = 'shared';
      case SaveDialogTarget():
        final dir = await temporary('download');
        try {
          final file = (await fetch(dir.path)).single;
          total = await _sizeOf([file]);
          destination = await _saveOnPhone(file, total, device);
        } finally {
          if (await dir.exists()) await dir.delete(recursive: true);
        }
    }
    _update(task.id, (t) => t.copyWith(totalBytes: total));
    _finish(task.id, destination: destination);
    _log(
      LogLevel.info,
      'Downloaded "${task.title}" (${formatBytes(total)}): $destination',
    );
  }

  Future<void> _fetchArchive(List<FbItem> items, File file, TransferTask task) async {
    // One folder is asked for itself; several items from their common parent.
    final request = items.length == 1
        ? (folder: items.single.path, names: const <String>[])
        : archiveRequest(items);
    await _fb.downloadArchive(
      folder: request.folder,
      names: request.names,
      target: file,
      onProgress: (b) => _progress(task.id, b),
      cancel: task.token,
    );
    final length = await file.length();
    final start = length > 65557 ? length - 65557 : 0;
    final tail = await file.openRead(start).fold<List<int>>([], (a, b) => a..addAll(b));
    if (!hasZipEnd(tail)) {
      await file.delete();
      throw const CloudException('The archive arrived incomplete. Try again.');
    }
  }

  Future<String> _saveOnPhone(File file, int size, DeviceFiles device) async {
    final name = p.basename(file.path);
    final saved = await device.saveToDownloads(file.path, name);
    if (saved != null) return saved;
    // iOS and Android before 10: the system "save as" dialog.
    if (size <= _saveDialogLimit) {
      final uri = await FilePicker.saveFile(
        fileName: name,
        bytes: await file.readAsBytes(),
        mimeType: mimeTypeOf(name),
        dialogTitle: 'Save $name',
      );
      if (uri == null) throw const TransferCancelled();
      return uri.toString();
    }
    // Android: app folder on the shared storage. iOS: the app's Documents
    // folder, visible in the Files app.
    final external = Platform.isAndroid ? await getExternalStorageDirectory() : null;
    final base = external ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'Downloads'));
    await dir.create(recursive: true);
    final dest = await _uniqueLocalPath(dir.path, name);
    await file.copy(dest);
    return dest;
  }

  static Future<int> _sizeOf(List<File> files) async {
    var total = 0;
    for (final f in files) {
      total += await f.length();
    }
    return total;
  }

  static Future<String> _uniqueLocalPath(String folder, String name) async {
    // A name from the server must stay a plain file name.
    final safe = p.basename(name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_'));
    var candidate = p.join(folder, safe.isEmpty || safe == '..' ? 'download' : safe);
    final ext = p.extension(candidate);
    final base = p.basenameWithoutExtension(candidate);
    var i = 1;
    while (await File(candidate).exists() || await Directory(candidate).exists()) {
      candidate = p.join(folder, '$base ($i)$ext');
      i++;
    }
    return candidate;
  }

  // --- Queue & state ------------------------------------------------------------

  TransferTask _add(String title, TransferDirection direction) {
    final task = TransferTask(
      id: _nextId++,
      title: title,
      direction: direction,
      token: CancelToken(),
    );
    state = [...state, task];
    return task;
  }

  void _enqueue(Future<void> Function() job, TransferTask task) {
    _jobs[task.id] = job;
    _queue.add(() async {
      try {
        task.token.throwIfCancelled();
        await job();
        _jobs.remove(task.id);
      } on TransferCancelled {
        _update(task.id, (t) => t.copyWith(status: TransferStatus.cancelled));
        _log(LogLevel.info, '${_verb(task)} of "${task.title}" cancelled');
      } catch (e) {
        final offline = e is CloudUnreachableException;
        final message = offline
            ? '${describeError(e)} The server may be off: wake it, then '
                  '${task.direction == TransferDirection.upload ? 'resume' : 'retry'}.'
            : describeError(e);
        _update(
          task.id,
          (t) => t.copyWith(
            status: TransferStatus.failed,
            error: message,
            resumable: _jobs.containsKey(task.id),
            offline: offline,
          ),
        );
        _log(LogLevel.error, '${_verb(task)} of "${task.title}" failed: $message');
      }
    });
    _pump();
  }

  static String _verb(TransferTask t) =>
      t.direction == TransferDirection.upload ? 'Upload' : 'Download';

  void _pump() {
    while (_running < _maxParallel && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      _running++;
      unawaited(
        job().whenComplete(() {
          _running--;
          _pump();
        }),
      );
    }
    // Idle: remove the copies file_picker made of picked files (Android).
    final resumableUpload = state.any(
      (t) => t.direction == TransferDirection.upload && _jobs.containsKey(t.id),
    );
    if (_running == 0 && _queue.isEmpty && !resumableUpload) {
      unawaited(clearPickerCache());
    }
  }

  final Map<int, DateTime> _lastProgressUpdate = {};

  void _progress(int id, int bytes) {
    final now = DateTime.now();
    final last = _lastProgressUpdate[id];
    if (last != null && now.difference(last).inMilliseconds < 200) return;
    _lastProgressUpdate[id] = now;
    _update(id, (t) => t.copyWith(doneBytes: bytes));
  }

  void _finish(int id, {String? destination}) {
    _lastProgressUpdate.remove(id);
    _update(
      id,
      (t) => t.copyWith(
        status: TransferStatus.done,
        doneBytes: t.totalBytes,
        destination: destination,
      ),
    );
  }

  void _update(int id, TransferTask Function(TransferTask t) change) {
    if (!ref.mounted) return;
    state = [for (final t in state) t.id == id ? change(t) : t];
  }
}
