import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

class ServerReading {
  final int co2;
  final double temperature;
  final double humidity;
  final String updatedAt;
  final DateTime timestamp;
  final bool isSuccess;
  final String? errorMessage;

  const ServerReading({
    required this.co2,
    required this.temperature,
    required this.humidity,
    required this.updatedAt,
    required this.timestamp,
    this.isSuccess = true,
    this.errorMessage,
  });

  factory ServerReading.error(String message) {
    return ServerReading(
      co2: 0,
      temperature: 0.0,
      humidity: 0.0,
      updatedAt: '',
      timestamp: DateTime.now(),
      isSuccess: false,
      errorMessage: message,
    );
  }

  factory ServerReading.fromJson(Map<String, dynamic> json) {
    return ServerReading(
      co2: (json['co2'] as num?)?.toInt() ?? 0,
      temperature: ((json['temperature'] ?? json['temp']) as num?)?.toDouble() ?? 0.0,
      humidity: ((json['humidity'] ?? json['hum']) as num?)?.toDouble() ?? 0.0,
      updatedAt: json['updated_at']?.toString() ?? json['timestamp']?.toString() ?? '',
      timestamp: DateTime.now(),
      isSuccess: true,
    );
  }
}

class ServerApiService {
  static final ServerApiService instance = ServerApiService._internal();
  ServerApiService._internal();

  /// Seznam adres pro automatické přepojení:
  /// 1. Lokální můstek USB kabelu z portu COM3 na tomto PC (okamžitá odezva, reálný čas)
  /// 2. Tailscale IP Debian serveru (přístupný odkudkoliv)
  /// 3. Původní domácí privátní IP
  static const List<String> candidateUrls = [
    'http://localhost:8080/data',
    'http://100.118.214.116:5000/api/data',
    'http://192.168.68.128:5000/api/data',
  ];

  String serverUrl = candidateUrls.first;

  Timer? _pollingTimer;
  final _readingController = StreamController<ServerReading>.broadcast();
  ServerReading? _lastReading;
  bool _isPolling = false;

  Stream<ServerReading> get readingStream => _readingController.stream;
  ServerReading? get lastReading => _lastReading;
  bool get isPolling => _isPolling;

  /// Spuštění automatického stahování dat ze serveru (výchozí interval 4 sekundy)
  void startAutoPolling({Duration interval = const Duration(seconds: 4)}) {
    _pollingTimer?.cancel();
    _isPolling = true;
    fetchLatest();
    _pollingTimer = Timer.periodic(interval, (_) => fetchLatest());
  }

  /// Zastavení automatického stahování
  void stopAutoPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
    _isPolling = false;
  }

  /// Ruční stažení aktuálních dat s automatickým přepnutím na funkční endpoint
  Future<ServerReading> fetchLatest() async {
    // 1. Zkusíme aktuálně nastavenou URL
    final reading = await _tryFetchFromUrl(serverUrl, timeoutSec: 2);
    if (reading.isSuccess) {
      _lastReading = reading;
      _readingController.add(reading);
      return reading;
    }

    // 2. Pokud aktuální URL selže, vyzkoušíme ostatní dostupné adresy
    for (final altUrl in candidateUrls) {
      if (altUrl == serverUrl) continue;
      final altReading = await _tryFetchFromUrl(altUrl, timeoutSec: 2);
      if (altReading.isSuccess) {
        serverUrl = altUrl; // Uložíme funkční adresu jako primární
        _lastReading = altReading;
        _readingController.add(altReading);
        return altReading;
      }
    }

    // Pokud selhaly všechny možnosti, vrátíme chybu
    _lastReading = reading;
    _readingController.add(reading);
    return reading;
  }

  Future<ServerReading> _tryFetchFromUrl(String url, {int timeoutSec = 2}) async {
    try {
      final uri = Uri.parse(url);
      final response = await http.get(uri).timeout(Duration(seconds: timeoutSec));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) {
          return ServerReading.fromJson(decoded);
        } else {
          return ServerReading.error('Neplatný formát dat ze serveru');
        }
      } else {
        return ServerReading.error('Chyba serveru HTTP ${response.statusCode}');
      }
    } catch (e) {
      return ServerReading.error('Nelze se spojit se serverem: $e');
    }
  }

  /// Volitelné odeslání testovacího záznamu na server
  Future<bool> sendTestReading({required int co2, required double temp, required double hum}) async {
    for (final url in [serverUrl, ...candidateUrls]) {
      try {
        final uri = Uri.parse(url);
        final body = jsonEncode({
          'co2': co2,
          'temperature': temp,
          'humidity': hum,
        });
        final res = await http.post(
          uri,
          headers: {'Content-Type': 'application/json; charset=utf-8'},
          body: body,
        ).timeout(const Duration(seconds: 2));

        if (res.statusCode == 200) {
          await fetchLatest();
          return true;
        }
      } catch (_) {}
    }
    return false;
  }
}
