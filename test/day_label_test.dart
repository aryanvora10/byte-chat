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

import 'package:bytechat/utils/helpers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A Thursday.
  final now = DateTime(2026, 11, 19, 15, 30);
  String label(DateTime d) => TimeFmt.dayLabel(d, now: now);

  test('today and yesterday by name, whatever the hour', () {
    expect(label(DateTime(2026, 11, 19, 0, 1)), 'Today');
    expect(label(DateTime(2026, 11, 18, 23, 59)), 'Yesterday');
    expect(label(DateTime(2026, 11, 18, 0, 0)), 'Yesterday');
  });

  test('the rest of the past week by weekday', () {
    expect(label(DateTime(2026, 11, 17)), 'Tuesday');
    expect(label(DateTime(2026, 11, 13)), 'Friday');
  });

  test('a week or more ago by date', () {
    // Exactly seven days back is last Thursday: "Thursday" would be ambiguous
    // with today, so it gets its date.
    expect(label(DateTime(2026, 11, 12)), '12 November');
    expect(label(DateTime(2026, 3, 2)), '2 March');
  });

  test('the year only once it is not this one', () {
    expect(label(DateTime(2025, 12, 31)), '31 December 2025');
  });

  test('a clock change does not turn yesterday into today', () {
    // Midnight to midnight across a spring-forward night is 23 hours.
    final afterChange = DateTime(2026, 3, 30, 10);
    expect(
      TimeFmt.dayLabel(DateTime(2026, 3, 29, 1), now: afterChange),
      'Yesterday',
    );
  });

  test('days are told apart by calendar date, not by 24-hour spans', () {
    expect(
      TimeFmt.sameDay(DateTime(2026, 1, 1, 23, 59), DateTime(2026, 1, 2, 0, 0)),
      isFalse,
    );
    expect(
      TimeFmt.sameDay(DateTime(2026, 1, 2, 0, 0), DateTime(2026, 1, 2, 23, 59)),
      isTrue,
    );
  });
}
