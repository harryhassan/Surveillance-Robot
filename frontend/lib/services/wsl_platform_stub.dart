bool get isWindowsPlatform => false;

class LocalWslProcess {
  Stream<List<int>> get stdout => const Stream.empty();
  Stream<List<int>> get stderr => const Stream.empty();
  Future<int> get exitCode => Future.value(0);

  void writeln(String text) {}
  bool kill() => false;
}

Future<({int code, String out})> runWslBash(
  String distro,
  String script,
  List<int> Function(List<int>) stripNul,
) async {
  throw UnsupportedError('Local WSL commands are not available on Web.');
}

Future<List<({String name, String ip})>> listLocalHostIps() async => const [];

Future<bool> checkTcpPort(String host, int port, {int timeoutMs = 1500}) async => false;

Future<LocalWslProcess> startWslProcess(
  String distro,
  String scriptPath,
) async {
  throw UnsupportedError('Local WSL commands are not available on Web.');
}
