import 'dart:io';

import 'package:bytechat_server/client.dart';
import 'package:bytechat_server/src/protocol/handshake.dart';

/// Connects to a server through one address and reports whether the
/// handshake — which proves the server's key — succeeds. Joins nothing.
Future<void> main(List<String> args) async {
  final found = await ServerClient.discoverOnNetwork(
    wait: const Duration(seconds: 2),
  );
  if (found.isEmpty) {
    stdout.writeln('no server answered on this network');
    exit(1);
  }
  final server = found.first;
  stdout.writeln(
    'server "${server.name}", key ${serverFingerprint(server.serverKey)}',
  );
  final client = ServerClient(
    identity: await Bsp.newKeyPair(),
    serverKey: server.serverKey,
    addresses: [args.first],
    discover: false,
  );
  await client.start();
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (!client.online && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  stdout.writeln(
    client.online
        ? 'handshake OK via ${client.via} — server key verified'
        : 'could not complete the handshake via ${args.first}',
  );
  await client.dispose();
  exit(client.online ? 0 : 2);
}
