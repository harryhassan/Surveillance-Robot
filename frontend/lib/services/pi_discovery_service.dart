import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

class PiDiscoveryResult {
  const PiDiscoveryResult({required this.ip, required this.subnets});

  final String? ip;
  final List<String> subnets;
}

class PiDiscoveryService {
  static Future<PiDiscoveryResult> findPi() async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Automatic Pi discovery is available on Windows.');
    }

    final script = await rootBundle.loadString('pi_sensor/find_pi.ps1');
    final tempDir = await Directory.systemTemp.createTemp('pi_discovery_');
    try {
      final scriptFile = File(
        '${tempDir.path}${Platform.pathSeparator}find_pi.ps1',
      );
      await scriptFile.writeAsString(script, flush: true);
      final result = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptFile.path,
      ]);
      if (result.exitCode != 0) {
        final detail = '${result.stderr}'.trim();
        throw StateError(detail.isEmpty ? 'Pi discovery failed.' : detail);
      }

      final decoded = jsonDecode('${result.stdout}') as Map<String, dynamic>;
      return PiDiscoveryResult(
        ip: decoded['ip'] as String?,
        subnets: (decoded['subnets'] as List<dynamic>? ?? const [])
            .map((item) => item.toString())
            .toList(),
      );
    } finally {
      await tempDir.delete(recursive: true);
    }
  }
}
