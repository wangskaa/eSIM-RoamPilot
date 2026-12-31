import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';

import '../utils/swallowed_error.dart';

final Logger _log = Logger('VoWifiPreflightNetIo');

const List<String> defaultHttpExitProbeUrls = <String>[
  'https://www.cloudflare.com/cdn-cgi/trace',
  'https://checkip.amazonaws.com/',
  'https://myip.ipip.net/',
];

Future<({String? ip, String? country, String? error})> probeHttpExit(
  ({String host, int port})? socks,
) => probeHttpExitWithUrls(socks, defaultHttpExitProbeUrls);

Future<({String? ip, String? country, String? error})> probeHttpExitWithUrls(
  ({String host, int port})? socks,
  List<String> urls,
) async {
  String? lastErr;
  for (var i = 0; i < urls.length; i++) {
    final uri = Uri.parse(urls[i]);
    final perTargetTimeout = i == 0
        ? const Duration(milliseconds: 2200)
        : const Duration(milliseconds: 1800);
    final client = _createHttpClient(socks, timeout: perTargetTimeout);
    try {
      final req = await client.getUrl(uri).timeout(perTargetTimeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'SimPilot-Diag/1.1');
      req.headers.set(HttpHeaders.connectionHeader, 'close');
      final resp = await req.close().timeout(perTargetTimeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>().timeout(const Duration(milliseconds: 600));
        lastErr = 'HTTP ${resp.statusCode}';
        continue;
      }
      final chunks = await resp.fold<List<int>>(
        <int>[],
        (acc, chunk) {
          if (acc.length < 8192) acc.addAll(chunk);
          return acc;
        },
      ).timeout(perTargetTimeout);
      final text = utf8.decode(chunks, allowMalformed: true);
      final parsed = parseHttpExitResponse(text);
      if (parsed.ip != null) return parsed;
      lastErr = parsed.error;
    } catch (e) {
      lastErr = e.toString();
    } finally {
      client.close(force: true);
    }
  }
  return (ip: null, country: null, error: lastErr ?? '连接超时');
}

HttpClient _createHttpClient(
  ({String host, int port})? socks, {
  required Duration timeout,
}) {
  final client = HttpClient()..connectionTimeout = timeout;
  if (socks != null) {
    client.connectionFactory = (Uri uri, String? _, int? _) {
      final isSecure = uri.scheme.toLowerCase() == 'https';
      final targetPort = uri.hasPort ? uri.port : (isSecure ? 443 : 80);
      return _connectViaSocks5Loopback(
        proxyHost: socks.host,
        proxyPort: socks.port,
        targetHost: uri.host,
        targetPort: targetPort,
        isSecure: isSecure,
        timeout: timeout,
      );
    };
  }
  return client;
}

