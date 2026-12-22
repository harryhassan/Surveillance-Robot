import 'dart:typed_data';

String snapshotDirectoryPath() => '';

Future<String> saveSnapshotBytes(String filename, Uint8List bytes) async {
  throw UnsupportedError('Saving snapshots to disk is disabled on Web.');
}
