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
import 'dart:convert';
import 'dart:math';

import 'package:bytechat/services/crypto_service.dart';
import 'package:bytechat/services/radio/radio_crypto.dart';
import 'package:bytechat/services/radio/radio_link.dart';
import 'package:bytechat/services/radio/radio_transport.dart';
import 'package:cryptography/cryptography.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// The radio protocol against a simulated channel that behaves like the real
/// hardware in the ways that broke the previous version:
///
/// * half duplex — a board hears nothing while it transmits;
/// * collisions — two overlapping packets are both lost;
/// * a board that parks its receiver briefly after reporting a packet;
/// * a board that mangles a line written while it is still transmitting,
///   and truncates one longer than 250 characters;
/// * random packet loss.
///
/// It runs on fake time, so minutes of radio traffic take moments.
void main() {
  final realDebugPrint = debugPrint;
  setUp(() => debugPrint = (String? message, {int? wrapWidth}) {});
  tearDown(() => debugPrint = realDebugPrint);

  // Both phones empty their queues the moment they link, at SF9 — each
  // frame three times longer on air than at SF7. Retries on fixed timers
  // and several frames in flight at once kept the two talking over each
  // other: most acks were lost and a few messages took a minute.
  for (final seed in [31, 32, 33, 34, 35, 36, 37, 38]) {
    test('at SF9, two backlogs drain without drowning each other '
        '(seed $seed)', () {
      _simulate(seed: seed, sf: 9, loss: 0.05, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        sim.introduce(a, b);
        await a.attach();
        await b.attach();
        await sim.until(() => a.canReach(b) && b.canReach(a), within: 60);

        final started = sim.async.elapsed;
        final sends = [
          for (var i = 0; i < 4; i++) a.send(b, 'from alice $i'),
          for (var i = 0; i < 4; i++) b.send(a, 'from bob $i'),
        ];
        final results = await Future.wait(sends);
        final took = sim.async.elapsed - started;
        if (const bool.fromEnvironment('RADIO_TIMING')) {
          // ignore: avoid_print
          print('seed $seed: 8 messages in ${took.inMilliseconds / 1000}s');
        }
        if (const bool.fromEnvironment('RADIO_DUMP')) {
          // ignore: avoid_print
          print('--- alice\n${a.log.join('\n')}\n--- bob\n${b.log.join('\n')}');
        }
        expect(results, everyElement(isTrue));
        expect(b.received.toSet(), {
          for (var i = 0; i < 4; i++) 'from alice $i',
        });
        expect(a.received.toSet(), {for (var i = 0; i < 4; i++) 'from bob $i'});
        // Eight messages, each with an ack, at ~1 s of airtime a frame and
        // 5% loss: typically 20-45 s; 60 allows for an unlucky run of
        // losses. The old behaviour lost messages outright.
        expect(took, lessThan(const Duration(seconds: 60)));
        sim.expectBoardsNeverMisused();
      });
    });
  }

  test('two phones link both ways and exchange messages', () {
    _simulate(seed: 1, (sim) async {
      final a = await sim.node('alice');
      final b = await sim.node('bob');
      sim.introduce(a, b);
      await a.attach();
      await b.attach();

      await sim.until(() => a.canReach(b) && b.canReach(a), within: 20);

      expect(await a.send(b, 'hi bob'), isTrue);
      expect(await b.send(a, 'hi alice'), isTrue);
      await sim.elapse(5);
      expect(b.received, ['hi bob']);
      expect(a.received, ['hi alice']);
      sim.expectBoardsNeverMisused();
      // On a clean channel a retransmission means we talked over ourselves.
      expect(sim.collisions, 0);
      expect(a.retransmissions + b.retransmissions, 0);
    });
  });

  test('phones switched on at the same instant still link', () {
    // Both hail at once, so their hellos cross. Twenty different timings.
    for (var seed = 0; seed < 20; seed++) {
      _simulate(seed: seed, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        sim.introduce(a, b);
        await Future.wait([a.attach(), b.attach()]);
        await sim.until(
          () => a.canReach(b) && b.canReach(a),
          within: 30,
          reason: 'seed $seed',
        );
        sim.expectBoardsNeverMisused();
      });
    }
  });

  test('links through heavy packet loss', () {
    for (var seed = 0; seed < 10; seed++) {
      _simulate(seed: seed, loss: 0.3, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        sim.introduce(a, b);
        await a.attach();
        await b.attach();
        await sim.until(
          () => a.canReach(b) && b.canReach(a),
          within: 180,
          reason: 'seed $seed',
        );
        sim.expectBoardsNeverMisused();
      });
    }
  });

  test('the simulation is not vacuous: nothing links when nothing arrives', () {
    _simulate(seed: 2, loss: 1.0, (sim) async {
      final a = await sim.node('alice');
      final b = await sim.node('bob');
      sim.introduce(a, b);
      await a.attach();
      await b.attach();
      await sim.elapse(120);
      expect(a.canReach(b), isFalse);
      expect(b.canReach(a), isFalse);
    });
  });

  test('messages cross a lossy channel, each exactly once', () {
    _simulate(seed: 21, loss: 0.2, (sim) async {
      final a = await sim.node('alice');
      final b = await sim.node('bob');
      sim.introduce(a, b);
      await a.attach();
      await b.attach();
      await sim.until(() => a.canReach(b) && b.canReach(a), within: 120);

      final sent = <String>[];
      for (var i = 0; i < 20; i++) {
        final body = 'message $i';
        if (!a.canReach(b)) {
          await sim.until(() => a.canReach(b), within: 120);
        }
        if (await a.send(b, body)) sent.add(body);
      }
      await sim.elapse(10);

      // Every message the radio reported as acknowledged really arrived.
      expect(b.received.toSet(), containsAll(sent));
      // A lost ack causes a retransmission, which must not be delivered twice.
      expect(b.received.length, b.received.toSet().length);
      expect(
        sent.length,
        greaterThanOrEqualTo(16),
        reason: '${sent.length}/20',
      );
      sim.expectBoardsNeverMisused();
    });
  });

  test('contacts who are not on the air do not drown out one who is', () {
    // The situation in the field log: one phone hailing three contacts, of
    // whom only one had a radio.
    for (var seed = 0; seed < 10; seed++) {
      _simulate(seed: seed, loss: 0.1, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        final absent = [await sim.node('carol'), await sim.node('dave')];
        sim.introduce(a, b);
        for (final other in absent) {
          sim.introduce(a, other);
        }
        await a.attach();
        await b.attach();
        await sim.until(
          () => a.canReach(b) && b.canReach(a),
          within: 60,
          reason: 'seed $seed',
        );
      });
    }
  });

  test('a phone that restarts is re-linked and can be messaged', () {
    _simulate(seed: 3, (sim) async {
      final a = await sim.node('alice');
      var b = await sim.node('bob');
      sim.introduce(a, b);
      await a.attach();
      await b.attach();
      await sim.until(() => a.canReach(b) && b.canReach(a), within: 20);

      // Bob's app is killed: every session and key it agreed is gone, while
      // Alice still believes the link is up.
      await b.kill();
      b = await sim.node('bob', identity: b.identity);
      sim.introduce(a, b);
      await b.attach();

      await sim.until(() => a.canReach(b) && b.canReach(a), within: 90);
      expect(await a.send(b, 'you back?'), isTrue);
      await sim.elapse(5);
      expect(b.received, ['you back?']);
      expect(a.retransmissions, 0);
    });
  });

  test('a peer that disappears stops being reachable', () {
    _simulate(seed: 5, (sim) async {
      final a = await sim.node('alice');
      final b = await sim.node('bob');
      sim.introduce(a, b);
      await a.attach();
      await b.attach();
      await sim.until(() => a.canReach(b), within: 20);

      await b.kill();
      await sim.until(() => !a.canReach(b), within: 150);
    });
  });

  test('a long message crosses in several frames', () {
    _simulate(seed: 7, (sim) async {
      final a = await sim.node('alice');
      final b = await sim.node('bob');
      sim.introduce(a, b);
      await a.attach();
      await b.attach();
      await sim.until(() => a.canReach(b) && b.canReach(a), within: 20);

      final long = List.generate(40, (i) => 'word$i').join(' ');
      expect(await a.send(b, long), isTrue);
      await sim.elapse(10);
      expect(b.received, [long]);
      expect(a.retransmissions, 0);
      sim.expectBoardsNeverMisused();
    });
  });

  group('an eavesdropper with their own board', () {
    test('cannot make an absent peer look present by replaying', () {
      _simulate(seed: 11, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        final eve = sim.recorder('eve');
        sim.introduce(a, b);

        // Bob hails Alice while she is away; Eve records it.
        await b.attach();
        await sim.elapse(15);
        await b.kill();
        expect(eve.heard, isNotEmpty);

        // Alice comes online. Eve plays back everything Bob ever sent.
        await a.attach();
        for (final frame in [...eve.heard]) {
          eve.transmit(frame);
          await sim.elapse(2);
        }
        await sim.elapse(30);
        expect(a.canReach(b), isFalse);
      });
    });

    test('cannot inject a message under a peer\'s tag', () {
      _simulate(seed: 13, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        final eve = sim.recorder('eve');
        sim.introduce(a, b);
        await a.attach();
        await b.attach();
        await sim.until(() => a.canReach(b) && b.canReach(a), within: 20);
        await a.send(b, 'the real one');
        await sim.elapse(5);

        // Replays of every captured frame, and a forged data frame addressed
        // from Alice's tag with a body Eve made up.
        for (final frame in [...eve.heard]) {
          eve.transmit(frame);
          await sim.elapse(2);
        }
        // Under the tag Alice really is using right now, so it reaches Bob's
        // decryption rather than being dropped as someone else's.
        final captured = eve.heard.firstWhere((f) => f.split('|')[2] == 'D');
        final tag = captured.split('|')[1];
        final forged = base64Encode(List.filled(80, 42));
        eve.transmit('B3|$tag|D|beef|0|1|$forged');
        await sim.elapse(5);

        expect(b.received, ['the real one']);
      });
    });

    test('cannot tell who is talking, or link one conversation to another', () {
      _simulate(seed: 17, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        final c = await sim.node('carol');
        final eve = sim.recorder('eve');
        sim.introduce(a, b);
        sim.introduce(a, c);
        await a.attach();
        await b.attach();
        await c.attach();
        await sim.until(
          () => a.canReach(b) && a.canReach(c) && b.canReach(a),
          within: 60,
        );
        await a.send(b, 'to bob');
        await a.send(c, 'to carol');
        await sim.elapse(5);

        Set<String> tags() => {for (final f in eve.heard) f.split('|')[1]};
        final early = tags();

        // Alice to Bob, Bob to Alice, Alice to Carol, Carol to Alice: four
        // unrelated values. Nothing marks Alice as common to both.
        expect(early.length, 4);
        for (final frame in eve.heard) {
          for (final node in [a, b, c]) {
            expect(frame, isNot(contains(node.uid)));
            expect(frame, isNot(contains(_legacyTag(node.uid))));
          }
        }

        // Into the next window, with the sessions kept alive meanwhile.
        await sim.elapse(RadioTransport.tagWindow.inSeconds);
        eve.heard.clear();
        await a.send(b, 'later');
        await a.send(c, 'later');
        await sim.elapse(5);
        expect(tags(), isNotEmpty);
        expect(tags().intersection(early), isEmpty);
        expect(b.received, ['to bob', 'later']);
      });
    });

    test('cannot read recorded messages with identity keys stolen later', () {
      _simulate(seed: 19, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        final eve = sim.recorder('eve');
        sim.introduce(a, b);
        await a.attach();
        await b.attach();
        await sim.until(() => a.canReach(b) && b.canReach(a), within: 20);
        expect(await a.send(b, 'the plan is at eight'), isTrue);
        await sim.elapse(5);

        // Eve now holds both identity keys and every frame ever sent.
        final aliceKeys = RadioCrypto(() async => a.identity);
        final bobKeys = RadioCrypto(() async => b.identity);
        final pair = await aliceKeys.pairWith(b.publicKey);

        List<int> aad(List<String> parts) =>
            utf8.encode('B3|${parts[1]}|${parts[2]}|${parts[3]}|${parts[5]}');
        final frames = [for (final f in eve.heard) f.split('|')];

        // She can open the whole handshake: both challenges, both one-off
        // public keys. The test would prove nothing if she could not.
        final hellos = <Uint8List>[];
        final answers = <Uint8List>[];
        for (final parts in frames) {
          final blob = base64Decode(parts[6]);
          for (final keys in [aliceKeys, bobKeys]) {
            final opened = await keys.open(packed: blob, aad: aad(parts));
            if (opened == null) continue;
            if (parts[2] == 'H') hellos.add(opened);
            if (parts[2] == 'A') answers.add(opened);
          }
        }
        expect(hellos, isNotEmpty);
        expect(answers, isNotEmpty);

        // Every session key she can build from that uses a static key where
        // the discarded one-off key belongs. None opens the message.
        final data = frames.where((parts) => parts[2] == 'D').toList();
        expect(data, isNotEmpty);
        var opened = 0;
        for (final hello in hellos) {
          for (final answer in answers) {
            final eI = hello.sublist(12);
            final eR = answer.sublist(24);
            for (final stolen in [a.identity, b.identity]) {
              for (final remote in [eI, eR]) {
                final keys = await RadioCrypto.deriveSession(
                  ephemeral: stolen,
                  remoteEphemeral: remote,
                  initiatorEphemeral: eI,
                  responderEphemeral: eR,
                  pairKey: pair.key,
                  initiatorChallenge: answer.sublist(0, 12),
                  responderChallenge: answer.sublist(12, 24),
                );
                for (final key in [
                  keys.initiatorToResponder,
                  keys.responderToInitiator,
                ]) {
                  for (final parts in data) {
                    final result = await RadioCrypto.decrypt(
                      key: key,
                      packed: base64Decode(parts[6]),
                      aad: aad(parts),
                    );
                    if (result != null) opened++;
                  }
                }
              }
            }
          }
        }
        expect(opened, 0);
      });
    });
  });

  group('keys and clocks', () {
    test('sessions are re-keyed on schedule without interrupting chat', () {
      _simulate(seed: 23, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob');
        sim.introduce(a, b);
        await a.attach();
        await b.attach();
        await sim.until(() => a.canReach(b) && b.canReach(a), within: 20);

        await sim.elapse(RadioTransport.rekeyAfter.inSeconds + 60);
        expect(a.log.where((l) => l.contains('re-keyed')), isNotEmpty);
        expect(b.log.where((l) => l.contains('re-keyed')), isNotEmpty);
        expect(a.log.where((l) => l.contains('lost')), isEmpty);

        expect(await a.send(b, 'still here'), isTrue);
        expect(await b.send(a, 'me too'), isTrue);
        await sim.elapse(5);
        expect(b.received, ['still here']);
        expect(a.received, ['me too']);
      });
    });

    test('phones whose clocks disagree by minutes still link', () {
      for (final minutes in [-9, 4, 12]) {
        _simulate(seed: 29, (sim) async {
          final a = await sim.node('alice');
          final b = await sim.node('bob', skew: Duration(minutes: minutes));
          sim.introduce(a, b);
          await a.attach();
          await b.attach();
          await sim.until(
            () => a.canReach(b) && b.canReach(a),
            within: 60,
            reason: 'bob $minutes minutes out',
          );
          expect(await a.send(b, 'hi'), isTrue);
        });
      }
    });

    test('phones whose clocks are far apart cannot link — a known limit', () {
      // The price of rotating tags: each phone reads the time off its own
      // clock. An hour out, they are listening for different tags.
      _simulate(seed: 31, (sim) async {
        final a = await sim.node('alice');
        final b = await sim.node('bob', skew: const Duration(hours: 1));
        sim.introduce(a, b);
        await a.attach();
        await b.attach();
        await sim.elapse(120);
        expect(a.canReach(b), isFalse);
      });
    });
  });
}