Future<ConnectionTask<Socket>> _connectViaSocks5Loopback({
  required String proxyHost,
  required int proxyPort,
  required String targetHost,
  required int targetPort,
  required bool isSecure,
  required Duration timeout,
}) async {
  var cancelled = false;
  Socket? upstream;
  _BufferedSocketReader? rawReader;
  ServerSocket? loopback;
  Socket? serverSide;
  Socket? clientSide;

  void cleanupAll() {
    final srvLoop = loopback;
    loopback = null;
    if (srvLoop != null) {
      unawaited(
        srvLoop.close().then<void>((_) {}).catchError((Object e, StackTrace st) {
          logSwallowed(_log, 'closeSocksLoopbackServer', e, st);
        }),
      );
    }
    clientSide?.destroy();
    serverSide?.destroy();
    upstream?.destroy();
  }

  final future = () async {
    try {
      upstream = await Socket.connect(proxyHost, proxyPort, timeout: timeout);
      if (cancelled) {
        cleanupAll();
        throw const SocketException('SOCKS5 connection cancelled');
      }
      rawReader = _BufferedSocketReader(upstream!);
      upstream!.add(const [0x05, 0x01, 0x00]);
      await upstream!.flush();
      final greet = await rawReader!.readExact(2).timeout(timeout);
      if (greet[0] != 0x05 || greet[1] != 0x00) {
        throw StateError('SOCKS5 认证失败');
      }

      final cleanHost = targetHost.replaceAll('[', '').replaceAll(']', '');
      final parsedAddr = InternetAddress.tryParse(cleanHost);
      final req = <int>[0x05, 0x01, 0x00];
      if (parsedAddr != null &&
          parsedAddr.type == InternetAddressType.IPv4) {
        req
          ..add(0x01)
          ..addAll(parsedAddr.rawAddress);
      } else if (parsedAddr != null &&
          parsedAddr.type == InternetAddressType.IPv6) {
        req
          ..add(0x04)
          ..addAll(parsedAddr.rawAddress);
      } else {
        final hostBytes = utf8.encode(cleanHost);
        req
          ..add(0x03)
          ..add(hostBytes.length)
          ..addAll(hostBytes);
      }
      req
        ..add((targetPort >> 8) & 0xFF)
        ..add(targetPort & 0xFF);
      upstream!.add(req);
      await upstream!.flush();

      final hdr = await rawReader!.readExact(4).timeout(timeout);
      if (hdr[1] != 0x00) {
        throw StateError('SOCKS5 TCP CONNECT 被拒绝 (${hdr[1]})');
      }
      switch (hdr[3]) {
        case 0x01:
          await rawReader!.readExact(4 + 2).timeout(timeout);
          break;
        case 0x03:
          final l = (await rawReader!.readExact(1).timeout(timeout))[0];
          await rawReader!.readExact(l + 2).timeout(timeout);
          break;
        case 0x04:
          await rawReader!.readExact(16 + 2).timeout(timeout);
          break;
        default:
          throw StateError('不支持的 SOCKS5 ATYP (${hdr[3]})');
      }

      // Bridge through an ephemeral loopback socket pair so HttpClient receives
      // an un-listened Socket that SecureSocket.secure() can upgrade to TLS.
      loopback = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final acceptedFuture = loopback!.first;
      clientSide = await Socket.connect(
        InternetAddress.loopbackIPv4,
        loopback!.port,
        timeout: const Duration(seconds: 1),
      );
      serverSide = await acceptedFuture.timeout(const Duration(seconds: 1));
      await loopback!.close();
      loopback = null;

      if (cancelled) {
        cleanupAll();
        throw const SocketException('SOCKS5 connection cancelled');
      }

      final up = upstream!;
      final srv = serverSide!;
      rawReader!.pipeTo(srv);
      srv.listen(
        (chunk) {
          try {
            up.add(chunk);
          } catch (e, st) {
            logSwallowed(_log, 'writeSocksUpstreamChunk', e, st);
            srv.destroy();
            up.destroy();
          }
        },
        onError: (Object e, StackTrace st) {
          logSwallowed(_log, 'socksLoopbackClientToUpstream', e, st);
          up.destroy();
        },
        onDone: () {
          unawaited(
            up.close().catchError((Object _) {
              up.destroy();
            }),
          );
        },
        cancelOnError: true,
      );
      if (isSecure) {
        return await SecureSocket.secure(
          clientSide!,
          host: cleanHost,
        ).timeout(timeout);
      }
      return clientSide!;
    } catch (e) {
      try {
        await rawReader?.cancelSubscription();
      } catch (err, st) {
        logSwallowed(_log, 'cancelFailedSocksReader', err, st);
      }
      cleanupAll();
      rethrow;
    }
  }();

  return ConnectionTask.fromSocket(future, () {
    cancelled = true;
    cleanupAll();
  });
}

