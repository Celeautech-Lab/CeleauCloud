/// Storage quotas. FileBrowser has none, so the app checks them before every
/// upload, copy or move.
library;

import 'dart:convert';

import '../../core/utils/format.dart';
import '../cloud/cloud_backend.dart';
import 'family_layout.dart';
import 'session.dart';

const gibibyte = 1 << 30;
const tebibyte = 1 << 40;

/// "250" GB or "2" TB to bytes. Null when empty (no limit); throws
/// [FormatException] when it is not a positive number.
int? parseQuota(String text, {required bool terabytes}) {
  final value = text.trim().replaceAll(',', '.');
  if (value.isEmpty) return null;
  final number = double.tryParse(value);
  if (number == null || !number.isFinite || number <= 0 || number > 1000000) {
    throw const FormatException('Enter a positive number, or nothing for no limit');
  }
  return (number * (terabytes ? tebibyte : gibibyte)).round();
}

/// Space kept free by default when promising quotas: disks of one pool never
/// have exactly the same size, and parity has its own overhead.
const defaultQuotaMargin = 32 * gibibyte;

/// What may still be promised as quotas.
class Allocation {
  const Allocation({
    required this.capacity,
    required this.margin,
    required this.assigned,
    this.leftover = 0,
  });

  /// Total size of the file system seen by the server; 0 when unknown.
  final int capacity;
  final int margin;

  /// Sum of the quotas already given (accounts and shared folder).
  final int assigned;

  /// Space taken by personal folders whose account is gone.
  final int leftover;

  /// Negative when the quotas no longer fit (a disk was removed).
  int get assignable => capacity - margin - assigned - leftover;

  bool get overcommitted => capacity > 0 && assigned > 0 && assignable < 0;

  String get overcommitWarning =>
      'The quotas add up to ${formatBytes(assigned)}, more than the '
      '${formatBytes(capacity)} of the server minus the '
      '${formatBytes(margin)} margin'
      '${leftover > 0 ? ' and the ${formatBytes(leftover)} of folders without an account' : ''}'
      '. Nothing is deleted: lower some quotas or add a disk.';
}

