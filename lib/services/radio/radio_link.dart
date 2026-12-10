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

import 'package:flutter/foundation.dart';
import 'package:usb_serial/usb_serial.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

enum RadioLinkState { idle, connecting, connected, failed }

/// One frame heard on the air.
class RadioFrame {
  const RadioFrame({
    required this.node,
    required this.text,
    this.rssi,
    this.snr,
  });

  /// The bridge that relayed it — not the ByteChat identity, which lives
  /// inside [text].
  final String node;
  final String text;
  final int? rssi;
  final double? snr;

  String? get signal => rssi == null
      ? null
      : '$rssi dBm · SNR ${snr?.toStringAsFixed(1) ?? '?'} dB';
}

/// A connection to one LoRa bridge board.
///
/// The bridge speaks the same JSON over WiFi and USB, so only the byte
/// plumbing differs between subclasses:
///
///     out  {"t":"send","text":...}   {"t":"info"}
///     in   {"t":"info","node":..,"ssid":..,"sf":..,"pwr":..}
///          {"t":"rx","from":..,"text":..,"rssi":..,"snr":..}
///          {"t":"tx","from":..,"text":..}
///
/// The board is a dumb pipe: it neither knows nor needs to know that what it
/// carries is addressed and sealed. Everything above this class treats the
/// air as hostile.
abstract class RadioLink {
  final _frames = StreamController<RadioFrame>.broadcast();
  final _states = StreamController<RadioLinkState>.broadcast();
  final _transmitted = StreamController<String>.broadcast();

  Stream<RadioFrame> get frames => _frames.stream;
  Stream<RadioLinkState> get states => _states.stream;

  /// Text the board reports has actually left the antenna.
  ///
  /// This is the flow control. The board transmits with a blocking call and
  /// reads nothing while it does, so a second line written before this echo
  /// piles into a 256-byte serial buffer and splits.
  Stream<String> get transmitted => _transmitted.stream;

  RadioLinkState state = RadioLinkState.idle;

  String? nodeName;
  int? spreadFactor;
  int? txPower;

  /// How we are attached: "WiFi" or "USB".
  String get kind;

  /// What we attached to, before the board says its own name.
  String get target;

  Future<void> connect();
  Future<void> disconnect();
  void sendRaw(String jsonLine);

  bool get isConnected => state == RadioLinkState.connected;

  @protected
  void setState(RadioLinkState next) {
    state = next;
    if (!_states.isClosed) _states.add(next);
  }

  /// Hands one line of text to the radio. Chunking and addressing happen
  /// above; this is the last stop before the antenna.
  void sendText(String text) {
    if (!isConnected || text.isEmpty) return;
    sendRaw(jsonEncode({'t': 'send', 'text': text}));
  }

  void requestInfo() => sendRaw(jsonEncode({'t': 'info'}));

  /// Parses one line from the board.
  ///
  /// Over USB the same wire also carries human-readable log lines, so
  /// anything that is not JSON is skipped rather than treated as an error.
  @protected
  void handleLine(String raw) {
    final line = raw.trim();
    if (!line.startsWith('{')) return;

    Map<String, dynamic> doc;
    try {
      doc = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    switch (doc['t']) {
      case 'info':
        nodeName = doc['node'] as String?;
        spreadFactor = (doc['sf'] as num?)?.toInt();
        txPower = (doc['pwr'] as num?)?.toInt();
        setState(state);
      case 'rx':
        if (_frames.isClosed) return;
        _frames.add(
          RadioFrame(
            node: doc['from'] as String? ?? '?',
            text: doc['text'] as String? ?? '',
            rssi: (doc['rssi'] as num?)?.toInt(),
            snr: (doc['snr'] as num?)?.toDouble(),
          ),
        );
      case 'tx':
        if (_transmitted.isClosed) return;
        _transmitted.add(doc['text'] as String? ?? '');
    }
  }

  @mustCallSuper
  void dispose() {
    _frames.close();
    _states.close();
    _transmitted.close();
  }
}

/// Reaches the board over its own access point.
class WifiRadioLink extends RadioLink {
  WifiRadioLink({this.host = defaultHost, this.ssid});

  static const String defaultHost = '192.168.4.1';
  static const int port = 81;

  final String host;
  final String? ssid;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;

  @override
  String get kind => 'WiFi';

  @override
  String get target => ssid ?? host;

  @override
  Future<void> connect() async {
    await disconnect();
    setState(RadioLinkState.connecting);
    try {
      final channel = WebSocketChannel.connect(Uri.parse('ws://$host:$port'));
      // Without awaiting ready, a refused connection surfaces later as an
      // unhandled stream error rather than something we can show.
      await channel.ready.timeout(const Duration(seconds: 8));

      _channel = channel;
      _sub = channel.stream.listen(
        (raw) => handleLine(raw.toString()),
        onError: (_) => setState(RadioLinkState.failed),
        onDone: () => setState(RadioLinkState.idle),
        cancelOnError: true,
      );
      setState(RadioLinkState.connected);
      requestInfo();
    } catch (_) {
      setState(RadioLinkState.failed);
    }
  }

  @override
  void sendRaw(String jsonLine) => _channel?.sink.add(jsonLine);

  @override
  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    await _channel?.sink.close();
    _channel = null;
    nodeName = null;
    setState(RadioLinkState.idle);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _channel?.sink.close();
    super.dispose();
  }
}

/// Reaches the board over USB-OTG.
class UsbRadioLink extends RadioLink {
  UsbRadioLink(this.device);

  static const int baud = 115200;

  final UsbDevice device;

  UsbPort? _port;
  StreamSubscription<Uint8List>? _sub;
  String _buffer = '';

  @override
  String get kind => 'USB';

  @override
  String get target =>
      device.productName ?? device.manufacturerName ?? 'USB serial';

  static Future<List<UsbDevice>> list() async {
    try {
      return await UsbSerial.listDevices();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> connect() async {
    await disconnect();
    setState(RadioLinkState.connecting);
    try {
      final port = await device.create();
      if (port == null || !await port.open()) {
        setState(RadioLinkState.failed);
        return;
      }

      // Left deasserted deliberately: on an ESP board these lines drive RESET
      // and GPIO0 through the auto-reset circuit, so asserting them reboots
      // the board — or drops it into flash mode — the moment we attach.
      await port.setDTR(false);
      await port.setRTS(false);
      await port.setPortParameters(
        baud,
        UsbPort.DATABITS_8,
        UsbPort.STOPBITS_1,
        UsbPort.PARITY_NONE,
      );

      _port = port;
      _sub = port.inputStream?.listen(
        _onBytes,
        onError: (_) => setState(RadioLinkState.failed),
        onDone: () => setState(RadioLinkState.idle),
      );

      setState(RadioLinkState.connected);
      requestInfo();
    } catch (_) {
      setState(RadioLinkState.failed);
    }
  }

  void _onBytes(Uint8List data) {
    _buffer += utf8.decode(data, allowMalformed: true);
    while (true) {
      final end = _buffer.indexOf('\n');
      if (end < 0) break;
      final line = _buffer.substring(0, end);
      _buffer = _buffer.substring(end + 1);
      handleLine(line);
    }
    // A board that never sends a newline must not grow this forever.
    if (_buffer.length > 4096) _buffer = '';
  }

  @override
  void sendRaw(String jsonLine) =>
      _port?.write(Uint8List.fromList(utf8.encode('$jsonLine\n')));

  @override
  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    await _port?.close();
    _port = null;
    nodeName = null;
    _buffer = '';
    setState(RadioLinkState.idle);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _port?.close();
    super.dispose();
  }
}
