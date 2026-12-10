/// Automatic upload of the phone's photos and videos. It only ever reads the
/// originals: nothing on the device is modified or deleted.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import '../cloud/cloud_backend.dart';
import '../cloud/safe_upload.dart';
import '../family/family_layout.dart';
import '../family/quota.dart';

class LocalMedia {
  const LocalMedia({
    required this.id,
    required this.name,
    required this.created,
    required this.modified,
    required this.file,
  });

  final String id;
  final String name;
  final DateTime created;
  final DateTime modified;

  /// The original, or null when the device cannot provide it.
  final Future<File?> Function() file;

  /// Changes when the picture is edited.
  String get key => '$id|${modified.millisecondsSinceEpoch}';
}

Future<String> sha256OfFile(File file) async {
  final digest = SHA256Digest();
  await for (final chunk in file.openRead()) {
    final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    digest.update(bytes, 0, bytes.length);
  }
  final out = Uint8List(digest.digestSize);
  digest.doFinal(out, 0);
  return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class BackupReport {
  int uploaded = 0;
  int alreadyThere = 0;
  int failed = 0;

  /// Why the run stopped early, if it did.
  String? stopped;

  @override
  String toString() => [
    '$uploaded uploaded',
    '$alreadyThere already saved',
    if (failed > 0) '$failed failed',
  ].join(', ');
}

class BackupEngine {
  BackupEngine({
    required this.backend,
    required this.home,
    required this.folder,
    required this.uploader,
    required this.loadDone,
    required this.saveDone,
  });

  final CloudBackend backend;
  final String home;

  /// Destination of the backup, inside [home].
  final String folder;
  final SafeUploader uploader;

  /// What this device already handled: media key to SHA-256.
  final Future<Map<String, String>> Function() loadDone;
  final Future<void> Function(Map<String, String> done) saveDone;

  /// SHA-256 of everything ever backed up by any device of this account.
  String get indexPath =>
      fbPath.join(FamilyLayout.appData(home), 'backup-index.json');

  Future<Set<String>> _readIndex() async {
    try {
      final j = jsonDecode(
        utf8.decode(await backend.readBytes(indexPath, maxBytes: 32 << 20)),
      );
      return ((j as Map)['sha256'] as List).cast<String>().toSet();
    } on CloudException catch (e) {
      if (e.isNotFound) return {};
      rethrow;
    } catch (_) {
      // Damaged: rebuilt. Existing files are still recognised by checksum.
      return {};
    }
  }

  Future<void> _addToIndex(Set<String> index, String hash) async {
    // Another device may have added entries meanwhile.
    index
      ..addAll(await _readIndex())
      ..add(hash);
    await backend.createFolder(FamilyLayout.appData(home));
    await backend.writeBytes(
      indexPath,
      utf8.encode(jsonEncode({'version': 1, 'sha256': index.toList()})),
      overwrite: true,
    );
  }

  Future<BackupReport> run(
    List<LocalMedia> media, {
    required CancelToken cancel,
    void Function(int done, int total, String name)? onProgress,
  }) async {
    final report = BackupReport();
    final done = await loadDone();
    final index = await _readIndex();
    final folders = <String>{};
    var position = 0;
    for (final item in media) {
      if (cancel.isCancelled) break;
      onProgress?.call(position++, media.length, item.name);
      final known = done[item.key];
      if (known != null && index.contains(known)) {
        report.alreadyThere++;
        continue;
      }
      try {
        final file = await item.file();
        if (file == null) {
          report.failed++;
          continue;
        }
        final hash = await sha256OfFile(file);
        if (index.contains(hash)) {
          report.alreadyThere++;
        } else {
          final target = fbPath.join(
            folder,
            '${item.created.year}',
            item.created.month.toString().padLeft(2, '0'),
          );
          if (folders.add(target)) await backend.createFolder(target);
          final length = await file.length();
          // Interrupted between the upload and the index: the file is there.
          if (await _sameFile(fbPath.join(target, item.name), length, hash)) {
            report.alreadyThere++;
          } else {
            await uploader.upload(
              folder: target,
              name: item.name,
              source: UploadSource.file(file, length),
              // Same content, same temporary file: resumes across restarts.
              id: hash.substring(0, 12),
              cancel: cancel,
            );
            report.uploaded++;
          }
          await _addToIndex(index, hash);
        }
        done[item.key] = hash;
        await saveDone(done);
      } on TransferCancelled {
        break;
      } on QuotaExceeded catch (e) {
        report.stopped = '$e';
        break;
      } on CloudUnreachableException catch (e) {
        report.stopped = e.message;
        break;
      } on CloudAuthException catch (e) {
        report.stopped = e.message;
        break;
      } catch (e) {
        report.failed++;
      }
    }
    return report;
  }

  Future<bool> _sameFile(String path, int length, String hash) async {
    try {
      final existing = await backend.stat(path);
      if (existing.isDir || existing.size != length) return false;
      return await backend.sha256(path) == hash;
    } on CloudException catch (e) {
      if (e.isNotFound) return false;
      rethrow;
    }
  }
}
