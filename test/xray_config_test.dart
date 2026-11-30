import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/core/xray_config.dart';

const base = 'vless://00000000-0000-4000-8000-000000000001@example.com:443';
void main() {
  test('TLS configuration uses TUN and no direct fallback', () {
    final c = buildXrayConfig(MoonRoadProfile.parse('$base?security=tls'));
    expect(c['inbounds'][0]['protocol'], 'tun');
    expect(c['inbounds'][0]['port'], 0);
    expect(c['inbounds'][0].containsKey('listen'), false);
    final settings = c['inbounds'][0]['settings'];
    expect(settings['name'], 'MoonRoad-TUN');
    expect(settings['autoSystemRoutingTable'], ['0.0.0.0/0', '::/0']);
    expect(settings['autoOutboundsInterface'], 'auto');
    expect(settings['autoSystemWfpBlockLeak'], ['dns', 'misconfigtun']);
    expect(c['outbounds'].length, 1);
    expect(
      c['outbounds'][0]['streamSettings']['tlsSettings']['allowInsecure'],
      false,
    );
  });
  test('reject unsupported transport', () {
    expect(
      () => buildXrayConfig(MoonRoadProfile.parse('$base?security=tls&type=grpc')),
      throwsFormatException,
    );
  });
  test('reject insecure profile', () {
    expect(
      () => buildXrayConfig(
        MoonRoadProfile.parse('$base?security=tls&allowInsecure=1'),
      ),
      throwsFormatException,
    );
  });
  test('accept REALITY capability hint', () {
    final c = buildXrayConfig(
      MoonRoadProfile.parse(
        '$base?security=reality&fp=chrome&sni=example.com&pbk=test&support-x25519mlkem768=true',
      ),
    );
    expect(
      c['outbounds'][0]['streamSettings']['realitySettings']['publicKey'],
      'test',
    );
  });
  test('reject missing REALITY parameters', () {
    expect(
      () => buildXrayConfig(MoonRoadProfile.parse('$base?security=reality')),
      throwsFormatException,
    );
  });
}
