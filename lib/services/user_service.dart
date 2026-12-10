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

import '../models/user_model.dart';
import '../utils/helpers.dart';

class ConnectCode {
  const ConnectCode({required this.username, required this.pin});

  final String username;
  final String pin;

  String get docId => '${username}_$pin';

  String get display => '@$username · $pin';
}

class UsernameTakenException implements Exception {
  const UsernameTakenException(this.username);
  final String username;

  @override
  String toString() => '@$username is already taken';
}

/// Profiles and connect codes, whichever backend this install uses.
abstract class UserService {
  Stream<UserModel?> userStream(String uid);
  Future<UserModel?> getUser(String uid);
  Stream<ConnectCode?> myConnectCode(String uid);
  Future<UserModel?> lookupByConnectCode({
    required String username,
    required String pin,
  });
  Future<ConnectCode> claimUsername({
    required String uid,
    required String rawUsername,
  });
  Future<ConnectCode> rotatePin(String uid);
}

class FirebaseUserService implements UserService {
  FirebaseUserService();

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _usersRef =>
      _db.collection('users');

  CollectionReference<Map<String, dynamic>> get _usernamesRef =>
      _db.collection('usernames');

  CollectionReference<Map<String, dynamic>> get _connectRef =>
      _db.collection('connect');

  DocumentReference<Map<String, dynamic>> _privateDoc(String uid) =>
      _usersRef.doc(uid).collection('private').doc('connect');

  @override
  Stream<UserModel?> userStream(String uid) {
    return _usersRef
        .doc(uid)
        .snapshots()
        // Offline with nothing cached, Firestore reports the document as
        // missing — from its cache, not the server. That is "unknown", not
        // "no profile", and must not send anyone to set up a username.
        .where((doc) => doc.exists || !doc.metadata.isFromCache)
        .map((doc) {
          if (!doc.exists) return null;
          return UserModel.fromDoc(doc);
        });
  }

  @override
  Future<UserModel?> getUser(String uid) async {
    final doc = await _usersRef.doc(uid).get();
    if (!doc.exists) return null;
    return UserModel.fromDoc(doc);
  }

  @override
  Stream<ConnectCode?> myConnectCode(String uid) {
    return _privateDoc(uid).snapshots().map((doc) {
      final data = doc.data();
      if (data == null) return null;
      final username = data['username'] as String?;
      final pin = data['pin'] as String?;
      if (username == null || pin == null) return null;
      return ConnectCode(username: username, pin: pin);
    });
  }

  @override
  Future<UserModel?> lookupByConnectCode({
    required String username,
    required String pin,
  }) async {
    final handle = Username.normalize(username);
    if (Username.validate(handle) != null || !ConnectPin.isValid(pin)) {
      return null;
    }

    final doc = await _connectRef.doc('${handle}_$pin').get();
    if (!doc.exists) return null;

    final uid = doc.data()?['uid'] as String?;
    if (uid == null) return null;
    return getUser(uid);
  }

  @override
  Future<ConnectCode> claimUsername({
    required String uid,
    required String rawUsername,
  }) async {
    final username = Username.normalize(rawUsername);
    final error = Username.validate(username);
    if (error != null) throw ArgumentError(error);

    final code = ConnectCode(username: username, pin: ConnectPin.generate());
    final previous = await _readPrevious(uid);

    final batch = _db.batch();
    _releasePrevious(batch, previous, keepUsername: username);

    batch.set(_usernamesRef.doc(username), {'uid': uid});
    batch.set(_connectRef.doc(code.docId), {'uid': uid});
    batch.set(_usersRef.doc(uid), {
      'uid': uid,
      'username': username,
    }, SetOptions(merge: true));
    batch.set(_privateDoc(uid), {'username': username, 'pin': code.pin});

    await _commit(batch, username);
    return code;
  }

  @override
  Future<ConnectCode> rotatePin(String uid) async {
    final previous = await _readPrevious(uid);
    if (previous == null) {
      throw StateError('No username claimed yet');
    }

    final code = ConnectCode(
      username: previous.username,
      pin: ConnectPin.generate(),
    );

    final batch = _db.batch();
    batch.delete(_connectRef.doc(previous.docId));
    batch.set(_connectRef.doc(code.docId), {'uid': uid});
    batch.set(_privateDoc(uid), {'username': code.username, 'pin': code.pin});

    await _commit(batch, code.username);
    return code;
  }

  Future<ConnectCode?> _readPrevious(String uid) async {
    final snap = await _privateDoc(uid).get();
    final data = snap.data();
    if (data == null) return null;
    final username = data['username'] as String?;
    final pin = data['pin'] as String?;
    if (username == null || pin == null) return null;
    return ConnectCode(username: username, pin: pin);
  }

  void _releasePrevious(
    WriteBatch batch,
    ConnectCode? previous, {
    required String keepUsername,
  }) {
    if (previous == null) return;
    batch.delete(_connectRef.doc(previous.docId));
    if (previous.username != keepUsername) {
      batch.delete(_usernamesRef.doc(previous.username));
    }
  }

  Future<void> _commit(WriteBatch batch, String username) async {
    try {
      await batch.commit();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied' || e.code == 'already-exists') {
        throw UsernameTakenException(username);
      }
      rethrow;
    }
  }
}
