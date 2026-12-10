//    ByteChat
//    Copyright (C) 2026 Saurabh Kumar Yadav
//
//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'dart:math';

/// Who may join a server.
enum JoinPolicy {
  /// Only with an invite code from the owner.
  invite,

  /// Anyone may ask; the owner approves. An invite skips the wait.
  approval,

  /// Anyone who has the server's link code.
  open,
}

enum MemberStatus { pending, active }

class Member {
  Member({
    required this.uid,
    required this.publicKey,
    required this.username,
    required this.displayName,
    this.about = '',
    this.mascot,
    required this.pin,
    required this.status,
    required this.joinedAt,
    this.lastSeen,
    this.invite,
  });

  factory Member.fromJson(Map<String, dynamic> json) => Member(
    uid: json['uid'] as String,
    publicKey: json['publicKey'] as String,
    username: json['username'] as String,
    displayName: json['displayName'] as String? ?? '',
    about: json['about'] as String? ?? '',
    mascot: json['mascot'] as String?,
    pin: json['pin'] as String,
    status: MemberStatus.values.byName(json['status'] as String? ?? 'active'),
    joinedAt: DateTime.fromMillisecondsSinceEpoch(json['joinedAt'] as int),
    lastSeen: json['lastSeen'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['lastSeen'] as int),
    invite: json['invite'] as String?,
  );

  final String uid;
  final String publicKey;
  String username;
  String displayName;
  String about;
  String? mascot;
  String pin;
  MemberStatus status;
  final DateTime joinedAt;
  DateTime? lastSeen;

  /// The invite they joined with, so the owner can see who brought whom.
  final String? invite;

  bool get active => status == MemberStatus.active;

  Map<String, dynamic> toJson() => {
    'uid': uid,
    'publicKey': publicKey,
    'username': username,
    'displayName': displayName,
    'about': about,
    'mascot': mascot,
    'pin': pin,
    'status': status.name,
    'joinedAt': joinedAt.millisecondsSinceEpoch,
    'lastSeen': lastSeen?.millisecondsSinceEpoch,
    'invite': invite,
  };

  /// What other members may see.
  Map<String, dynamic> publicProfile({required bool online}) => {
    'uid': uid,
    'publicKey': publicKey,
    'username': username,
    'displayName': displayName,
    'about': about,
    'mascot': mascot,
    'isOnline': online,
    'lastSeen': lastSeen?.millisecondsSinceEpoch,
  };
}

class Invite {
  Invite({
    required this.code,
    required this.createdAt,
    this.note = '',
    this.maxUses = 1,
    this.uses = 0,
    this.expiresAt,
  });

  factory Invite.fromJson(Map<String, dynamic> json) => Invite(
    code: json['code'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
    note: json['note'] as String? ?? '',
    maxUses: json['maxUses'] as int? ?? 1,
    uses: json['uses'] as int? ?? 0,
    expiresAt: json['expiresAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['expiresAt'] as int),
  );

  /// Short and easy to read aloud: no 0/O, 1/I/L.
  static String newCode() {
    const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    final chars = List.generate(10, (_) => alphabet[random.nextInt(31)]);
    return '${chars.sublist(0, 5).join()}-${chars.sublist(5).join()}';
  }

  final String code;
  final DateTime createdAt;
  String note;

  /// 0 for unlimited.
  int maxUses;
  int uses;
  DateTime? expiresAt;

  bool usableAt(DateTime now) =>
      (maxUses == 0 || uses < maxUses) &&
      (expiresAt == null || now.isBefore(expiresAt!));

  Map<String, dynamic> toJson() => {
    'code': code,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'note': note,
    'maxUses': maxUses,
    'uses': uses,
    'expiresAt': expiresAt?.millisecondsSinceEpoch,
  };
}

/// One sealed message waiting for its recipient. The server cannot read
/// [body]; it holds it until the recipient acknowledges it, or it expires.
class Mail {
  Mail({
    required this.id,
    required this.from,
    required this.to,
    required this.body,
    required this.at,
  });

  factory Mail.fromJson(Map<String, dynamic> json) => Mail(
    id: json['id'] as String,
    from: json['from'] as String,
    to: json['to'] as String,
    body: json['body'] as String,
    at: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
  );

  final String id;
  final String from;
  final String to;
  final String body;
  final DateTime at;

  int get size => body.length;

  Map<String, dynamic> toJson() => {
    'id': id,
    'from': from,
    'to': to,
    'body': body,
    'at': at.millisecondsSinceEpoch,
  };

  Map<String, dynamic> toEvent() => {
    'ev': 'mail',
    'id': id,
    'from': from,
    'body': body,
    'at': at.millisecondsSinceEpoch,
  };
}

class ServerConfig {
  ServerConfig({
    this.name = 'my server',
    this.port = 47800,
    this.policy = JoinPolicy.invite,
    this.upnp = true,
    this.discovery = true,
    this.hostnames = const [],
    this.retentionDays = 30,
    this.quotaMb = 50,
  });

  factory ServerConfig.fromJson(Map<String, dynamic> json) => ServerConfig(
    name: json['name'] as String? ?? 'my server',
    port: json['port'] as int? ?? 47800,
    policy: JoinPolicy.values.byName(json['policy'] as String? ?? 'invite'),
    upnp: json['upnp'] as bool? ?? true,
    discovery: json['discovery'] as bool? ?? true,
    hostnames: [
      for (final h in json['hostnames'] as List? ?? const [])
        if (h is String) h,
    ],
    retentionDays: json['retentionDays'] as int? ?? 30,
    quotaMb: json['quotaMb'] as int? ?? 50,
  );

  String name;
  int port;
  JoinPolicy policy;

  /// Ask the router to forward the port, so phones away from home can
  /// reach the server.
  bool upnp;

  /// Answer phones looking for the server on the local network.
  bool discovery;

  /// Names that always lead here — a dynamic-DNS name, a Tailscale name,
  /// a tunnel URL. The surest way to stay reachable as addresses change.
  List<String> hostnames;

  /// Mail no one collected is dropped after this many days.
  int retentionDays;

  /// Most mail held for any one member, in megabytes.
  int quotaMb;

  Map<String, dynamic> toJson() => {
    'name': name,
    'port': port,
    'policy': policy.name,
    'upnp': upnp,
    'discovery': discovery,
    'hostnames': hostnames,
    'retentionDays': retentionDays,
    'quotaMb': quotaMb,
  };
}
