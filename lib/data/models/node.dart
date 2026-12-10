/// The two machines CeleauCloud manages.
enum NodeKind {
  pi('Raspberry Pi', 'Pi'),
  nas('NAS Server', 'NAS');

  const NodeKind(this.label, this.shortLabel);

  final String label;
  final String shortLabel;

  NodeKind get other => this == pi ? nas : pi;
}

enum SshAuthMethod {
  key('Private key'),
  password('Password');

  const SshAuthMethod(this.label);
  final String label;
}

/// Non-secret connection settings of a node (kept in shared_preferences).
/// Private keys, passphrases and passwords live in [SecureStore] only.
class NodeConfig {
  const NodeConfig({
    this.host = '',
    this.port = 22,
    this.username = '',
    this.authMethod = SshAuthMethod.key,
  });

  /// Tailscale IP (100.x.y.z) or MagicDNS hostname.
  final String host;
  final int port;
  final String username;
  final SshAuthMethod authMethod;

  bool get isConfigured => host.trim().isNotEmpty && username.trim().isNotEmpty;

  bool get isRoot => username.trim() == 'root';

  String get address => port == 22 ? host : '$host:$port';

  NodeConfig copyWith({
    String? host,
    int? port,
    String? username,
    SshAuthMethod? authMethod,
  }) => NodeConfig(
    host: host ?? this.host,
    port: port ?? this.port,
    username: username ?? this.username,
    authMethod: authMethod ?? this.authMethod,
  );

  Map<String, Object?> toJson() => {
    'host': host,
    'port': port,
    'username': username,
    'authMethod': authMethod.name,
  };

  factory NodeConfig.fromJson(Map<String, Object?> json) => NodeConfig(
    host: json['host'] as String? ?? '',
    port: (json['port'] as num?)?.toInt() ?? 22,
    username: json['username'] as String? ?? '',
    authMethod: SshAuthMethod.values.firstWhere(
      (m) => m.name == json['authMethod'],
      orElse: () => SshAuthMethod.key,
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is NodeConfig &&
      other.host == host &&
      other.port == port &&
      other.username == username &&
      other.authMethod == authMethod;

  @override
  int get hashCode => Object.hash(host, port, username, authMethod);
}

/// Secrets of a node, read from secure storage when a connection is opened.
class NodeSecrets {
  const NodeSecrets({
    this.privateKey,
    this.passphrase,
    this.password,
    this.sudoPassword,
  });

  final String? privateKey;
  final String? passphrase;
  final String? password;
  final String? sudoPassword;

  bool get hasPrivateKey => privateKey != null && privateKey!.trim().isNotEmpty;
  bool get hasPassword => password != null && password!.isNotEmpty;
  bool get hasSudoPassword => sudoPassword != null && sudoPassword!.isNotEmpty;

  @override
  String toString() => 'NodeSecrets(<redacted>)';
}

enum NodeSecret { privateKey, passphrase, password, sudoPassword }
