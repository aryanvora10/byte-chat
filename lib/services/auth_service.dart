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

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';

import '../models/user_model.dart';
import '../utils/helpers.dart';
import '../utils/settings.dart';
import 'crypto_service.dart';
import 'push_api.dart';
import 'user_service.dart';

/// Who is signed in, whichever backend this install uses.
abstract class AuthService extends ChangeNotifier {
  String? get currentUid;
  bool get isLoggedIn => currentUid != null;
  bool get isAnonymous => false;

  Future<void> signOut();
  Future<void> updateDisplayName(String newName);
  Future<void> updateAbout(String about);
  Future<void> publishDeviceIdentity() async {}

  // Email accounts exist only on ByteChat cloud.
  Future<void> signUp({
    required String email,
    required String password,
    required String displayName,
    required String username,
  }) => throw UnsupportedError('Email accounts are a ByteChat cloud feature');

  Future<void> signIn({required String email, required String password}) =>
      throw UnsupportedError('Email accounts are a ByteChat cloud feature');

  Future<void> signInAnonymously() =>
      throw UnsupportedError('Guest accounts are a ByteChat cloud feature');

  Future<void> linkEmailPassword({
    required String email,
    required String password,
  }) => throw UnsupportedError('Email accounts are a ByteChat cloud feature');

  Future<void> sendPasswordReset(String email) =>
      throw UnsupportedError('Email accounts are a ByteChat cloud feature');
}

/// ByteChat cloud accounts: Firebase Auth, with presence in Firestore.
class FirebaseAuthService extends AuthService with WidgetsBindingObserver {
  FirebaseAuthService() {
    WidgetsBinding.instance.addObserver(this);
    _userSub = _auth.userChanges().listen((user) async {
      _firebaseUser = user;
      notifyListeners();
      if (user != null) {
        await _ensureUserDoc(user);
        await _setOnline(true);
        await publishDeviceIdentity();
        _startHeartbeat();
      } else {
        _stopHeartbeat();
      }
    });
  }

  Timer? _heartbeat;
  StreamSubscription<User?>? _userSub;

  /// Leaving for a self-hosted server: say we are offline, and stop
  /// everything that would write to Firestore.
  Future<void> goingAway() async {
    _stopHeartbeat();
    await _userSub?.cancel();
    _userSub = null;
    await _tokenRefresh?.cancel();
    _tokenRefresh = null;
    final uid = currentUid;
    if (uid != null) await _setOnlineFalse(uid);
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(
      Presence.heartbeatInterval,
      (_) => _setOnline(true),
    );
  }

  void _stopHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final uid = currentUid;
    if (uid == null) return;

    switch (state) {
      case AppLifecycleState.resumed:
        _setOnline(true);
        _startHeartbeat();
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        _stopHeartbeat();
        _setOnlineFalse(uid);
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void dispose() {
    _stopHeartbeat();
    _userSub?.cancel();
    _tokenRefresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final UserService _users = FirebaseUserService();
  final CryptoService _crypto = CryptoService();

  User? _firebaseUser;

  User? get currentUser => _firebaseUser;
  @override
  String? get currentUid => _firebaseUser?.uid;

  @override
  bool get isAnonymous => _firebaseUser?.isAnonymous ?? false;

  @override
  Future<User> signUp({
    required String email,
    required String password,
    required String displayName,
    required String username,
  }) async {
    final error = Username.validate(username);
    if (error != null) throw ArgumentError(error);

    final cred = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password.trim(),
    );

    await cred.user!.updateDisplayName(displayName);
    await _ensureUserDoc(cred.user!, displayName: displayName);
    await _users.claimUsername(uid: cred.user!.uid, rawUsername: username);

    return cred.user!;
  }

  @override
  Future<User> signInAnonymously() async {
    final cred = await _auth.signInAnonymously();
    await _ensureUserDoc(cred.user!, displayName: 'Guest');
    return cred.user!;
  }

  @override
  Future<void> linkEmailPassword({
    required String email,
    required String password,
  }) async {
    final user = _firebaseUser;
    if (user == null) return;

    await user.linkWithCredential(
      EmailAuthProvider.credential(
        email: email.trim(),
        password: password.trim(),
      ),
    );
    await user.reload();
    _firebaseUser = _auth.currentUser;

    await _db.collection('users').doc(user.uid).set({
      'uid': user.uid,
      'email': email.trim(),
    }, SetOptions(merge: true));
    notifyListeners();
  }

  @override
  Future<User> signIn({required String email, required String password}) async {
    final cred = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password.trim(),
    );
    await _ensureUserDoc(cred.user!);
    _setOnline(true);
    return cred.user!;
  }

