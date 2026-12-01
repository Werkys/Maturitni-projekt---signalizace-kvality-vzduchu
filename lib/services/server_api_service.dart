import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/air_data_point.dart';
import 'api_config.dart';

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

  String? _activeBaseUrl;

  String get serverUrl => '${_activeBaseUrl ?? ApiConfig.primaryBaseUrl}/api/data';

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

  /// Ruční stažení aktuálních dat s automatickým výběrem funkčního endpointu
  Future<ServerReading> fetchLatest() async {
    final bases = <String>[
      if (_activeBaseUrl != null) _activeBaseUrl!,
      ...ApiConfig.baseCandidates.where((b) => b != _activeBaseUrl),
    ];

    ServerReading? lastError;

    for (final base in bases) {
      // Docker / Debian backend používá /api/data, lokální serial_bridge podporuje /data
      for (final path in const ['/api/data', '/data']) {
        final reading = await _tryFetchFromUrl('$base$path', timeoutSec: 2);
        if (reading.isSuccess) {
          _activeBaseUrl = base;
          ApiConfig.setResolvedBaseUrl(base);
          _lastReading = reading;
          _readingController.add(reading);
          return reading;
        }
        lastError = reading;
      }
    }

    final failure = lastError ?? ServerReading.error('Server není dostupný');
    _lastReading = failure;
    _readingController.add(failure);
    return failure;
  }

  Future<ServerReading> _tryFetchFromUrl(String url, {int timeoutSec = 2}) async {
    try {
      final uri = Uri.parse(url);
      final response = await http.get(uri).timeout(Duration(seconds: timeoutSec));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic> && decoded.containsKey('co2')) {
          return ServerReading.fromJson(decoded);
        }
        return ServerReading.error('Neplatný formát dat ze serveru');
      }
      return ServerReading.error('Chyba serveru HTTP ${response.statusCode}');
    } catch (e) {
      return ServerReading.error('Nelze se spojit se serverem: $e');
    }
  }

  /// Načte nedávná živá měření z databáze backendu (pro graf po obnovení stránky)
  Future<List<AirDataPoint>?> fetchRecentReadings({int limit = 60}) async {
    final base = _activeBaseUrl ?? ApiConfig.primaryBaseUrl;
    try {
      final uri = Uri.parse('$base/api/history/recent?limit=$limit');
      final response = await http.get(uri).timeout(const Duration(seconds: 2));
      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List || decoded.isEmpty) return null;

      return decoded.whereType<Map<String, dynamic>>().map((item) {
        final ts = DateTime.tryParse(item['timestamp']?.toString() ?? '') ?? DateTime.now();
        return AirDataPoint(
          timestamp: ts,
          co2: (item['co2'] as num?)?.toInt() ?? 0,
          temperature: (item['temperature'] as num?)?.toDouble() ?? 0.0,
          humidity: (item['humidity'] as num?)?.toDouble() ?? 0.0,
        );
      }).toList();
    } catch (_) {
      return null;
    }
  }

  /// Načte agregovanou historii (týden / měsíc / rok) ze SQLite databáze backendu
  Future<List<AirDataPoint>?> fetchHistoricalData({
    required PeriodType period,
    required int year,
    required int month,
  }) async {
    final base = _activeBaseUrl ?? ApiConfig.primaryBaseUrl;
    final periodStr = switch (period) {
      PeriodType.week => 'week',
      PeriodType.month => 'month',
      PeriodType.year => 'year',
    };

    try {
      final uri = Uri.parse('$base/api/history?period=$periodStr&year=$year&month=$month');
      final response = await http.get(uri).timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['hasData'] != true) return null;

      final rawPoints = decoded['points'];
      if (rawPoints is! List) return null;

      return rawPoints.whereType<Map<String, dynamic>>().map((item) {
        final ts = DateTime.tryParse(item['timestamp']?.toString() ?? '') ?? DateTime.now();
        return AirDataPoint(
          timestamp: ts,
          co2: (item['co2'] as num?)?.toInt() ?? 0,
          temperature: (item['temperature'] as num?)?.toDouble() ?? 0.0,
          humidity: (item['humidity'] as num?)?.toDouble() ?? 0.0,
          label: item['label']?.toString(),
        );
      }).toList();
    } catch (_) {
      return null;
    }
  }

  /// Volitelné odeslání testovacího záznamu na server
  Future<bool> sendTestReading({required int co2, required double temp, required double hum}) async {
    final bases = <String>[
      if (_activeBaseUrl != null) _activeBaseUrl!,
      ...ApiConfig.baseCandidates.where((b) => b != _activeBaseUrl),
    ];

    for (final base in bases) {
      for (final path in const ['/api/data', '/data']) {
        try {
          final uri = Uri.parse('$base$path');
          final body = jsonEncode({
            'co2': co2,
            'temperature': temp,
            'humidity': hum,
          });
          final res = await http
              .post(
                uri,
                headers: {'Content-Type': 'application/json; charset=utf-8'},
                body: body,
              )
              .timeout(const Duration(seconds: 2));

          if (res.statusCode == 200) {
            _activeBaseUrl = base;
            ApiConfig.setResolvedBaseUrl(base);
            await fetchLatest();
            return true;
          }
        } catch (_) {}
      }
    }
    return false;
  }
}
