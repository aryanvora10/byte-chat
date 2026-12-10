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

import 'package:bytechat/models/contact.dart';
import 'package:bytechat/services/local_db.dart';
import 'package:flutter_test/flutter_test.dart';

Contact contact(String uid, {DateTime? pinnedAt}) => Contact(
  uid: uid,
  username: uid,
  displayName: uid,
  addedAt: DateTime(2026),
  pinnedAt: pinnedAt,
);

void main() {
  group('chat list order', () {
    final day = DateTime(2026, 5, 1);
    DateTime at(int hour) => day.add(Duration(hours: hour));

    List<String> ordered(List<({Contact who, DateTime active})> rows) {
      final copy = [...rows]
        ..sort(
          (a, b) => ConversationOrder.compare(a.who, a.active, b.who, b.active),
        );
      return [for (final row in copy) row.who.uid];
    }

    test('without pins, the most recent conversation leads', () {
      expect(
        ordered([
          (who: contact('old'), active: at(1)),
          (who: contact('new'), active: at(9)),
          (who: contact('mid'), active: at(5)),
        ]),
        ['new', 'mid', 'old'],
      );
    });

    test('a pinned conversation outranks a newer unpinned one', () {
      expect(
        ordered([
          (who: contact('busy'), active: at(9)),
          (who: contact('pinned', pinnedAt: at(2)), active: at(1)),
        ]),
        ['pinned', 'busy'],
      );
    });

    test('a quiet pinned chat keeps its place as others move', () {
      // The point of pinning: it does not drift down the list just because
      // the person has not written for a week.
      final quiet = contact('quiet', pinnedAt: at(3));
      expect(
        ordered([
          (who: contact('chatty'), active: at(20)),
          (who: quiet, active: day.subtract(const Duration(days: 7))),
        ]),
        ['quiet', 'chatty'],
      );
    });

    test('pins are ordered by when they were pinned, newest first', () {
      expect(
        ordered([
          (who: contact('first', pinnedAt: at(1)), active: at(9)),
          (who: contact('second', pinnedAt: at(4)), active: at(2)),
        ]),
        ['second', 'first'],
      );
    });

    test('pinned at the same instant falls back to activity', () {
      // Two rows that compare equal would otherwise swap places between
      // rebuilds, because List.sort is not stable.
      final when = at(3);
      expect(
        ordered([
          (who: contact('stale', pinnedAt: when), active: at(1)),
          (who: contact('fresh', pinnedAt: when), active: at(8)),
        ]),
        ['fresh', 'stale'],
      );
    });
  });

  group('search patterns', () {
    test('plain text is wrapped for a contains match', () {
      expect(LocalDb.likePattern('dinner'), '%dinner%');
    });

    test('a percent sign is matched literally, not as a wildcard', () {
      // Unescaped this is "%%100%%", which LIKE matches against everything.
      expect(LocalDb.likePattern('100%'), r'%100\%%');
    });

    test('an underscore does not stand in for any character', () {
      expect(LocalDb.likePattern('a_b'), r'%a\_b%');
    });

    test('a backslash is escaped before the wildcards it would escape', () {
      // Escaping in the other order turns the user's own backslash into an
      // escape character and swallows the following letter.
      expect(LocalDb.likePattern(r'a\b'), r'%a\\b%');
      expect(LocalDb.likePattern(r'\%'), r'%\\\%%');
    });
  });
}
