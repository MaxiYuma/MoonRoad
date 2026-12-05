import '../models/split_rules.dart';

/// Platform-independent decision; the platform backend installs these prefixes.
class RoutePlan {
  final bool selective;
  final List<String> prefixes;
  const RoutePlan._(this.selective, this.prefixes);

  factory RoutePlan.fromRules(SplitRules? rules) {
    if (rules != null &&
        rules.enabled &&
        rules.mode == SplitMode.include &&
        rules.domains.isEmpty &&
        rules.addresses.isNotEmpty &&
        !rules.addresses.contains('0.0.0.0/0') &&
        !rules.addresses.contains('::/0') &&
        !(rules.addresses.contains('0.0.0.0/1') &&
            rules.addresses.contains('128.0.0.0/1')) &&
        !(rules.addresses.contains('::/1') &&
            rules.addresses.contains('8000::/1'))) {
      return RoutePlan._(true, List.unmodifiable(rules.addresses));
    }
    return const RoutePlan._(false, ['0.0.0.0/0', '::/0']);
  }

  /// Exact route presence, not proof of internet connectivity or route priority.
  bool confirms(Iterable<String> installed) {
    final actual = <String>{};
    for (final prefix in installed) {
      try {
        actual.addAll(parseAddresses(prefix));
      } on FormatException {
        /* Ignore unrelated invalid entries. */
      }
    }
    if (selective) {
      // Match the native service's structural checks. This is not a
      // best-route or packet-path verification.
      if (prefixes.isEmpty ||
          actual.contains('0.0.0.0/0') ||
          actual.contains('::/0') ||
          (actual.contains('0.0.0.0/1') &&
              actual.contains('128.0.0.0/1')) ||
          (actual.contains('::/1') && actual.contains('8000::/1'))) {
        return false;
      }
      for (final wide in const ['0.0.0.0/1', '128.0.0.0/1', '::/1', '8000::/1']) {
        if (actual.contains(wide) && !prefixes.contains(wide)) return false;
      }
    }
    return prefixes.every((prefix) {
      if (prefix == '0.0.0.0/0') {
        return actual.contains(prefix) ||
            (actual.contains('0.0.0.0/1') && actual.contains('128.0.0.0/1'));
      }
      if (prefix == '::/0') {
        return actual.contains(prefix) ||
            (actual.contains('::/1') && actual.contains('8000::/1'));
      }
      return actual.contains(prefix);
    });
  }
}
