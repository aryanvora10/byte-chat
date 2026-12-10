import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bytechat/utils/safety_number.dart';

String _key(int seed) =>
    base64Encode(List<int>.generate(32, (i) => (i * 7 + seed) & 0xFF));

void main() {
  final alice = _key(1);
  final bob = _key(2);

  test('both sides derive the same number regardless of order', () async {
    final fromAlice = await SafetyNumber.between(
      myPublicKey: alice,
      theirPublicKey: bob,
    );
    final fromBob = await SafetyNumber.between(
      myPublicKey: bob,
      theirPublicKey: alice,
    );

    // If this ever fails the whole feature is theatre: two people comparing
    // numbers would disagree even with no attacker present.
    expect(fromAlice!.digits, fromBob!.digits);
    expect(fromAlice.seed, fromBob.seed);
  });

  test('a substituted key changes the number', () async {
    final honest = await SafetyNumber.between(
      myPublicKey: alice,
      theirPublicKey: bob,
    );
    final swapped = await SafetyNumber.between(
      myPublicKey: alice,
      theirPublicKey: _key(3),
    );

    expect(honest!.digits, isNot(swapped!.digits));
    expect(honest.seed, isNot(swapped.seed));
  });

  test('renders eight groups of five digits', () async {
    final number = await SafetyNumber.between(
      myPublicKey: alice,
      theirPublicKey: bob,
    );

    expect(number!.digits, hasLength(8));
    for (final group in number.digits) {
      expect(group, matches(RegExp(r'^\d{5}$')));
    }
    expect(number.seed, matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('is null when a key is missing or malformed', () async {
    expect(
      await SafetyNumber.between(myPublicKey: null, theirPublicKey: bob),
      isNull,
    );
    expect(
      await SafetyNumber.between(myPublicKey: alice, theirPublicKey: ''),
      isNull,
    );
    expect(
      await SafetyNumber.between(
        myPublicKey: alice,
        theirPublicKey: 'not base64!!',
      ),
      isNull,
    );
  });
}