({String? ip, String? country, String? error}) parseHttpExitResponse(
  String raw,
) {
  final cf = _parseCloudflareTrace(raw);
  if (cf.ip != null) return cf;

  final trimmed = raw.trim();
  if (trimmed.isNotEmpty && !trimmed.contains('\n') && trimmed.length <= 64) {
    final parsed = InternetAddress.tryParse(trimmed);
    if (parsed != null) {
      return (ip: parsed.address, country: null, error: null);
    }
  }

  final ipipMatch = RegExp(
    r'IP[：:\s]+([0-9]{1,3}(?:\.[0-9]{1,3}){3})',
    caseSensitive: false,
  ).firstMatch(raw);
  if (ipipMatch != null) {
    final candidate = ipipMatch.group(1)!;
    final parsed = InternetAddress.tryParse(candidate);
    if (parsed != null) {
      final country = raw.contains('中国') ? 'CN' : null;
      return (ip: parsed.address, country: country, error: null);
    }
  }

  for (final line in raw.split('\n')) {
    final candidate = line.trim();
    if (candidate.isEmpty || candidate.length > 64) continue;
    final parsed = InternetAddress.tryParse(candidate);
    if (parsed != null) {
      return (ip: parsed.address, country: null, error: null);
    }
  }
  return (ip: null, country: null, error: '未返回有效出口 IP');
}

({String? ip, String? country, String? error}) _parseCloudflareTrace(
  String raw,
) {
  String? ip;
  String? loc;
  for (final line in raw.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('ip=')) {
      ip = trimmed.substring(3).trim();
    } else if (trimmed.startsWith('loc=')) {
      loc = trimmed.substring(4).trim();
    }
  }
  if (ip != null && ip.isNotEmpty && InternetAddress.tryParse(ip) != null) {
    return (ip: ip, country: loc, error: null);
  }
  return (ip: null, country: null, error: '未返回有效出口 IP');
}

Future<({String? ip, String? error})> probeStunUdp(
  ({String host, int port})? socks,
  Uint8List stunReq,
  String? Function(Uint8List packet) parseStunMappedIp,
) async {
  if (socks != null) {
    return _checkStunViaSocks5(
      socks.host,
      socks.port,
      stunReq,
      parseStunMappedIp,
    );
  }
  RawDatagramSocket? udp;
  try {
    const targets = [
      ('stun.cloudflare.com', 3478),
      ('stun.l.google.com', 19302),
    ];
    InternetAddress? targetAddr;
    var targetPort = 3478;
    for (final candidate in targets) {
      try {
        final addrs = await InternetAddress.lookup(
          candidate.$1,
          type: InternetAddressType.IPv4,
        ).timeout(const Duration(seconds: 2));
        if (addrs.isNotEmpty) {
          targetAddr = addrs.first;
          targetPort = candidate.$2;
          break;
        }
      } catch (e, st) {
        logSwallowed(_log, 'resolveStunHost', e, st);
      }
    }
    if (targetAddr == null) {
      return (ip: null, error: '无法解析 STUN 服务器域名');
    }
    udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final completer = Completer<String>();
    final sub = udp.listen((event) {
      if (event == RawSocketEvent.read) {
        final dg = udp?.receive();
        if (dg != null) {
          final ip = parseStunMappedIp(dg.data);
          if (ip != null && !completer.isCompleted) {
            completer.complete(ip);
          }
        }
      }
    });
    try {
      udp.send(stunReq, targetAddr, targetPort);
      final mapped = await completer.future.timeout(
        const Duration(milliseconds: 2800),
      );
      return (ip: mapped, error: null);
    } finally {
      await sub.cancel();
    }
  } catch (_) {
    return (ip: null, error: 'UDP STUN 响应超时');
  } finally {
    udp?.close();
  }
}

