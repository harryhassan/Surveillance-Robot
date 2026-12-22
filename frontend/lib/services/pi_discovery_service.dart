import 'pi_discovery_stub.dart'
    if (dart.library.io) 'pi_discovery_io.dart';

class PiDiscoveryResult {
  const PiDiscoveryResult({required this.ip, required this.subnets});

  final String? ip;
  final List<String> subnets;
}

class PiDiscoveryService {
  static Future<PiDiscoveryResult> findPi() => findPiImpl();
}
