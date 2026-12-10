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

import 'package:bytechat/services/local_db.dart';
import 'package:flutter_test/flutter_test.dart';

/// Who may delete what, when a peer asks this phone to delete a message.
///
/// The request arrives over an authenticated link, so it is known *which*
/// peer sent it. What has to be checked is whether that peer has any right
/// to the message they named.
void main() {
  const alice = 'alice';
  const mallory = 'mallory';

  RemoteDelete decide({
    required String from,
    String? rowPeer,
    bool? outgoing,
    int? deleted,
  }) => LocalDb.decideRemoteDelete(
    fromPeer: from,
    rowPeer: rowPeer,
    rowOutgoing: outgoing,
    rowDeleted: deleted,
  );

  test('a peer can withdraw a message they sent us', () {
    expect(
      decide(from: alice, rowPeer: alice, outgoing: false, deleted: 0),
      RemoteDelete.tombstone,
    );
  });

  test('a peer cannot delete a message we sent them', () {
    // Same conversation, but the message is ours. Allowing this would let
    // anyone you talk to rewrite what you said.
    expect(
      decide(from: alice, rowPeer: alice, outgoing: true, deleted: 0),
      RemoteDelete.ignore,
    );
  });

  test('a peer cannot reach into a conversation with someone else', () {
    // Mallory names a message Alice sent. Ids are random, but a guessed or
    // leaked one must still be refused.
    expect(
      decide(from: mallory, rowPeer: alice, outgoing: false, deleted: 0),
      RemoteDelete.ignore,
    );
    expect(
      decide(from: mallory, rowPeer: alice, outgoing: true, deleted: 0),
      RemoteDelete.ignore,
    );
  });

  test('an id never seen is reserved, not shown', () {
    // The message may still be travelling by a slower route; reserving the
    // id is what stops it appearing after the deletion.
    expect(decide(from: alice), RemoteDelete.suppress);
  });

  test('a repeated request changes nothing', () {
    // Requests are resent until confirmed, so the same one arrives twice
    // whenever a confirmation is lost.
    expect(
      decide(from: alice, rowPeer: alice, outgoing: false, deleted: 1),
      RemoteDelete.ignore,
    );
    expect(
      decide(from: alice, rowPeer: alice, outgoing: false, deleted: 2),
      RemoteDelete.ignore,
    );
  });
}
