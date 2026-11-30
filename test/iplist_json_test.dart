import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/models/split_rules.dart';
import 'package:moonroad/services/iplist_service.dart';

void main() {
  test('IPList groups flatten, normalize and deduplicate', () {
    expect(
      parseAddresses(
        r'{"one.example":["192.0.2.5/24","2001:db8::1/32"],"two.example":["192.0.2.0/24","198.51.100.7"]}',
      ),
      ['192.0.2.0/24', '2001:db8::/32', '198.51.100.7/32'],
    );
  });
  test('BOM and flat JSON stay supported', () {
    expect(parseAddresses('\ufeff ["192.0.2.1"]'), ['192.0.2.1/32']);
  });
  test('Amnezia style objects read only explicit ip field', () {
    expect(
      parseAddresses(
        r'[{"ip":"192.0.2.1","hostname":"example.com"},{"ip":"198.51.100.0/24"}]',
      ),
      ['192.0.2.1/32', '198.51.100.0/24'],
    );
  });
  test('TXT remains supported', () {
    expect(parseAddresses('192.0.2.5/24\n198.51.100.1'), [
      '192.0.2.0/24',
      '198.51.100.1/32',
    ]);
  });
  test('malformed and unsupported JSON rejected', () {
    for (final source in [
      r'{"one.example":["example.com"]}',
      r'{"one.example":["192.0.2.1/33"]}',
      r'{"one.example":["192.0.2.1", 42]}',
      r'{"routing":{"ip":["192.0.2.1"]}}',
      r'[{"ip":"192.0.2.1 # comment"}]',
      r'{"broken": [',
    ]) {
      expect(() => parseAddresses(source), throwsFormatException);
    }
  });
  test('empty groups cannot replace saved list', () {
    expect(
      () => applyImportedAddresses(
        ['192.0.2.0/24'],
        parseAddresses(r'{"one.example":[]}'),
        IpImportMode.replace,
      ),
      throwsFormatException,
    );
  });
  test('invalid group leaves original list unchanged', () {
    final original = ['192.0.2.0/24'];
    expect(
      () => applyImportedAddresses(
        original,
        parseAddresses(r'{"ok":["198.51.100.1"],"bad":["invalid"]}'),
        IpImportMode.replace,
      ),
      throwsFormatException,
    );
    expect(original, ['192.0.2.0/24']);
  });
}
