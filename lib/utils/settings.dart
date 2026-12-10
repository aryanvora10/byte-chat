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

import '../models/attachment.dart';

import 'mascots.dart';

class AppSettings {
  AppSettings._();

  /// Prefix for settings that belong to one space (account), not the
  /// device: a picture, carrier choices. Empty for the first space, so its
  /// settings keep their original keys.
  static String scope = '';

  static const String _readReceipts = 'read_receipts_enabled';

  static Future<bool> readReceiptsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_readReceipts) ?? true;
  }

  static Future<void> setReadReceiptsEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_readReceipts, value);
  }

  static const String _backgroundDelivery = 'background_delivery_enabled';

  /// Whether to keep a foreground service running so messages can arrive
  /// while the app is away.
  ///
  /// Off by default. It costs a permanent notification that Android does not
  /// allow to be hidden, and most of what it bought is now covered by a push
  /// plus collecting on resume.
  static Future<bool> backgroundDeliveryEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_backgroundDelivery) ?? false;
  }

  static Future<void> setBackgroundDeliveryEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_backgroundDelivery, value);
  }

  static const String _senderInNotifications = 'notification_show_sender';

  static Future<bool> showSenderInNotifications() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_senderInNotifications) ?? true;
  }

  static Future<void> setShowSenderInNotifications(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_senderInNotifications, value);
  }

  static const String _preferRadio = 'radio_preferred';

  /// Whether a verified radio link is tried before the internet.
  ///
  /// Off by default: radio is slow and every frame is visible to anyone with
  /// a receiver. On for going off grid on purpose, and for testing the radio
  /// with phones that also have internet — otherwise the direct channel wins
  /// and radio is never used.
  static Future<bool> preferRadio() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_preferRadio) ?? false;
  }

  static Future<void> setPreferRadio(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_preferRadio, value);
  }

  static const String _preferBluetooth = 'bluetooth_preferred';

  /// Whether a contact in Bluetooth range is sent to over Bluetooth even
  /// when a direct internet link to them is open. Nothing then crosses the
  /// internet while they are in range. Falls back to the usual order when
  /// they are not.
  static Future<bool> preferBluetooth() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_preferBluetooth) ?? false;
  }

  static Future<void> setPreferBluetooth(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_preferBluetooth, value);
  }

  static const String _nearbyAutoLink = 'bluetooth_auto_link';

  /// Whether phones found in range are connected to automatically, to see
  /// whether they belong to contacts. Off, that happens only during a
  /// search started by hand.
  static Future<bool> nearbyAutoLink() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_nearbyAutoLink) ?? true;
  }

  static Future<void> setNearbyAutoLink(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_nearbyAutoLink, value);
  }

  static String _identityKey(String uid) => 'identity_$uid';

  /// The handle and name last read from the server for [uid], so the app
  /// can open without it.
  static Future<({String username, String displayName})?> cachedIdentity(
    String uid,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_identityKey(uid));
    if (saved == null || saved.length != 2 || saved[0].isEmpty) return null;
    return (username: saved[0], displayName: saved[1]);
  }

  static Future<void> cacheIdentity(
    String uid, {
    required String username,
    required String displayName,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_identityKey(uid), [username, displayName]);
  }

  static const String _mutedPeers = 'muted_peers';

  /// The muted conversations, mirrored out of the encrypted database.
  ///
  /// The database is the authority, but a push arrives in a background
  /// isolate that holds no key and no open database, and a notification is
  /// not worth unlocking one for. [MessageService] rewrites this list from
  /// the database on every change, so it cannot drift.
  static Future<Set<String>> mutedPeers() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_mutedPeers) ?? const <String>[]).toSet();
  }

  static Future<void> setMutedPeers(Iterable<String> uids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_mutedPeers, uids.toList());
  }

  static const String _recentStickers = 'recent_stickers';
  static const int _recentLimit = 8;

  /// Stickers sent from this device, most recent first.
  static Future<List<String>> recentStickers() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_recentStickers) ?? const [];
  }

  static Future<void> noteStickerSent(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final recent = [
      name,
      ...(prefs.getStringList(_recentStickers) ?? const <String>[]).where(
        (n) => n != name,
      ),
    ].take(_recentLimit).toList();
    await prefs.setStringList(_recentStickers, recent);
  }

  static String get _ownAvatar => '${scope}own_avatar';

  /// Our own profile picture's description. The file is encrypted in the
  /// media store; this holds the key to it, in app-private storage.
  static Future<AvatarRef?> ownAvatar() async {
    final prefs = await SharedPreferences.getInstance();
    return AvatarRef.tryParse(prefs.getString(_ownAvatar));
  }

  static Future<void> setOwnAvatar(AvatarRef? avatar) async {
    final prefs = await SharedPreferences.getInstance();
    if (avatar == null) {
      await prefs.remove(_ownAvatar);
    } else {
      await prefs.setString(_ownAvatar, avatar.encode());
    }
  }

  // Carriers: see docs/carriers.md. Everything off until chosen.
  static String get _carryForOthers => '${scope}carry_for_others';
  static String get _carryBudgetMb => '${scope}carry_budget_mb';
  static String get _sendViaCarriers => '${scope}send_via_carriers';
  static String get _carrierReadNotify => '${scope}carrier_read_notify';

  /// Whether this phone carries sealed copies for contacts.
  static Future<bool> carryForOthers() async =>
      (await SharedPreferences.getInstance()).getBool(_carryForOthers) ?? false;

  static Future<void> setCarryForOthers(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_carryForOthers, value);

  /// How much this phone will hold for others.
  static Future<int> carryBudgetMb() async =>
      (await SharedPreferences.getInstance()).getInt(_carryBudgetMb) ?? 20;

  static Future<void> setCarryBudgetMb(int value) async =>
      (await SharedPreferences.getInstance()).setInt(_carryBudgetMb, value);

  /// Whether messages to someone unreachable are handed to carriers.
  static Future<bool> sendViaCarriers() async =>
      (await SharedPreferences.getInstance()).getBool(_sendViaCarriers) ??
      false;

  static Future<void> setSendViaCarriers(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_sendViaCarriers, value);

  /// Whether to ask the recipient to say, back through carriers, when a
  /// carried message is read. Their own read-receipt setting still decides.
  static Future<bool> carrierReadNotify() async =>
      (await SharedPreferences.getInstance()).getBool(_carrierReadNotify) ??
      true;

  static Future<void> setCarrierReadNotify(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(
        _carrierReadNotify,
        value,
      );

  static const String _mascot = 'mascot_name';

  static Future<String?> mascot() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_mascot);
    return Mascots.isValid(stored) ? stored : null;
  }

  static Future<void> setMascot(String? name) async {
    final prefs = await SharedPreferences.getInstance();
    if (name == null || name.isEmpty) {
      await prefs.remove(_mascot);
    } else {
      await prefs.setString(_mascot, name);
    }
  }
}
