import 'dart:io';
import 'dart:math';

import '../../core/utils/file_names.dart';
import 'cloud_backend.dart';

/// Bytes to upload, readable again from any position (to resume).
class UploadSource {
  const UploadSource({required this.length, required this.open});

  UploadSource.file(File file, this.length)
    : open = ((start, end) => file.openRead(start, end));

  /// For sources that can only be read from the beginning.
  UploadSource.stream(Stream<List<int>> Function() read, this.length)
    : open = ((start, end) => sliceStream(read(), start, end - start));

  final int length;

  /// Bytes from [start] (included) to [end] (excluded).
  final Stream<List<int>> Function(int start, int end) open;
}

/// Skips [start] bytes of [source] and yields the following [length] bytes.
Stream<List<int>> sliceStream(
  Stream<List<int>> source,
  int start,
  int length,
) async* {
  var skip = start;
  var left = length;
  if (left <= 0) return;
  await for (var chunk in source) {
    if (skip >= chunk.length) {
      skip -= chunk.length;
      continue;
    }
    if (skip > 0) {
      chunk = chunk.sublist(skip);
      skip = 0;
    }
    if (chunk.length >= left) {
      yield chunk.sublist(0, left);
      return;
    }
    left -= chunk.length;
    yield chunk;
  }
}

/// Short random identifier of one upload job. The same id resumes the same
/// temporary file.
String newUploadId() {
  final random = Random.secure();
  return List.generate(
    6,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Uploads that never leave a truncated file under its real name and never
/// overwrite anything:
///
/// 1. the data goes to a hidden temporary file, in resumable chunks;
/// 2. its size on the server is checked;
/// 3. it is renamed to a name that is free.
class SafeUploader {
  SafeUploader(
    this.backend, {
    this.chunkSize = 8 << 20,
    this.atomic = true,
    this.checkRoom,
  });

  final CloudBackend backend;
  final int chunkSize;

  /// False for accounts that may not rename: the file is then uploaded to its
  /// final (free) name directly.
  final bool atomic;

  /// Throws when [bytes] more do not fit in [folder] (quota).
  final Future<void> Function(String folder, int bytes)? checkRoom;

  static String temporaryName(String name, String id) {
    var short = name;
    while (short.length > 60) {
      short = short.substring(0, short.length - 1);
    }
    return '.$short.$id.part';
  }

  Future<Set<String>> _names(String folder) async =>
      (await backend.list(folder)).items.map((i) => i.name).toSet();

  Future<FbItem?> _statOrNull(String path) async {
    try {
      return await backend.stat(path);
    } on CloudException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  /// Uploads [source] as [name] (or a free variant of it) into [folder] and
  /// returns the final path. After a failure, calling again with the same [id]
  /// resumes.
  Future<String> upload({
    required String folder,
    required String name,
    required UploadSource source,
    required String id,
    required CancelToken cancel,
    void Function(int sentBytes)? onProgress,
  }) async {
    final target = atomic
        ? fbPath.join(folder, temporaryName(name, id))
        : fbPath.join(folder, uniqueFileName(await _names(folder), name));
    var created = false;
    try {
      await _send(folder, target, source, cancel, onProgress, () => created = true);
      final stored = await backend.stat(target);
      if (stored.size != source.length) {
        await backend.delete(target);
        throw CloudException(
          'The size of "$name" on the server does not match '
          '(${stored.size} instead of ${source.length} bytes). Upload it again.',
        );
      }
      if (!atomic) return target;
      return await _publish(target, folder, name);
    } on TransferCancelled {
      // Only ever removes the file this job wrote itself.
      if (atomic || created) {
        try {
          await backend.delete(target);
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> _send(
    String folder,
    String target,
    UploadSource source,
    CancelToken cancel,
    void Function(int sentBytes)? onProgress,
    void Function() onCreated,
  ) async {
    cancel.throwIfCancelled();
    var offset = atomic ? await backend.uploadOffset(target) : null;
    if (offset == null) {
      final existing = atomic ? await _statOrNull(target) : null;
      // Fully received before the connection dropped: only the rename is left.
      if (existing != null && source.length > 0 && existing.size == source.length) {
        return;
      }
      await checkRoom?.call(folder, source.length - (existing?.size ?? 0));
      if (source.length == 0) {
        await backend.writeBytes(target, const [], overwrite: existing != null);
        onCreated();
        return;
      }
      // Overwriting only ever concerns this job's own temporary file.
      await backend.createUpload(
        target,
        length: source.length,
        overwrite: existing != null,
      );
      onCreated();
      offset = 0;
    }
    var position = offset;
    onProgress?.call(position);
    while (position < source.length) {
      cancel.throwIfCancelled();
      final size = min(chunkSize, source.length - position);
      final base = position;
      final next = await backend.appendUpload(
        target,
        offset: position,
        length: size,
        data: source.open(position, position + size),
        onProgress: (sent) => onProgress?.call(base + sent),
        cancel: cancel,
      );
      if (next <= position) {
        throw const CloudException('The server did not accept the data.');
      }
      position = next;
    }
  }

  Future<String> _publish(String temporary, String folder, String name) async {
    final taken = await _names(folder);
    for (var attempt = 0; ; attempt++) {
      final candidate = uniqueFileName(taken, name);
      final path = fbPath.join(folder, candidate);
      try {
        await backend.moveTo(temporary, path);
        return path;
      } on CloudException catch (e) {
        if (!e.isConflict || attempt >= 5) rethrow;
        taken.add(candidate);
      }
    }
  }
}
