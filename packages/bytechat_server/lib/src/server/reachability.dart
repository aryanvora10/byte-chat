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
import 'dart:io';

import 'package:http/http.dart' as http;

import 'byte_server.dart';

/// Keeps a home server reachable from outside: asks the router (UPnP IGD)
/// to forward the server's port, learns the public address the router
/// has, and renews both as they change.
///
/// Routers with UPnP switched off — and carrier-grade NAT, where the
/// router has no public address of its own — cannot be helped this way.
/// For those a hostname (dynamic DNS, Tailscale, a tunnel) is the answer,
/// and the dashboard says so.
class Reachability {
  Reachability({this.enabled = true});

  bool enabled;

  InternetAddress? externalAddress;
  String status = 'Not checked yet';
  bool mapped = false;

  UpnpGateway? _gateway;
  Timer? _renew;
  ByteServer? _server;
  int? _mappedPort;

  static const Duration lease = Duration(hours: 1);
  static const Duration renewEvery = Duration(minutes: 20);

  Future<void> start(ByteServer server) async {
    _server = server;
    _renew?.cancel();
    _renew = Timer.periodic(renewEvery, (_) => unawaited(refresh()));
    await refresh();
  }

  Future<void> refresh() async {
    final server = _server;
    if (server == null) return;
    if (!enabled || !server.store.config.upnp) {
      await _unmap();
      status = 'Port forwarding by UPnP is off';
      externalAddress = null;
      return;
    }
    try {
      _gateway ??= await UpnpGateway.find();
      final gateway = _gateway;
      if (gateway == null) {
        status =
            'No UPnP router answered. Forward port ${server.port} '
            '(TCP and UDP) by hand, or add a hostname.';
        mapped = false;
        return;
      }
      final local = await gateway.localAddressTowards();
      final port = server.port;
      final tcp = await gateway.addPortMapping(
        port: port,
        protocol: 'TCP',
        internalClient: local,
        lease: lease,
      );
      await gateway.addPortMapping(
        port: port,
        protocol: 'UDP',
        internalClient: local,
        lease: lease,
      );
      mapped = tcp;
      _mappedPort = tcp ? port : null;
      final external = await gateway.externalAddress();
      externalAddress = external == null
          ? null
          : InternetAddress.tryParse(external);
      final private = externalAddress != null && _isPrivate(externalAddress!);
      if (!tcp) {
        status = 'The router refused to forward port $port.';
      } else if (private) {
        // The router's own "public" address is private: there is another
        // NAT above it, usually the internet provider's.
        status =
            'Port forwarded, but the router is itself behind another '
            'network ($external). Use a hostname or tunnel to be reached '
            'from outside.';
        externalAddress = null;
      } else {
        status = 'Port $port forwarded · public address $external';
      }
    } catch (e) {
      status = 'UPnP failed: $e';
      _gateway = null;
    }
    await server.refreshAddresses();
  }

  Future<void> _unmap() async {
    final gateway = _gateway;
    final port = _mappedPort;
    if (gateway == null || port == null) return;
    await gateway.deletePortMapping(port: port, protocol: 'TCP');
    await gateway.deletePortMapping(port: port, protocol: 'UDP');
    _mappedPort = null;
    mapped = false;
  }

  Future<void> stop() async {
    _renew?.cancel();
    _renew = null;
    try {
      await _unmap();
    } catch (_) {}
    _server = null;
  }

  static bool _isPrivate(InternetAddress a) {
    if (a.type != InternetAddressType.IPv4) return false;
    final b = a.rawAddress;
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
}

/// A router speaking UPnP Internet Gateway Device.
class UpnpGateway {
  UpnpGateway(this.location, this.serviceType, this.controlUrl);

  final Uri location;
  final String serviceType;
  final Uri controlUrl;

  static const _searchTargets = [
    'urn:schemas-upnp-org:device:InternetGatewayDevice:2',
    'urn:schemas-upnp-org:device:InternetGatewayDevice:1',
    'urn:schemas-upnp-org:service:WANIPConnection:1',
  ];

