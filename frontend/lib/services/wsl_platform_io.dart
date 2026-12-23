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

Future<List<({String name, String ip})>> listLocalHostIps() async {
  final out = <({String name, String ip})>[];
  final seen = <String>{};
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final iface in interfaces) {
      final n = iface.name.toLowerCase();
      if (n.contains('wsl') || n.contains('loopback') || n.contains('vethernet')) {
        continue;
      }
      for (final addr in iface.addresses) {
        final ip = addr.address;
        if (ip.startsWith('127.') ||
            ip.startsWith('169.254.') ||
            ip.startsWith('10.255.255.') ||
            !seen.add(ip)) {
          continue;
        }
        out.add((name: iface.name, ip: ip));
      }
    }
  } catch (_) {
    // Ignore interface enumeration errors on restricted platforms.
  }
  out.sort((a, b) {
    int score(({String name, String ip}) e) {
      if (e.name.toLowerCase().contains('wi-fi') ||
          e.name.toLowerCase().contains('wifi') ||
          e.ip.startsWith('192.168.')) {
        return 0;
      }
      return 1;
    }

    final s = score(a).compareTo(score(b));
    return s != 0 ? s : a.name.compareTo(b.name);
  });
  return out;
}

Future<bool> checkTcpPort(String host, int port, {int timeoutMs = 1500}) async {
  try {
    final sock = await Socket.connect(
      host,
      port,
      timeout: Duration(milliseconds: timeoutMs),
    );
    sock.destroy();
    return true;
  } catch (_) {
    return false;
  }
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
