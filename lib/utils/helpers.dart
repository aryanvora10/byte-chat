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

import 'package:intl/intl.dart';

class TimeFmt {
  TimeFmt._();

  static String chatTime(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final date = DateTime(dt.year, dt.month, dt.day);

    if (date == today) {
      return DateFormat('h:mm a').format(dt);
    }
    if (date == today.subtract(const Duration(days: 1))) {
      return 'Yesterday';
    }
    if (now.difference(dt).inDays < 7) {
      return DateFormat('EEE').format(dt);
    }
    return DateFormat('dd/MM/yyyy').format(dt);
  }

  static String messageTime(DateTime dt) {
    return DateFormat('h:mm a').format(dt);
  }

  static bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// The heading over a day's messages: "Today", "Yesterday", the weekday
  /// within the last week, and past that the date — with the year only once
  /// it stops being this one.
  static String dayLabel(DateTime day, {DateTime? now}) {
    final today = now ?? DateTime.now();
    // Counted on UTC calendar dates. Local midnights are 23 or 25 hours
    // apart across a clock change, and inDays would then call yesterday
    // "Today".
    final date = DateTime.utc(day.year, day.month, day.day);
    final midnight = DateTime.utc(today.year, today.month, today.day);
    final daysAgo = midnight.difference(date).inDays;
    if (daysAgo == 0) return 'Today';
    if (daysAgo == 1) return 'Yesterday';
    if (daysAgo > 1 && daysAgo < 7) return DateFormat('EEEE').format(day);
    if (day.year == today.year) return DateFormat('d MMMM').format(day);
    return DateFormat('d MMMM yyyy').format(day);
  }

  /// Unambiguous date and time, for the message details sheet where
  /// "Yesterday" is exactly what the reader is trying to pin down.
  static String fullTime(DateTime dt) {
    return DateFormat('d MMM yyyy · h:mm a').format(dt);
  }

  static String lastSeen(DateTime? dt) {
    if (dt == null) return 'last seen recently';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return DateFormat('dd/MM/yyyy').format(dt);
  }
}

class Username {
  Username._();

  static const int minLength = 3;
  static const int maxLength = 20;

  static final RegExp _pattern = RegExp(r'^[a-z0-9_]{3,20}$');

  static String normalize(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.startsWith('@')) s = s.substring(1);
    return s;
  }

  static String? validate(String raw) {
    final s = normalize(raw);
    if (s.isEmpty) return 'Enter a username';
    if (s.length < minLength) return 'At least $minLength characters';
    if (s.length > maxLength) return 'At most $maxLength characters';
    if (!_pattern.hasMatch(s)) {
      return 'Only lowercase letters, numbers and _';
    }
    return null;
  }
}

class ConnectPin {
  ConnectPin._();

  static const int length = 6;

  static final Random _random = Random.secure();

  static bool isValid(String pin) =>
      pin.length == length && RegExp(r'^[0-9]{6}$').hasMatch(pin);

  static String generate() {
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(_random.nextInt(10));
    }
    return buffer.toString();
  }
}

class Presence {
  Presence._();

  static const Duration heartbeatInterval = Duration(seconds: 45);

  static const Duration staleAfter = Duration(minutes: 2);

  static bool isLive({required bool isOnline, DateTime? lastSeen}) {
    if (!isOnline || lastSeen == null) return false;
    return DateTime.now().difference(lastSeen) < staleAfter;
  }
}

class Initials {
  Initials._();

  static String of(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }
}
