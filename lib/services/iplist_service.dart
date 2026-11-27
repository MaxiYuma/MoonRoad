import 'dart:convert';

import 'package:file_selector/file_selector.dart';

import '../models/split_rules.dart';

enum IpImportMode { replace, append }

/// Validate the final list before replacing the caller's current draft.
List<String> applyImportedAddresses(
  Iterable<String> current,
  Iterable<String> incoming,
  IpImportMode mode,
) {
  final imported = SplitRules(addresses: incoming).addresses;
  if (imported.isEmpty) {
    throw const FormatException('Список не содержит IP/CIDR.');
  }
  return SplitRules(
    addresses: mode == IpImportMode.replace
        ? imported
        : [...current, ...imported],
  ).addresses;
}

class IpListService {
  Future<List<String>> fromSelectedFile(XFile file) async {
    if (await file.length() > maxSplitBytes) {
      throw const FormatException('Файл превышает 1 МБ.');
    }
    return _read(file.openRead());
  }

  Future<List<String>> _read(Stream<List<int>> stream) async {
    final bytes = <int>[];
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > maxSplitBytes) {
        throw const FormatException('Список превышает 1 МБ.');
      }
      bytes.addAll(chunk);
    }
    final rules = parseAddresses(utf8.decode(bytes));
    if (rules.isEmpty) {
      throw const FormatException('Список не содержит IP/CIDR.');
    }
    return rules;
  }
}
