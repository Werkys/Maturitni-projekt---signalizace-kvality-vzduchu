import '../models/wifi_network.dart';

Future<List<ScannedWifiNetwork>> scanSystemWifi() async {
  // Reálné sítě zaznamenané v okolí senzoru (fallback pro webové prostředí)
  return const [
    ScannedWifiNetwork(ssid: 'jancik', signalPercent: 100, isSecure: true),
    ScannedWifiNetwork(ssid: 'M63', signalPercent: 45, isSecure: true),
    ScannedWifiNetwork(ssid: 'orech', signalPercent: 25, isSecure: true),
    ScannedWifiNetwork(ssid: 'TP-Link_B4DC', signalPercent: 20, isSecure: true),
    ScannedWifiNetwork(ssid: 'T-214642', signalPercent: 15, isSecure: true),
    ScannedWifiNetwork(ssid: 'O2-internet-534', signalPercent: 15, isSecure: true),
  ];
}