Future<({String? ip, String? error})> _checkStunViaSocks5(
  String proxyHost,
  int proxyPort,
  Uint8List stunReq,
  String? Function(Uint8List packet) parseStunMappedIp,
) async {
  Socket? tcp;
  _BufferedSocketReader? ctlReader;
  RawDatagramSocket? udp;
  try {
    tcp = await Socket.connect(
      proxyHost,
      proxyPort,
      timeout: const Duration(seconds: 3),
    );
    ctlReader = _BufferedSocketReader(tcp);
    tcp.add(const [0x05, 0x01, 0x00]);
    await tcp.flush();
    final greet = await ctlReader.readExact(2).timeout(const Duration(seconds: 3));
    if (greet[0] != 0x05 || greet[1] != 0x00) {
      return (ip: null, error: 'SOCKS5 握手失败');
    }
    tcp.add(const [0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
    await tcp.flush();
    final hdr = await ctlReader.readExact(4).timeout(const Duration(seconds: 3));
    if (hdr[1] != 0x00) {
      return (ip: null, error: '代理拒绝 UDP Associate (rep=${hdr[1]})');
    }
    InternetAddress relayIp;
    switch (hdr[3]) {
      case 0x01:
        final raw = await ctlReader.readExact(4);
        relayIp = InternetAddress.fromRawAddress(raw);
        break;
      case 0x03:
        final len = (await ctlReader.readExact(1))[0];
        final name = utf8.decode(await ctlReader.readExact(len));
        final looked = await InternetAddress.lookup(name);
        relayIp = looked.first;
        break;
      case 0x04:
        final raw = await ctlReader.readExact(16);
        relayIp = InternetAddress.fromRawAddress(
          raw,
          type: InternetAddressType.IPv6,
        );
        break;
      default:
        return (ip: null, error: '不支持的 SOCKS5 ATYP (${hdr[3]})');
    }
    final portBytes = await ctlReader.readExact(2);
    final relayPort = (portBytes[0] << 8) | portBytes[1];
    if (relayIp.address == '0.0.0.0' || relayIp.address == '::') {
      final proxyAddrs = await InternetAddress.lookup(proxyHost);
      relayIp = proxyAddrs.first;
    }

    udp = await RawDatagramSocket.bind(
      relayIp.type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0,
    );
    final completer = Completer<String>();
    final sub = udp.listen((event) {
      if (event == RawSocketEvent.read) {
        final dg = udp?.receive();
        if (dg != null && dg.data.length > 10) {
          final d = dg.data;
          var off = 0;
          if (d[3] == 0x01) {
            off = 10;
          } else if (d[3] == 0x03 && d.length > 7 + d[4]) {
            off = 7 + d[4];
          } else if (d[3] == 0x04) {
            off = 22;
          }
          if (off > 0 && off < d.length) {
            final ip = parseStunMappedIp(Uint8List.sublistView(d, off));
            if (ip != null && !completer.isCompleted) {
              completer.complete(ip);
            }
          }
        }
      }
    });

    try {
      final hostBytes = utf8.encode('stun.cloudflare.com');
      final frame = Uint8List(5 + hostBytes.length + 2 + stunReq.length);
      frame[3] = 0x03;
      frame[4] = hostBytes.length;
      frame.setRange(5, 5 + hostBytes.length, hostBytes);
      final pOff = 5 + hostBytes.length;
      frame[pOff] = (3478 >> 8) & 0xFF;
      frame[pOff + 1] = 3478 & 0xFF;
      frame.setRange(pOff + 2, frame.length, stunReq);

      udp.send(frame, relayIp, relayPort);
      final mapped = await completer.future.timeout(
        const Duration(seconds: 3),
      );
      return (ip: mapped, error: null);
    } finally {
      await sub.cancel();
    }
  } catch (e, st) {
    logSwallowed(_log, 'checkStunViaSocks5', e, st);
    return (ip: null, error: '代理节点未开启 UDP 或 UDP 响应超时');
  } finally {
    udp?.close();
    try {
      await ctlReader?.cancelSubscription();
    } catch (e, st) {
      logSwallowed(_log, 'cancelSocksUdpReader', e, st);
    }
    try {
      await tcp?.close();
    } catch (e, st) {
      logSwallowed(_log, 'closeSocksUdpControlTcp', e, st);
    }
    tcp?.destroy();
  }
}

Future<({List<String> localIps, List<String> realIps, bool fakeIp})>
probeEpdgDnsAndDoh({
  required String epdgHost,
  required ({String host, int port})? socks,
  required bool Function(String ip) isIpLiteral,
  required bool Function(String ip) isUsablePublicIp,
  required bool Function(String ip) isFakeIpAddress,
  required Uint8List? Function(String host, int qtype) buildWireQuery,
  required List<String> Function(Uint8List pkt, int wantType) parseWireAnswers,
}) async {
  if (isIpLiteral(epdgHost)) {
    return (
      localIps: <String>[epdgHost],
      realIps: isUsablePublicIp(epdgHost)
          ? <String>[epdgHost]
          : const <String>[],
      fakeIp: isFakeIpAddress(epdgHost),
    );
  }

  final localIps = <String>[];
  var fakeIp = false;
  try {
    final addrs = await InternetAddress.lookup(
      epdgHost,
    ).timeout(const Duration(milliseconds: 1800));
    for (final a in addrs) {
      localIps.add(a.address);
      if (isFakeIpAddress(a.address)) fakeIp = true;
    }
  } catch (e, st) {
    logSwallowed(_log, 'lookupLocalEpdgDns', e, st);
  }

  final realIps = <String>[];
  final client = _createHttpClient(
    socks,
    timeout: const Duration(milliseconds: 2400),
  );
  try {
    final preferWireEcs = epdgHost.toLowerCase().contains('.mcc');
    if (preferWireEcs) {
      await _queryRegionalWireDohEpdg(
        client,
        epdgHost,
        realIps,
        isUsablePublicIp,
        buildWireQuery,
        parseWireAnswers,
      );
    }
    if (realIps.isEmpty) {
      final endpoints = <String>[
        'https://223.5.5.5/resolve?name=${Uri.encodeQueryComponent(epdgHost)}&type=A',
        'https://1.1.1.1/dns-query?name=${Uri.encodeQueryComponent(epdgHost)}&type=A',
      ];
      for (final ep in endpoints) {
        try {
          final req = await client
              .getUrl(Uri.parse(ep))
              .timeout(const Duration(milliseconds: 2200));
          req.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
          final resp = await req.close().timeout(
            const Duration(milliseconds: 2200),
          );
          final body = await utf8
              .decodeStream(resp)
              .timeout(const Duration(milliseconds: 2200));
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['Answer'] is List) {
            for (final ans in decoded['Answer'] as List) {
              if (ans is Map && (ans['type'] == 1 || ans['type'] == 28)) {
                final data = ans['data']?.toString().trim() ?? '';
                if (isUsablePublicIp(data) && !realIps.contains(data)) {
                  realIps.add(data);
                }
              }
            }
          }
          if (realIps.isNotEmpty) break;
        } catch (e, st) {
          logSwallowed(_log, 'queryDohEpdg', e, st);
        }
      }
    }
    if (realIps.isEmpty && !preferWireEcs) {
      await _queryRegionalWireDohEpdg(
        client,
        epdgHost,
        realIps,
        isUsablePublicIp,
        buildWireQuery,
        parseWireAnswers,
      );
    }
  } finally {
    client.close(force: true);
  }
  return (localIps: localIps, realIps: realIps, fakeIp: fakeIp);
}

Future<void> _queryRegionalWireDohEpdg(
  HttpClient client,
  String epdgHost,
  List<String> realIps,
  bool Function(String ip) isUsablePublicIp,
  Uint8List? Function(String host, int qtype) buildWireQuery,
  List<String> Function(Uint8List pkt, int wantType) parseWireAnswers,
) async {
  final query = buildWireQuery(epdgHost, 1);
  if (query == null) return;
  final b64 = base64UrlEncode(query).replaceAll('=', '');
  const wireEndpoints = <String>[
    'https://1.12.12.12/dns-query',
    'https://120.53.53.53/dns-query',
    'https://doh.ffmuc.net/dns-query',
    'https://dnsforge.de/dns-query',
  ];
  for (final base in wireEndpoints) {
    try {
      final req = await client
          .getUrl(Uri.parse('$base?dns=$b64'))
          .timeout(const Duration(milliseconds: 2400));
      req.headers.set(HttpHeaders.acceptHeader, 'application/dns-message');
      final resp = await req.close().timeout(
        const Duration(milliseconds: 2400),
      );
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        continue;
      }
      final chunks = await resp.fold<List<int>>(
        <int>[],
        (acc, chunk) {
          if (acc.length < 4096) acc.addAll(chunk);
          return acc;
        },
      ).timeout(const Duration(milliseconds: 2400));
      for (final ip in parseWireAnswers(Uint8List.fromList(chunks), 1)) {
        if (isUsablePublicIp(ip) && !realIps.contains(ip)) {
          realIps.add(ip);
        }
      }
      if (realIps.isNotEmpty) break;
    } catch (e, st) {
      logSwallowed(_log, 'queryRegionalWireDohEpdg', e, st);
    }
  }
}

