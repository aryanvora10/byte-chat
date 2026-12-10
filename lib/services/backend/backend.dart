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

import 'package:shared_preferences/shared_preferences.dart';

/// Which world this install lives in.
enum BackendMode {
  /// ByteChat's own Firebase project: accounts, signalling, presence, push.
  /// Messages still never go through it.
  cloud,

  /// A server the owner runs themselves with the ByteChat Server app.
  /// Firebase is never initialised and never contacted.
  selfHosted;

  static const String _key = 'backend_mode';

  /// Null on a fresh install, before the owner has chosen.
  static Future<BackendMode?> saved() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_key);
    return BackendMode.values.where((m) => m.name == name).firstOrNull;
  }

  static Future<void> save(BackendMode? mode) async {
    final prefs = await SharedPreferences.getInstance();
    if (mode == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, mode.name);
    }
  }
}

/// What the message service needs from "the server", whichever it is.
///
/// Everything here is metadata or sealed: profiles, presence, "someone has
/// mail for you" flags, and — on a self-hosted server only — sealed mail.
abstract class Backend {
  BackendMode get mode;

  /// A public profile: `username`, `displayName`, `about`, `mascot`,
  /// `publicKey`, `isOnline` (bool) and `lastSeen` (DateTime). Null if
  /// unknown or unreachable. Never waits more than a few seconds.
  Future<Map<String, dynamic>?> profile(String uid);

  /// Fires with the peer's liveness whenever it changes.
  Stream<bool> watchOnline(String uid);

  /// Tells the server (and so the peer's push) that mail is waiting.
  Future<void> markWaiting(String peerUid, {required int pending});

  Future<void> clearWaiting(String peerUid);

  /// Uids of peers who flagged they have something for us.
  Stream<String> waitingSenders();

  Future<List<String>> waitingNow();

  /// Messages arriving through the server itself: the retired Firebase
  /// relay being drained, or a self-hosted mailbox.
  Stream<({String peerUid, Map<String, dynamic> payload})> inbound();

  /// A push or server nudge: `(type, peerUid)`.
  Stream<({String? type, String? peerUid})> wakes();

  /// Whether this backend can hold sealed mail for a peer.
  bool get canDeposit => false;

  /// Leaves [envelope], sealed to [publicKey], for [peerUid]. With
  /// [keep] false it is passed on only if they are connected right now.
  Future<bool> deposit({
    required String peerUid,
    required String publicKey,
    required String id,
    required Map<String, dynamic> envelope,
    required bool keep,
  }) async => false;

  /// Whether [peerUid] is reachable through the server right now, for
  /// traffic that cannot wait (picture chunks, carrier exchanges).
  bool liveVia(String peerUid) => false;

  /// STUN and TURN servers for direct links.
  List<Map<String, dynamic>> iceServers();

  /// A hint about where the server is, to share with a contact on the same
  /// server; null when there is nothing to share.
  Map<String, dynamic>? addressHint() => null;

  /// Takes a contact's hint about where the server is.
  void takeAddressHint(Map<String, dynamic> hint) {}

  Future<void> dispose() async {}
}