  @override
  Future<void> signOut() async {
    final uid = currentUid;
    if (uid != null) {
      await _setOnlineFalse(uid);
    }
    await _tokenRefresh?.cancel();
    _tokenRefresh = null;
    await PushApi.unregisterDevice();
    await _auth.signOut();
  }

  Future<void> _ensureUserDoc(User user, {String? displayName}) async {
    final ref = _db.collection('users').doc(user.uid);
    final snap = await ref.get();

    final name =
        displayName ??
        user.displayName ??
        user.email?.split('@').first ??
        'User';

    if (!snap.exists) {
      final model = UserModel(
        uid: user.uid,
        email: user.email ?? '',
        displayName: name,
        createdAt: DateTime.now(),
        lastSeen: DateTime.now(),
        isOnline: true,
      );
      await ref.set(model.toMap());
    } else {
      await ref.set({
        'uid': user.uid,
        'displayName': name,
        'email': user.email,
        'lastSeen': Timestamp.fromDate(DateTime.now()),
        'isOnline': true,
      }, SetOptions(merge: true));
    }
  }

  Future<void> _setOnline(bool online) async {
    final uid = currentUid;
    if (uid == null) return;
    await _db.collection('users').doc(uid).set({
      'uid': uid,
      'isOnline': online,
      'lastSeen': Timestamp.fromDate(DateTime.now()),
    }, SetOptions(merge: true));

    if (online) unawaited(PushApi.announceOnline());
  }

  Future<void> _setOnlineFalse(String uid) async {
    try {
      await _db.collection('users').doc(uid).set({
        'uid': uid,
        'isOnline': false,
        'lastSeen': Timestamp.fromDate(DateTime.now()),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Future<void> updateDisplayName(String newName) async {
    final user = _firebaseUser;
    if (user == null) return;
    await user.updateDisplayName(newName);
    await _db.collection('users').doc(user.uid).set({
      'displayName': newName,
    }, SetOptions(merge: true));
    notifyListeners();
  }

  @override
  Future<void> updateAbout(String about) async {
    final uid = currentUid;
    if (uid == null) return;
    await _db.collection('users').doc(uid).set({
      'about': about,
    }, SetOptions(merge: true));
  }

  StreamSubscription<String>? _tokenRefresh;

  @override
  Future<void> publishDeviceIdentity() async {
    final uid = currentUid;
    if (uid == null) return;

    try {
      final publicKey = await _crypto.publicKey();
      String? token;
      try {
        await FirebaseMessaging.instance.requestPermission();
        token = await FirebaseMessaging.instance.getToken();
      } catch (_) {}

      final identity = <String, dynamic>{
        'uid': uid,
        'publicKey': publicKey,
        'mascot': await AppSettings.mascot(),
      };
      if (token != null) identity['fcmToken'] = token;

      await _db
          .collection('users')
          .doc(uid)
          .set(identity, SetOptions(merge: true));

      if (token != null) await PushApi.registerDevice(token);
      _tokenRefresh ??= FirebaseMessaging.instance.onTokenRefresh.listen((t) {
        _db.collection('users').doc(uid).set({
          'fcmToken': t,
        }, SetOptions(merge: true));
        PushApi.registerDevice(t);
      });
    } catch (e) {
      debugPrint('Could not publish device identity: $e');
    }
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }
}
