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

import 'dart:io';
import 'dart:typed_data';

/// The one STUN message WebRTC needs from a server: "what address do you
/// see me at?" (RFC 5389 Binding). Running it on the self-hosted server
/// means direct links need no third party — not even a public STUN server.
class Stun {
  Stun._();

  static const int _magic = 0x2112A442;
  static const int _bindingRequest = 0x0001;
  static const int _bindingSuccess = 0x0101;
  static const int _xorMappedAddress = 0x0020;

  /// The response to a Binding request from [from], or null if [packet] is
  /// not one.
  static Uint8List? answer(List<int> packet, InternetAddress from, int port) {
    if (packet.length < 20) return null;
    final view = ByteData.sublistView(Uint8List.fromList(packet));
    if (view.getUint16(0) != _bindingRequest) return null;
    if (view.getUint32(4) != _magic) return null;
    if (view.getUint16(2) + 20 != packet.length) return null;
    final transaction = packet.sublist(8, 20);

    final raw = from.rawAddress;
    final v6 = raw.length == 16;
    final value = BytesBuilder();
    final head = ByteData(4)
      ..setUint8(0, 0)
      ..setUint8(1, v6 ? 0x02 : 0x01)
      ..setUint16(2, port ^ (_magic >> 16));
    value.add(head.buffer.asUint8List());
    final mask = [
      ...(ByteData(4)..setUint32(0, _magic)).buffer.asUint8List(),
      ...transaction,
    ];
    value.add([for (var i = 0; i < raw.length; i++) raw[i] ^ mask[i]]);
    final attr = value.toBytes();

    final out = BytesBuilder();
    final header = ByteData(20)
      ..setUint16(0, _bindingSuccess)
      ..setUint16(2, 4 + attr.length)
      ..setUint32(4, _magic);
    final headerBytes = header.buffer.asUint8List();
    headerBytes.setRange(8, 20, transaction);
    out.add(headerBytes);
    out.add(
      (ByteData(4)
            ..setUint16(0, _xorMappedAddress)
            ..setUint16(2, attr.length))
          .buffer
          .asUint8List(),
    );
    out.add(attr);
    return out.toBytes();
  }

  /// Reads XOR-MAPPED-ADDRESS back out of a response; for tests.
  static ({InternetAddress address, int port})? mapped(List<int> response) {
    final view = ByteData.sublistView(Uint8List.fromList(response));
    if (response.length < 20 || view.getUint16(0) != _bindingSuccess) {
      return null;
    }
    var at = 20;
    while (at + 4 <= response.length) {
      final type = view.getUint16(at);
      final length = view.getUint16(at + 2);
      if (type == _xorMappedAddress) {
        final family = view.getUint8(at + 5);
        final port = view.getUint16(at + 6) ^ (_magic >> 16);
        final mask = [
          ...(ByteData(4)..setUint32(0, _magic)).buffer.asUint8List(),
          ...response.sublist(8, 20),
        ];
        final n = family == 0x02 ? 16 : 4;
        final raw = [
          for (var i = 0; i < n; i++) response[at + 8 + i] ^ mask[i],
        ];
        return (
          address: InternetAddress.fromRawAddress(Uint8List.fromList(raw)),
          port: port,
        );
      }
      at += 4 + ((length + 3) & ~3);
    }
    return null;
  }
}
