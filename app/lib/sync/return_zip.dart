import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// Build one zip of the ready return packages for the Downloads
/// export (spec 4.1, v1.9.10) — the flow for tablets where OneDrive
/// never appears in the system file picker.
///
/// Layout mirrors the SAF export's `In/` layout, so the PC files it
/// the same way (packet_receive.py unzips it into `In/` first):
///   <package>/...            one top-level folder per return package
///   _state/...               item states, when present
///   _annotated/...           annotated pages, when present
/// The zip is written to [stagingDir] as [zipName]; the caller offers
/// it to the system save picker (Downloads) and never marks the
/// packages sent — the PC confirms by filing them.
Future<File> buildReturnZip({
  required List<Directory> packageDirs,
  Directory? stateDir,
  Directory? annotatedDir,
  required Directory stagingDir,
  required String zipName,
}) async {
  final archive = Archive();
  Future<void> addTree(Directory dir, String archiveRoot) async {
    final files = <File>[];
    await for (final entity
        in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) files.add(entity);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final rel =
          p.relative(file.path, from: dir.path).replaceAll('\\', '/');
      final bytes = await file.readAsBytes();
      archive.addFile(ArchiveFile('$archiveRoot/$rel', bytes.length, bytes));
    }
  }

  for (final dir in packageDirs) {
    await addTree(dir, p.basename(dir.path));
  }
  if (stateDir != null && await stateDir.exists()) {
    await addTree(stateDir, '_state');
  }
  if (annotatedDir != null && await annotatedDir.exists()) {
    await addTree(annotatedDir, '_annotated');
  }
  await stagingDir.create(recursive: true);
  final zipFile = File(p.join(stagingDir.path, zipName));
  await zipFile.writeAsBytes(ZipEncoder().encode(archive)!);
  return zipFile;
}
