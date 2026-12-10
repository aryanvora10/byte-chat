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

import 'package:cloud_firestore/cloud_firestore.dart';

class UserModel {
  UserModel({
    required this.uid,
    required this.email,
    required this.displayName,
    this.username,
    this.publicKey,
    this.mascot,
    this.about = 'Hey there! I am using ByteChat.',
    required this.createdAt,
    this.lastSeen,
    this.isOnline = false,
    this.fcmToken,
  });

  factory UserModel.fromMap(Map<String, dynamic> map) {
    return UserModel(
      uid: map['uid'] as String? ?? '',
      email: map['email'] as String? ?? '',
      displayName: map['displayName'] as String? ?? '',
      username: map['username'] as String?,
      publicKey: map['publicKey'] as String?,
      mascot: map['mascot'] as String?,
      about: map['about'] as String? ?? 'Hey there! I am using ByteChat.',
      createdAt: _date(map['createdAt']) ?? DateTime.now(),
      lastSeen: _date(map['lastSeen']),
      isOnline: map['isOnline'] as bool? ?? false,
      fcmToken: map['fcmToken'] as String?,
    );
  }

  /// Firestore gives Timestamps; a self-hosted server, milliseconds.
  static DateTime? _date(Object? value) => switch (value) {
    Timestamp t => t.toDate(),
    int ms => DateTime.fromMillisecondsSinceEpoch(ms),
    DateTime d => d,
    _ => null,
  };

  factory UserModel.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? <String, dynamic>{};
    return UserModel.fromMap({...data, 'uid': doc.id});
  }

  final String uid;
  final String email;
  final String displayName;

  final String? username;

  final String? publicKey;

  final String? mascot;

  String about;
  final DateTime createdAt;
  DateTime? lastSeen;
  bool isOnline;
  String? fcmToken;

  Map<String, dynamic> toMap() => {
    'uid': uid,
    'email': email,
    'displayName': displayName,
    'username': username,
    'publicKey': publicKey,
    'mascot': mascot,
    'about': about,
    'createdAt': Timestamp.fromDate(createdAt),
    'lastSeen': lastSeen != null ? Timestamp.fromDate(lastSeen!) : null,
    'isOnline': isOnline,
    'fcmToken': fcmToken,
  };

  UserModel copyWith({
    String? displayName,
    String? username,
    String? publicKey,
    String? mascot,
    String? about,
    DateTime? lastSeen,
    bool? isOnline,
    String? fcmToken,
  }) {
    return UserModel(
      uid: uid,
      email: email,
      displayName: displayName ?? this.displayName,
      username: username ?? this.username,
      publicKey: publicKey ?? this.publicKey,
      mascot: mascot ?? this.mascot,
      about: about ?? this.about,
      createdAt: createdAt,
      lastSeen: lastSeen ?? this.lastSeen,
      isOnline: isOnline ?? this.isOnline,
      fcmToken: fcmToken ?? this.fcmToken,
    );
  }
}