class OverAllocation implements Exception {
  const OverAllocation(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Throws when changing a quota from [previous] to [next] would promise more
/// than the disks hold. Lowering or removing a quota is always allowed.
void ensureAllocatable(
  Allocation now, {
  required int? previous,
  required int? next,
}) {
  final before = previous ?? 0;
  if (next == null || next <= before) return;
  if (now.capacity <= 0) {
    throw const OverAllocation(
      'The server did not report its capacity, so this quota cannot be '
      'checked. Try again later.',
    );
  }
  if (next - before <= now.assignable) return;
  final room = now.assignable + before;
  throw OverAllocation(
    'Not enough space for this quota: at most '
    '${formatBytes(room < 0 ? 0 : room)} can be given here (capacity '
    '${formatBytes(now.capacity)}, margin ${formatBytes(now.margin)}, already '
    'given ${formatBytes(now.assigned)}'
    '${now.leftover > 0 ? ', folders without an account ${formatBytes(now.leftover)}' : ''}).',
  );
}

class QuotaExceeded implements Exception {
  const QuotaExceeded({
    required this.area,
    required this.limit,
    required this.used,
    required this.needed,
  });

  final String area;
  final int limit;
  final int used;
  final int needed;

  @override
  String toString() =>
      'Not enough room in $area: ${formatBytes(needed)} needed, but '
      '${formatBytes(used)} of the ${formatBytes(limit)} quota are already '
      'used (the trash counts too).';
}

void ensureFits({
  required String area,
  required int? limit,
  required int used,
  required int needed,
}) {
  if (limit == null || needed <= 0) return;
  if (used + needed > limit) {
    throw QuotaExceeded(area: area, limit: limit, used: used, needed: needed);
  }
}

/// Bytes of the user's files. The trash counts, the app's own data does not.
int totalSize(Iterable<FbItem> items) => items.fold(
  0,
  (sum, i) =>
      i.isDir || i.path.contains('/.celeau/') ? sum : sum + (i.size ?? 0),
);

int? _bytes(Object? v) => v is num && v > 0 ? v.toInt() : null;

/// Status file inside each member's folder, written by the administrator app.
class MemberFile {
  const MemberFile({
    this.quota,
    this.familyQuota,
    this.lastParitySync,
    this.autoShutdownMinutes,
    this.mustChangePassword = false,
  });

  final int? quota;
  final int? familyQuota;

  /// Start of the last successful SnapRAID sync.
  final DateTime? lastParitySync;

  /// Idle delay of the NAS auto shutdown; 0 = off, null = not told.
  final int? autoShutdownMinutes;

  /// The password was chosen by the administrator: the app asks the member to
  /// replace it.
  final bool mustChangePassword;

  MemberFile copyWith({
    int? Function()? quota,
    int? Function()? familyQuota,
    DateTime? lastParitySync,
    int? autoShutdownMinutes,
    bool? mustChangePassword,
  }) => MemberFile(
    quota: quota == null ? this.quota : quota(),
    familyQuota: familyQuota == null ? this.familyQuota : familyQuota(),
    lastParitySync: lastParitySync ?? this.lastParitySync,
    autoShutdownMinutes: autoShutdownMinutes ?? this.autoShutdownMinutes,
    mustChangePassword: mustChangePassword ?? this.mustChangePassword,
  );

  bool sameAs(MemberFile other) =>
      quota == other.quota &&
      familyQuota == other.familyQuota &&
      lastParitySync == other.lastParitySync &&
      autoShutdownMinutes == other.autoShutdownMinutes &&
      mustChangePassword == other.mustChangePassword;

  List<int> encode() => utf8.encode(
    jsonEncode({
      'version': 1,
      'quotaBytes': quota,
      'familyQuotaBytes': familyQuota,
      'lastParitySync': lastParitySync?.toUtc().toIso8601String(),
      'autoShutdownMinutes': autoShutdownMinutes,
      'mustChangePassword': mustChangePassword,
    }),
  );

  factory MemberFile.decode(List<int> bytes) {
    final j = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    return MemberFile(
      quota: _bytes(j['quotaBytes']),
      mustChangePassword: j['mustChangePassword'] == true,
      familyQuota: _bytes(j['familyQuotaBytes']),
      lastParitySync: DateTime.tryParse(j['lastParitySync'] as String? ?? ''),
      autoShutdownMinutes: switch (j['autoShutdownMinutes']) {
        final num n when n >= 0 => n.toInt(),
        _ => null,
      },
    );
  }

  /// An empty file when there is none. A damaged file throws: an unverifiable
  /// quota blocks uploads rather than being ignored.
  static Future<MemberFile> read(CloudBackend backend, String home) async {
    final List<int> bytes;
    try {
      bytes = await backend.readBytes(
        FamilyLayout.memberFile(home),
        maxBytes: 64 << 10,
      );
    } on CloudException catch (e) {
      if (e.isNotFound) return const MemberFile();
      rethrow;
    }
    try {
      return MemberFile.decode(bytes);
    } catch (_) {
      throw const CloudException(
        'Your quota file on the server is damaged. Ask your administrator to '
        'save your quota again.',
      );
    }
  }
}

/// The administrator's master copy of the quotas.
class QuotaBook {
  QuotaBook({Map<String, int>? users, this.family, this.margin})
    : users = users ?? {};

  final Map<String, int> users;
  int? family;

  /// Chosen by the administrator; null = [defaultQuotaMargin].
  int? margin;

  /// Sum of the quotas of [accounts] and of the shared folder.
  int assignedTo(Iterable<String> accounts) => accounts.fold(
    family ?? 0,
    (sum, name) => sum + (users[name] ?? 0),
  );

  List<int> encode() => utf8.encode(
    jsonEncode({
      'version': 1,
      'users': users,
      'family': family,
      'margin': margin,
    }),
  );

  factory QuotaBook.decode(List<int> bytes) {
    final j = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    final users = j['users'];
    return QuotaBook(
      users: {
        if (users is Map<String, Object?>)
          for (final e in users.entries)
            if (_bytes(e.value) != null) e.key: _bytes(e.value)!,
      },
      family: _bytes(j['family']),
      margin: switch (j['margin']) {
        final num n when n >= 0 => n.toInt(),
        _ => null,
      },
    );
  }
}

/// The quota that applies to what an administrator puts in [folder]: that of
/// the member whose folder it is, or of the shared folder. Null elsewhere.
({String area, int? limit, String label})? quotaAreaOf(
  QuotaBook book,
  String folder,
) {
  if (FamilyLayout.isWithinOrEqual(FamilyLayout.shared, folder)) {
    return (area: FamilyLayout.shared, limit: book.family, label: 'the Family folder');
  }
  if (!fbPath.isWithin(FamilyLayout.usersRoot, folder)) return null;
  final name = fbPath.split(fbPath.relative(folder, from: FamilyLayout.usersRoot)).first;
  return (
    area: FamilyLayout.homeOf(name),
    limit: book.users[name],
    label: 'the folder of $name',
  );
}

/// Before the server itself copies [bytes] into [folder]: such a copy goes
/// through none of the usual checks.
Future<void> ensureImportFits(
  CloudBackend backend,
  QuotaBook book,
  String folder,
  int bytes,
) async {
  final area = quotaAreaOf(book, folder);
  final limit = area?.limit;
  if (area == null || limit == null) return;
  ensureFits(
    area: area.label,
    limit: limit,
    used: await backend.exists(area.area)
        ? totalSize(await backend.listRecursive(area.area))
        : 0,
    needed: bytes,
  );
}

/// Checks that new data fits in the quota of the folder receiving it.
class QuotaGuard {
  QuotaGuard(this.backend, this.session);

  final CloudBackend backend;
  final CloudSession session;

  static const _cacheFor = Duration(seconds: 30);
  final Map<String, ({DateTime at, int used})> _used = {};

  /// The quota area of [folder]: the personal folder, the shared one, or null.
  String? areaOf(String folder) {
    if (!session.hasFamilyHome) return null;
    for (final area in [session.home, ?session.shared]) {
      if (FamilyLayout.isWithinOrEqual(area, folder)) return area;
    }
    return null;
  }

  Future<void> checkRoom(String folder, int bytes) async {
    final area = areaOf(folder);
    if (area == null || bytes <= 0) return;
    final member = await MemberFile.read(backend, session.home);
    final personal = area == session.home;
    final limit = personal ? member.quota : member.familyQuota;
    if (limit == null) return;
    // Listing a large folder for every file of a batch is slow: the total is
    // kept briefly, with accepted uploads added to it.
    var entry = _used[area];
    if (entry == null ||
        DateTime.now().difference(entry.at) > _cacheFor ||
        entry.used + bytes > limit) {
      entry = (
        at: DateTime.now(),
        used: totalSize(await backend.listRecursive(area)),
      );
    }
    ensureFits(
      area: personal ? 'your folder' : 'the Family folder',
      limit: limit,
      used: entry.used,
      needed: bytes,
    );
    _used[area] = (at: entry.at, used: entry.used + bytes);
  }

  /// Before copying or moving [items] into [folder]. Moving inside the same
  /// area adds nothing.
  Future<void> checkTransfer(
    List<FbItem> items,
    String folder, {
    required bool move,
  }) async {
    final area = areaOf(folder);
    if (area == null) return;
    var bytes = 0;
    for (final item in items) {
      if (move && areaOf(item.path) == area) continue;
      bytes += item.isDir
          ? totalSize(await backend.listRecursive(item.path))
          : item.size ?? (await backend.stat(item.path)).size ?? 0;
    }
    await checkRoom(folder, bytes);
  }
}
