import 'dart:convert';
import 'dart:io';

bool get isWindowsPlatform => Platform.isWindows;

class LocalWslProcess {
  LocalWslProcess(this._p);
  final Process _p;

  Stream<List<int>> get stdout => _p.stdout;
  Stream<List<int>> get stderr => _p.stderr;
  Future<int> get exitCode => _p.exitCode;

  void writeln(String text) => _p.stdin.writeln(text);
  bool kill() => _p.kill();
}

Future<({int code, String out})> runWslBash(
  String distro,
  String script,
  List<int> Function(List<int>) stripNul,
) async {
  final p = await Process.start(
    'wsl',
    ['-d', distro, '-e', 'bash', '-s'],
    environment: const {'WSL_UTF8': '1'},
  );
  p.stdin.write(script);
  await p.stdin.close();
  final out = StringBuffer();
  await Future.wait([
    p.stdout.map(stripNul).transform(utf8.decoder).forEach(out.write),
    p.stderr.map(stripNul).transform(utf8.decoder).forEach(out.write),
  ]);
  return (code: await p.exitCode, out: out.toString());
}

Future<LocalWslProcess> startWslProcess(
  String distro,
  String scriptPath,
) async {
  final p = await Process.start(
    'wsl',
    ['-d', distro, '-e', 'bash', '-c', 'exec setsid -w bash "$scriptPath"'],
    environment: const {'WSL_UTF8': '1'},
  );
  return LocalWslProcess(p);
}