class _BufferedSocketReader {
  _BufferedSocketReader(this._socket) {
    _sub = _socket.listen(
      (chunk) {
        final peer = _passthrough;
        if (peer != null) {
          try {
            peer.add(chunk);
          } catch (e, st) {
            logSwallowed(_log, 'writeSocksLoopbackChunk', e, st);
            _socket.destroy();
            peer.destroy();
          }
          return;
        }
        _buffer.addAll(chunk);
        _pump();
      },
      onError: (Object err, StackTrace st) {
        _error = err;
        _closed = true;
        final peer = _passthrough;
        if (peer != null) {
          logSwallowed(_log, 'socksUpstreamToLoopback', err, st);
          peer.destroy();
        } else {
          _pump();
        }
      },
      onDone: () {
        _closed = true;
        final peer = _passthrough;
        if (peer != null) {
          unawaited(
            peer.close().catchError((Object _) {
              peer.destroy();
            }),
          );
        } else {
          _pump();
        }
      },
    );
  }

  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final List<int> _buffer = <int>[];
  Socket? _passthrough;
  Completer<Uint8List>? _pending;
  int _wanted = 0;
  Object? _error;
  bool _closed = false;

  void pipeTo(Socket peer) {
    _passthrough = peer;
    if (_buffer.isNotEmpty) {
      final initial = Uint8List.fromList(_buffer);
      _buffer.clear();
      try {
        peer.add(initial);
      } catch (e, st) {
        logSwallowed(_log, 'flushBufferedSocksToLoopback', e, st);
        _socket.destroy();
        peer.destroy();
        return;
      }
    }
    if (_closed) {
      unawaited(
        peer.close().catchError((Object _) {
          peer.destroy();
        }),
      );
    }
  }

  Future<Uint8List> readExact(int count) {
    if (_buffer.length >= count) {
      final out = Uint8List.fromList(_buffer.sublist(0, count));
      _buffer.removeRange(0, count);
      return Future.value(out);
    }
    if (_closed) {
      return Future.error(_error ?? const SocketException('Socket closed'));
    }
    _wanted = count;
    final c = Completer<Uint8List>();
    _pending = c;
    return c.future;
  }

  void _pump() {
    final c = _pending;
    if (c == null || c.isCompleted) return;
    if (_buffer.length >= _wanted) {
      final out = Uint8List.fromList(_buffer.sublist(0, _wanted));
      _buffer.removeRange(0, _wanted);
      _pending = null;
      c.complete(out);
    } else if (_closed) {
      _pending = null;
      c.completeError(_error ?? const SocketException('Unexpected EOF'));
    }
  }

  Future<void> cancelSubscription() async {
    await _sub.cancel();
  }
}
