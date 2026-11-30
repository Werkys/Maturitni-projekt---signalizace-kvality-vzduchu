import '../models/wifi_network.dart';
import 'wifi_scanner_stub.dart'
    if (dart.library.io) 'wifi_scanner_io.dart' as scanner_impl;

Future<List<ScannedWifiNetwork>> scanWifiNetworks() async {
  return scanner_impl.scanSystemWifi();
}
