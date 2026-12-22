import 'pi_discovery_service.dart';

Future<PiDiscoveryResult> findPiImpl() async {
  throw UnsupportedError(
    'Automatic Pi discovery is only available in the Windows desktop app. Enter ws://<pi-ip>:8765 manually.',
  );
}
