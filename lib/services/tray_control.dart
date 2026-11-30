import '../models/profile.dart';
import '../models/split_rules.dart';

/// Ephemeral, panel-local IDs. The native UI never receives VLESS links.
class TrayProfileChoices {
  List<MoonRoadProfile> _profiles = const [];
  int _revision = 0;

  bool _matches(List<MoonRoadProfile> current) {
    if (current.length != _profiles.length) return false;
    for (var i = 0; i < current.length; i++) {
      if (current[i].link != _profiles[i].link) return false;
    }
    return true;
  }

  void reset() {
    _profiles = const [];
    _revision++;
  }

  String _id(int index) => '$_revision:$index';

  Map<String, Object> snapshot(
    List<MoonRoadProfile> current,
    String? selected, {
    String Function(MoonRoadProfile)? displayName,
  }) {
    if (!_matches(current)) {
      _profiles = List.unmodifiable(current);
      _revision++;
    }
    final index = _profiles.indexWhere((p) => p.link == selected);
    return {
      'profileRevision': '$_revision',
      'profileIds': [for (var i = 0; i < _profiles.length; i++) _id(i)],
      'profileNames': [
        for (final p in _profiles) displayName == null ? p.name : displayName(p),
      ],
      'selectedProfileId': index < 0 ? '' : _id(index),
    };
  }

  MoonRoadProfile? resolve(String id, List<MoonRoadProfile> current) {
    if (!_matches(current)) return null;
    for (var i = 0; i < _profiles.length; i++) {
      if (_id(i) == id) return current[i];
    }
    return null;
  }
}

String trayRoutingMode(SplitRules rules) =>
    !rules.enabled ? 'full' : rules.mode.name;

/// No rule is added, removed or reordered when changing the active mode.
SplitRules? trayRoutingSelection(SplitRules current, String mode) {
  if (!const ['full', 'include', 'exclude'].contains(mode)) return null;
  if (mode == trayRoutingMode(current)) return current;
  return SplitRules(
    enabled: mode != 'full',
    mode: mode == 'full'
        ? current.mode
        : mode == 'include'
        ? SplitMode.include
        : SplitMode.exclude,
    addresses: current.addresses,
    domains: current.domains,
  );
}
