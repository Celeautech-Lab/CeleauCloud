/// Server-side permissions of an account.
class CloudPermissions {
  const CloudPermissions({
    this.admin = false,
    this.execute = false,
    this.create = false,
    this.rename = false,
    this.modify = false,
    this.delete = false,
    this.share = false,
    this.download = false,
  });

  /// A family member: manages their own files and shares them by link,
  /// nothing else.
  static const member = CloudPermissions(
    create: true,
    rename: true,
    modify: true,
    delete: true,
    share: true,
    download: true,
  );

  /// The server needs both to make or open a link.
  bool get canShare => share && download;

  CloudPermissions withSharing(bool allowed) => CloudPermissions(
    admin: admin,
    execute: execute,
    create: create,
    rename: rename,
    modify: modify,
    delete: delete,
    share: allowed,
    download: allowed || download,
  );

  final bool admin;
  final bool execute;
  final bool create;
  final bool rename;
  final bool modify;
  final bool delete;
  final bool share;
  final bool download;

  Map<String, Object?> toJson() => {
    'admin': admin,
    'execute': execute,
    'create': create,
    'rename': rename,
    'modify': modify,
    'delete': delete,
    'share': share,
    'download': download,
  };

  factory CloudPermissions.fromJson(Map<String, Object?> json) {
    bool read(String key) => json[key] == true;
    return CloudPermissions(
      admin: read('admin'),
      execute: read('execute'),
      create: read('create'),
      rename: read('rename'),
      modify: read('modify'),
      delete: read('delete'),
      share: read('share'),
      download: read('download'),
    );
  }
}

/// A server-side allow / deny rule on a path.
class CloudRule {
  const CloudRule({
    required this.allow,
    this.path = '',
    this.regex = false,
    this.pattern = '',
  });

  const CloudRule.allow(String path) : this(allow: true, path: path);
  const CloudRule.deny(String path) : this(allow: false, path: path);

  final bool allow;
  final String path;
  final bool regex;

  /// Regular expression, when [regex] is true.
  final String pattern;

  Map<String, Object?> toJson() => {
    'allow': allow,
    'path': path,
    'regex': regex,
    if (regex) 'regexp': {'raw': pattern},
  };

  factory CloudRule.fromJson(Map<String, Object?> json) {
    final regexp = json['regexp'];
    return CloudRule(
      allow: json['allow'] == true,
      path: json['path'] as String? ?? '',
      regex: json['regex'] == true,
      pattern: regexp is Map ? (regexp['raw'] as String? ?? '') : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CloudRule &&
      other.allow == allow &&
      other.path == path &&
      other.regex == regex &&
      other.pattern == pattern;

  @override
  int get hashCode => Object.hash(allow, path, regex, pattern);

  @override
  String toString() =>
      '${allow ? 'allow' : 'deny'} ${regex ? '/$pattern/' : path}';
}

/// An account of the file server.
class CloudUser {
  const CloudUser({
    required this.id,
    required this.username,
    required this.permissions,
    this.scope = '',
    this.rules = const [],
    this.hideDotfiles = false,
  });

  final int id;
  final String username;
  final CloudPermissions permissions;

  /// Only sent to administrators; empty otherwise.
  final String scope;
  final List<CloudRule> rules;
  final bool hideDotfiles;

  bool get isAdmin => permissions.admin;

  CloudUser copyWith({
    CloudPermissions? permissions,
    String? scope,
    List<CloudRule>? rules,
    bool? hideDotfiles,
  }) => CloudUser(
    id: id,
    username: username,
    permissions: permissions ?? this.permissions,
    scope: scope ?? this.scope,
    rules: rules ?? this.rules,
    hideDotfiles: hideDotfiles ?? this.hideDotfiles,
  );

  factory CloudUser.fromJson(Map<String, Object?> json) {
    final perm = json['perm'];
    final rules = json['rules'];
    return CloudUser(
      id: (json['id'] as num?)?.toInt() ?? 0,
      username: json['username'] as String? ?? '',
      scope: json['scope'] as String? ?? '',
      permissions: CloudPermissions.fromJson(
        perm is Map<String, Object?> ? perm : const {},
      ),
      rules: [
        if (rules is List)
          for (final r in rules.whereType<Map<String, Object?>>())
            CloudRule.fromJson(r),
      ],
      hideDotfiles: json['hideDotfiles'] == true,
    );
  }
}
