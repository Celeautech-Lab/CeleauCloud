/// A public link to a file or a folder of the server.
class CloudShare {
  const CloudShare({
    required this.hash,
    required this.path,
    required this.userId,
    this.expires,
    this.hasPassword = false,
  });

  /// Identifies the link; whoever knows it can open it.
  final String hash;

  /// Path inside the root of the account that made the link.
  final String path;

  /// Account that made the link.
  final int userId;

  /// Null = permanent.
  final DateTime? expires;
  final bool hasPassword;

  factory CloudShare.fromJson(Map<String, Object?> json) {
    final expire = (json['expire'] as num?)?.toInt() ?? 0;
    return CloudShare(
      hash: json['hash'] as String,
      path: json['path'] as String,
      userId: (json['userID'] as num?)?.toInt() ?? 0,
      expires: expire <= 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expire * 1000),
      hasPassword: json['hasPassword'] == true,
    );
  }
}