/// The routing tag the first radio version derived straight from a uid.
String _legacyTag(String uid) {
  var h = 0x811c9dc5;
  for (final unit in 'bytechat/radio/$uid'.codeUnits) {
    h ^= unit;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

// ---- the simulation ------------------------------------------------------

void _simulate(
  Future<void> Function(_Sim sim) body, {
  required int seed,
  double loss = 0,
  int sf = 7,
}) {
  fakeAsync((async) {
    final sim = _Sim(async, Random(seed), loss, sf: sf);
    Object? failure;
    StackTrace? trace;
    var finished = false;
    body(sim).then<void>(
      (_) => finished = true,
      onError: (Object e, StackTrace s) {
        failure = e;
        trace = s;
        finished = true;
      },
    );
    // Crypto runs as microtasks and the protocol on timers, so step time
    // until the scenario completes.
    for (var i = 0; i < 100000 && !finished; i++) {
      async.elapse(const Duration(milliseconds: 50));
    }
    sim.shutdown();
    async.elapse(const Duration(seconds: 5));
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    expect(finished, isTrue, reason: 'scenario did not finish');
  });
}

class _Sim {
  _Sim(this.async, this.random, this.loss, {this.sf = 7});

  /// Spreading factor the simulated boards run at, and report.
  final int sf;

  final FakeAsync async;
  final Random random;
  final double loss;
  final List<_SimLink> links = [];
  final List<_Node> nodes = [];
  final List<String> misuse = [];
  int collisions = 0;

  DateTime now() => DateTime.utc(2026).add(async.elapsed);

  Future<_Node> node(
    String name, {
    SimpleKeyPair? identity,
    Duration skew = Duration.zero,
  }) async {
    final pair = identity ?? await X25519().newKeyPair();
    final node = _Node(
      sim: this,
      skew: skew,
      uid: '${name}_${name.hashCode.toRadixString(36)}xyz',
      identity: pair,
      publicKey: base64Encode((await pair.extractPublicKey()).bytes),
    );
    nodes.add(node);
    return node;
  }

  _Recorder recorder(String name) => _Recorder(_SimLink(this, 'NODE-$name'));

  void introduce(_Node a, _Node b) {
    a.contacts[b.uid] = b.publicKey;
    b.contacts[a.uid] = a.publicKey;
    a.transport.setPeerKeys(Map.of(a.contacts));
    b.transport.setPeerKeys(Map.of(b.contacts));
  }

  Future<void> elapse(int seconds) =>
      Future<void>.delayed(Duration(seconds: seconds));

  Future<void> until(
    bool Function() condition, {
    required int within,
    String? reason,
  }) async {
    final deadline = async.elapsed + Duration(seconds: within);
    while (!condition()) {
      if (async.elapsed > deadline) {
        fail(
          'not true within ${within}s${reason == null ? '' : ' ($reason)'}\n'
          '${nodes.map((n) => '--- ${n.uid}\n${n.transport.log.value.join('\n')}').join('\n')}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  void expectBoardsNeverMisused() => expect(misuse, isEmpty);

  void shutdown() {
    for (final node in nodes) {
      if (!node.dead) unawaited(node.kill());
    }
  }

  // ---- the air ----

  final List<_Transmission> _onAir = [];

  void transmit(_SimLink from, String text) {
    final packet = '${from.name}|$text';
    final start = async.elapsed;
    final airtime = Duration(
      milliseconds: RadioTransport.airtimeMs(packet.length, sf),
    );
    final tx = _Transmission(from, text, start, start + airtime);
    for (final other in _onAir) {
      other.collided = true;
      tx.collided = true;
    }
    _onAir.add(tx);
    from.transmitting = true;
    from.history.add(tx);

    Timer(airtime, () {
      _onAir.remove(tx);
      from.transmitting = false;
      from.echo(text);
      for (final to in links) {
        if (identical(to, from) || !to.isConnected) continue;
        if (tx.collided) {
          collisions++;
          continue;
        }
        final deaf = to.history.any(
          (mine) => mine.start < tx.end && mine.end > tx.start,
        );
        if (deaf) continue;
        if (to.parkedUntil > tx.start) continue;
        if (random.nextDouble() < loss) continue;
        // Reporting a packet takes the board a moment, during which its
        // radio is parked and a new packet goes unheard.
        to.parkedUntil = async.elapsed + const Duration(milliseconds: 80);
        Timer(const Duration(milliseconds: 5), () => to.receive(from, text));
      }
    });
  }
}

class _Transmission {
  _Transmission(this.from, this.text, this.start, this.end);
  final _SimLink from;
  final String text;
  final Duration start;
  final Duration end;
  bool collided = false;
}

class _SimLink extends RadioLink {
  _SimLink(this.sim, this.name) {
    sim.links.add(this);
    spreadFactor = sim.sf;
  }

  final _Sim sim;
  final String name;
  bool transmitting = false;
  Duration parkedUntil = Duration.zero;
  final List<_Transmission> history = [];
  final List<String> heard = [];

  @override
  String get kind => 'SIM';

  @override
  String get target => name;

  @override
  Future<void> connect() async {
    nodeName = name;
    spreadFactor = 7;
    txPower = 2;
    setState(RadioLinkState.connected);
  }

  @override
  Future<void> disconnect() async {
    setState(RadioLinkState.idle);
  }

  @override
  void sendRaw(String jsonLine) {
    final doc = jsonDecode(jsonLine) as Map<String, dynamic>;
    if (doc['t'] != 'send') return;
    if (jsonLine.length >= 250) {
      sim.misuse.add('$name: line of ${jsonLine.length} chars truncated');
      return;
    }
    if (transmitting) {
      sim.misuse.add('$name: line written mid-transmission, mangled');
      return;
    }
    sim.transmit(this, doc['text'] as String);
  }

  void echo(String text) =>
      handleLine(jsonEncode({'t': 'tx', 'from': name, 'text': text}));

  void receive(_SimLink from, String text) {
    heard.add(text);
    handleLine(
      jsonEncode({
        't': 'rx',
        'from': from.name,
        'text': text,
        'rssi': -45,
        'snr': 9.5,
      }),
    );
  }
}

class _Recorder {
  _Recorder(this.link) {
    unawaited(link.connect());
  }

  final _SimLink link;
  List<String> get heard => link.heard;

  void transmit(String text) =>
      link.sendRaw(jsonEncode({'t': 'send', 'text': text}));
}

class _Node {
  _Node({
    required this.sim,
    required Duration skew,
    required this.uid,
    required this.identity,
    required this.publicKey,
  }) : transport = RadioTransport(
         crypto: CryptoService.withIdentity(identity),
         selfUid: uid,
         now: () => sim.now().add(skew),
         random: Random(uid.hashCode ^ sim.random.nextInt(1 << 30)),
       ) {
    _sub = transport.inbound.listen(
      (event) => received.add(event.payload['body'] as String),
    );
  }

  final _Sim sim;
  final String uid;
  final SimpleKeyPair identity;
  final String publicKey;
  final RadioTransport transport;
  final Map<String, String> contacts = {};
  final List<String> received = [];
  late final StreamSubscription<dynamic> _sub;
  bool dead = false;

  Future<void> attach() =>
      transport.attach(_SimLink(sim, 'NODE-${uid.substring(0, 3)}'));

  bool canReach(_Node other) => transport.canReach(other.uid);

  List<String> get log => transport.log.value;

  int get retransmissions =>
      log.where((line) => line.contains('no ack')).length;

  Future<bool> send(_Node to, String body) => transport.send(
    peerUid: to.uid,
    payload: {'t': 'msg', 'id': '${body.hashCode}', 'body': body},
  );

  /// Not awaited inside: stream cancellation hands back a root-zone future,
  /// which fake time never completes.
  Future<void> kill() async {
    dead = true;
    final link = transport.link;
    if (link is _SimLink) sim.links.remove(link);
    unawaited(_sub.cancel());
    unawaited(transport.dispose());
  }
}
