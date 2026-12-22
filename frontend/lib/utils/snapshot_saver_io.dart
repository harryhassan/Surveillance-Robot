import 'dart:io';
import 'dart:typed_data';

String snapshotDirectoryPath() {
  final home = Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      '.';
  return '$home${Platform.pathSeparator}Pictures'
      '${Platform.pathSeparator}SurveillanceSnapshots';
}

Future<String> saveSnapshotBytes(String filename, Uint8List bytes) async {
  final dir = Directory(snapshotDirectoryPath());
  await dir.create(recursive: true);
  final f = File('${dir.path}${Platform.pathSeparator}$filename');
  await f.writeAsBytes(bytes);
  return f.path;
}
