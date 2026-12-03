import 'dart:io';

Directory moonRoadUserDataDirectory(Directory roaming) {
  final sep = Platform.pathSeparator;
  return Directory('${roaming.path}${sep}MoonRoad${sep}MoonRoad');
}

// Called only by the explicit uninstall command as the interactive user.
// Never run this operation as SYSTEM or an elevated installer worker.
// Refuse visible links and unexpected entry types, inspect the entire tree
// before deleting, and never use a recursive filesystem deletion operation.
void removeMoonRoadUserDataAt(Directory roaming) {
  final target = moonRoadUserDataDirectory(roaming);
  final parent = target.parent;
  FileSystemEntityType kind(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false);
  void requireDirectory(Directory directory) {
    if (kind(directory.path) != FileSystemEntityType.directory) {
      throw FileSystemException('Unexpected data directory', directory.path);
    }
  }
  requireDirectory(roaming);
  if (kind(parent.path) == FileSystemEntityType.notFound) return;
  requireDirectory(parent);
  if (kind(target.path) == FileSystemEntityType.notFound) return;
  requireDirectory(target);

  final files = <File>[];
  final directories = <Directory>[];
  void inspect(Directory directory) {
    requireDirectory(directory);
    for (final entry in directory.listSync(followLinks: false)) {
      final type = kind(entry.path);
      if (type == FileSystemEntityType.directory) {
        inspect(Directory(entry.path));
      } else if (type == FileSystemEntityType.file) {
        files.add(File(entry.path));
      } else {
        throw FileSystemException('Unexpected data entry', entry.path);
      }
    }
    directories.add(directory);
  }

  // Recheck the directory chain before mutation. As a normal-user operation,
  // this is not intended to provide an adversarial filesystem security boundary.
  void requireDataParents(Directory directory) {
    requireDirectory(roaming);
    requireDirectory(parent);
    var current = directory;
    while (current.path != parent.path) {
      requireDirectory(current);
      final next = current.parent;
      if (next.path == current.path) {
        throw FileSystemException('Data path escaped its parent', directory.path);
      }
      current = next;
    }
  }

  inspect(target);
  for (final file in files) {
    requireDataParents(file.parent);
    if (kind(file.path) != FileSystemEntityType.file) {
      throw FileSystemException('Data file changed', file.path);
    }
    file.deleteSync();
  }
  for (final directory in directories) {
    requireDataParents(directory);
    directory.deleteSync(recursive: false);
  }
  // Leave independently preserved migration backups and other siblings alone.
  requireDirectory(parent);
  if (parent.listSync(followLinks: false).isEmpty) {
    parent.deleteSync(recursive: false);
  }
}
