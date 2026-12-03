import 'dart:io';

// UI-only Windows path handling. The elevated engine remains authoritative
// for volume, ancestor, ACL, overlap, and existing-file checks.
String stripDirectorySuffix(String path) {
  var result = path;
  while (result.length > 3 && result.endsWith('\\')) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

String _validateLocalPath(String path) {
  if (!RegExp(r'^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+(?:\\[A-Za-z0-9 _.-]+)*)?$').hasMatch(path)) {
    throw const FormatException('Unsupported local path');
  }
  final parts = path.length == 3 ? <String>[] : path.substring(3).split('\\');
  if (parts.any((p) => p == '.' || p == '..' || p.endsWith('.') || p.endsWith(' ') ||
      RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)', caseSensitive: false).hasMatch(p))) {
    throw const FormatException('Unsafe path component');
  }
  return path;
}

String validateInstallDestination(String path) {
  _validateLocalPath(path);
  if (path.length > 180 || !path.endsWith('\\MoonRoad')) {
    throw const FormatException('Unsupported destination');
  }
  return path;
}

String normalizeInstallDestination(String input) {
  final path = _validateLocalPath(stripDirectorySuffix(input));
  final last = path.substring(path.lastIndexOf('\\') + 1);
  final destination = last.toLowerCase() == 'moonroad'
      ? '${path.substring(0, path.lastIndexOf('\\') + 1)}MoonRoad'
      : '$path${path.endsWith('\\') ? '' : '\\'}MoonRoad';
  return validateInstallDestination(destination);
}

String migrationDefaultDestination(String legacyPath, String fallback, {String? systemDrive}) {
  // Invalid legacy metadata is not accepted as a directory. The engine will
  // independently validate the registered installation at execution time.
  final legacy = _validateLocalPath(stripDirectorySuffix(legacyPath));
  if (legacy.length <= 3) throw const FormatException('Invalid legacy location');
  final parent = legacy.substring(0, legacy.lastIndexOf('\\') + 1);
  final destination = validateInstallDestination('${parent}MoonRoad');
  final standard = normalizeInstallDestination(fallback);
  // The existing system-drive policy permits only Program Files\MoonRoad.
  if (systemDrive != null && destination.substring(0, 2).toLowerCase() == systemDrive.toLowerCase() &&
      destination.toLowerCase() != standard.toLowerCase()) return standard;
  return destination;
}

String? pickerInitialDirectory(String input) {
  if (!Platform.isWindows) return null;
  try {
    final path = _validateLocalPath(stripDirectorySuffix(input));
    if (Directory(path).existsSync()) return path;
    final parent = path.substring(0, path.lastIndexOf('\\') + 1);
    if (Directory(parent).existsSync()) return parent;
  } catch (_) { /* use the native dialog default */ }
  return null;
}
