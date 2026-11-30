import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/services/iplist_service.dart';

void main() {
  test('replace drops old addresses', () {
    expect(
      applyImportedAddresses(
        ['192.0.2.0/24'],
        ['198.51.100.7'],
        IpImportMode.replace,
      ),
      ['198.51.100.7/32'],
    );
  });
  test('append keeps old and deduplicates normalized addresses', () {
    expect(
      applyImportedAddresses(
        ['192.0.2.0/24'],
        ['192.0.2.5/24', '198.51.100.7'],
        IpImportMode.append,
      ),
      ['192.0.2.0/24', '198.51.100.7/32'],
    );
  });
  test('invalid import does not modify the existing list', () {
    final old = ['192.0.2.0/24'];
    expect(
      () => applyImportedAddresses(old, ['invalid'], IpImportMode.replace),
      throwsFormatException,
    );
    expect(old, ['192.0.2.0/24']);
  });
  test('empty import cannot replace existing list', () {
    expect(
      () => applyImportedAddresses(['192.0.2.0/24'], [], IpImportMode.replace),
      throwsFormatException,
    );
  });
}
