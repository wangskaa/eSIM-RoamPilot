import 'dart:typed_data';

Future<({String? ip, String? country, String? error})> probeHttpExit(
  ({String host, int port})? socks,
) async => (
  ip: null,
  country: null,
  error: 'Web 环境不支持原始套接字探测',
);

Future<({String? ip, String? error})> probeStunUdp(
  ({String host, int port})? socks,
  Uint8List stunReq,
  String? Function(Uint8List packet) parseStunMappedIp,
) async => (
  ip: null,
  error: 'Web 环境不支持原始 UDP STUN 探测',
);

Future<({List<String> localIps, List<String> realIps, bool fakeIp})>
probeEpdgDnsAndDoh({
  required String epdgHost,
  required ({String host, int port})? socks,
  required bool Function(String ip) isIpLiteral,
  required bool Function(String ip) isUsablePublicIp,
  required bool Function(String ip) isFakeIpAddress,
  required Uint8List? Function(String host, int qtype) buildWireQuery,
  required List<String> Function(Uint8List pkt, int wantType) parseWireAnswers,
}) async => (
  localIps: const <String>[],
  realIps: const <String>[],
  fakeIp: false,
);