  static Future<UpnpGateway?> find({
    Duration wait = const Duration(seconds: 3),
  }) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final locations = <Uri>{};
    final done = Completer<void>();
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final d = socket.receive();
      if (d == null) return;
      final location = ssdpLocation(utf8.decode(d.data, allowMalformed: true));
      if (location != null) locations.add(location);
    });
    for (final target in _searchTargets) {
      socket.send(
        utf8.encode(
          'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\n'
          'ST: $target\r\n\r\n',
        ),
        InternetAddress('239.255.255.250'),
        1900,
      );
    }
    Timer(wait, () => done.complete());
    await done.future;
    socket.close();

    for (final location in locations) {
      try {
        final response = await http
            .get(location)
            .timeout(const Duration(seconds: 4));
        final service = controlService(response.body, location);
        if (service != null) {
          return UpnpGateway(location, service.type, service.control);
        }
      } catch (_) {}
    }
    return null;
  }

  /// The LOCATION header of an SSDP answer.
  static Uri? ssdpLocation(String response) {
    for (final line in response.split(RegExp(r'\r?\n'))) {
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      if (line.substring(0, colon).trim().toLowerCase() == 'location') {
        return Uri.tryParse(line.substring(colon + 1).trim());
      }
    }
    return null;
  }

  /// The WAN connection service in a device description, and the URL its
  /// commands go to.
  static ({String type, Uri control})? controlService(
    String xml,
    Uri location,
  ) {
    final base = RegExp(r'<URLBase>\s*([^<]+?)\s*</URLBase>').firstMatch(xml);
    final baseUri = base == null ? location : Uri.parse(base.group(1)!);
    for (final match in RegExp(
      r'<service>(.*?)</service>',
      dotAll: true,
    ).allMatches(xml)) {
      final block = match.group(1)!;
      final type = RegExp(
        r'<serviceType>\s*([^<]+?)\s*</serviceType>',
      ).firstMatch(block)?.group(1);
      final control = RegExp(
        r'<controlURL>\s*([^<]+?)\s*</controlURL>',
      ).firstMatch(block)?.group(1);
      if (type == null || control == null) continue;
      if (type.contains('WANIPConnection') ||
          type.contains('WANPPPConnection')) {
        return (type: type, control: baseUri.resolve(control));
      }
    }
    return null;
  }

  static String? soapValue(String xml, String tag) => RegExp(
    '<(?:\\w+:)?$tag>\\s*([^<]*?)\\s*</(?:\\w+:)?$tag>',
  ).firstMatch(xml)?.group(1);

  Future<http.Response> _call(String action, String args) => http
      .post(
        controlUrl,
        headers: {
          'Content-Type': 'text/xml; charset="utf-8"',
          'SOAPAction': '"$serviceType#$action"',
        },
        body:
            '<?xml version="1.0"?>'
            '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
            's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
            '<s:Body><u:$action xmlns:u="$serviceType">$args</u:$action>'
            '</s:Body></s:Envelope>',
      )
      .timeout(const Duration(seconds: 5));

  /// The address on this machine the router sees, found by opening a
  /// connection to it.
  Future<String> localAddressTowards() async {
    final socket = await Socket.connect(
      controlUrl.host,
      controlUrl.port,
      timeout: const Duration(seconds: 3),
    );
    final local = socket.address.address;
    socket.destroy();
    return local;
  }

  Future<bool> addPortMapping({
    required int port,
    required String protocol,
    required String internalClient,
    required Duration lease,
  }) async {
    final response = await _call(
      'AddPortMapping',
      '<NewRemoteHost></NewRemoteHost>'
          '<NewExternalPort>$port</NewExternalPort>'
          '<NewProtocol>$protocol</NewProtocol>'
          '<NewInternalPort>$port</NewInternalPort>'
          '<NewInternalClient>$internalClient</NewInternalClient>'
          '<NewEnabled>1</NewEnabled>'
          '<NewPortMappingDescription>ByteChat server</NewPortMappingDescription>'
          '<NewLeaseDuration>${lease.inSeconds}</NewLeaseDuration>',
    );
    return response.statusCode == 200;
  }

  Future<void> deletePortMapping({
    required int port,
    required String protocol,
  }) async {
    try {
      await _call(
        'DeletePortMapping',
        '<NewRemoteHost></NewRemoteHost>'
            '<NewExternalPort>$port</NewExternalPort>'
            '<NewProtocol>$protocol</NewProtocol>',
      );
    } catch (_) {}
  }

  Future<String?> externalAddress() async {
    final response = await _call('GetExternalIPAddress', '');
    if (response.statusCode != 200) return null;
    final value = soapValue(response.body, 'NewExternalIPAddress');
    return value == null || value.isEmpty ? null : value;
  }
}
