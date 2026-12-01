import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/air_data_point.dart';
import '../services/air_quality_service.dart';
import '../services/device_config_service.dart';
import '../services/server_api_service.dart';
import '../widgets/interactive_chart.dart';
import '../widgets/metric_card.dart';
import '../widgets/period_selector.dart';
import '../widgets/traffic_light_badge.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final DeviceConfigService _deviceConfig = DeviceConfigService.instance;

  PeriodType _selectedPeriod = PeriodType.week;
  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;

  int _liveCo2 = 765;
  double _liveTemp = 21.8;
  double _liveHum = 44.5;
  DateTime _lastMeasurementTime = DateTime.now();

  bool _isServerConnected = false;
  String? _serverError;
  String? _sensorError;

  final List<AirDataPoint> _liveDataBuffer = [];
  List<AirDataPoint>? _remoteHistoricalData;
  bool _hasLoadedInitialHistory = false;
  StreamSubscription? _serverSub;

  @override
  void initState() {
    super.initState();
    _deviceConfig.addListener(_onDeviceConfigUpdate);
    _initLiveBuffer();
    _initServerAutoPolling();
  }

  void _onDeviceConfigUpdate() {
    if (mounted) setState(() {});
  }

  void _initLiveBuffer() {
    final now = DateTime.now();
    final rand = Random(42);
    for (int i = 14; i >= 0; i--) {
      final t = now.subtract(Duration(seconds: i * 4));
      final jitter = rand.nextInt(15) - 7;
      _liveDataBuffer.add(
        AirDataPoint(
          timestamp: t,
          co2: (_liveCo2 + (i == 0 ? 0 : jitter)).clamp(400, 2500),
          temperature: _liveTemp,
          humidity: _liveHum,
        ),
      );
    }
  }

  void _initServerAutoPolling() {
    final server = ServerApiService.instance;
    server.startAutoPolling(interval: const Duration(seconds: 4));

    _serverSub = server.readingStream.listen((reading) {
      if (!mounted) return;
      final wasConnected = _isServerConnected;
      setState(() {
        if (reading.isSuccess) {
          _isServerConnected = true;
          _serverError = null;

          if (reading.co2 > 0) {
            _liveCo2 = reading.co2;
            _liveTemp = reading.temperature;
            _liveHum = reading.humidity;
            _lastMeasurementTime = reading.timestamp;

            if (_liveDataBuffer.isEmpty ||
                _liveDataBuffer.last.co2 != reading.co2 ||
                _liveDataBuffer.last.temperature != reading.temperature) {
              _liveDataBuffer.add(
                AirDataPoint(
                  timestamp: reading.timestamp,
                  co2: reading.co2,
                  temperature: reading.temperature,
                  humidity: reading.humidity,
                ),
              );

              if (_liveDataBuffer.length > 60) {
                _liveDataBuffer.removeAt(0);
              }
            }
          }
        } else {
          _isServerConnected = false;
          _serverError = reading.errorMessage;
        }
      });

      if (reading.isSuccess && (!wasConnected || !_hasLoadedInitialHistory)) {
        _hasLoadedInitialHistory = true;
        _loadRemoteHistory();
      }
    });
  }

  Future<void> _loadRemoteHistory() async {
    final recent = await ServerApiService.instance.fetchRecentReadings(limit: 60);
    final historical = await ServerApiService.instance.fetchHistoricalData(
      period: _selectedPeriod,
      year: _selectedYear,
      month: _selectedMonth,
    );

    if (!mounted) return;
    setState(() {
      if (recent != null && recent.isNotEmpty) {
        _liveDataBuffer
          ..clear()
          ..addAll(recent);
      }
      _remoteHistoricalData = historical;
    });
  }

  Future<void> _loadHistoricalOnly() async {
    final historical = await ServerApiService.instance.fetchHistoricalData(
      period: _selectedPeriod,
      year: _selectedYear,
      month: _selectedMonth,
    );
    if (!mounted) return;
    setState(() {
      _remoteHistoricalData = historical;
    });
  }

  @override
  void dispose() {
    _deviceConfig.removeListener(_onDeviceConfigUpdate);
    _serverSub?.cancel();
    ServerApiService.instance.stopAutoPolling();
    super.dispose();
  }

  Future<void> _refreshServerData() async {
    final reading = await ServerApiService.instance.fetchLatest();
    if (mounted) {
      if (reading.isSuccess && reading.co2 > 0) {
        setState(() {
          _isServerConnected = true;
          _serverError = null;
          _liveCo2 = reading.co2;
          _liveTemp = reading.temperature;
          _liveHum = reading.humidity;
          _lastMeasurementTime = reading.timestamp;

          _liveDataBuffer.add(
            AirDataPoint(
              timestamp: reading.timestamp,
              co2: reading.co2,
              temperature: reading.temperature,
              humidity: reading.humidity,
            ),
          );

          if (_liveDataBuffer.length > 60) {
            _liveDataBuffer.removeAt(0);
          }
        });
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reading.isSuccess
                ? 'Data načtena ze serveru: ${reading.co2} ppm'
                : 'Chyba serveru: ${reading.errorMessage}',
          ),
          backgroundColor: reading.isSuccess ? const Color(0xFF0087CD) : const Color(0xFFDC2626),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  List<AirDataPoint> _getHistoricalData() {
    if (_remoteHistoricalData != null && _remoteHistoricalData!.isNotEmpty) {
      return _remoteHistoricalData!;
    }
    switch (_selectedPeriod) {
      case PeriodType.week:
        return AirQualityService.getWeekData('stcc4-main');
      case PeriodType.month:
        return AirQualityService.getMonthData('stcc4-main', _selectedYear, _selectedMonth);
      case PeriodType.year:
        return AirQualityService.getYearData('stcc4-main', _selectedYear);
    }
  }

  String _getHistoricalChartTitle() {
    switch (_selectedPeriod) {
      case PeriodType.week:
        return 'Dlouhodobý přehled – týdenní průměry';
      case PeriodType.month:
        final monthName = PeriodSelector.monthNames[_selectedMonth - 1];
        return 'Dlouhodobý přehled – denní průměry: $monthName $_selectedYear';
      case PeriodType.year:
        return 'Dlouhodobý přehled – měsíční průměry: rok $_selectedYear';
    }
  }

  @override
  Widget build(BuildContext context) {
    final historicalData = _getHistoricalData();

    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        toolbarHeight: 56,
        backgroundColor: const Color(0xFF0087CD),
        title: const Text(
          'Sledování kvality ovzduší',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
            color: Colors.white,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 9,
                  height: 9,
                  color: _isServerConnected ? const Color(0xFF22C55E) : const Color(0xFFEF4444),
                ),
                const SizedBox(width: 6),
                Text(
                  _isServerConnected ? 'SERVER ONLINE' : 'SERVER OFFLINE',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.refresh_sharp, color: Colors.white, size: 20),
                  tooltip: 'Obnovit data ze serveru',
                  onPressed: _refreshServerData,
                ),
              ],
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_serverError != null) ...[
              _buildAlertBox('CHYBA PŘIPOJENÍ K SERVERU', _serverError!),
              const SizedBox(height: 14),
            ],
            if (_sensorError != null) ...[
              _buildAlertBox('VAROVÁNÍ MĚŘICÍ SONDY', _sensorError!),
              const SizedBox(height: 14),
            ],

            // Aktuální naměřené hodnoty – responzivní rozložení pro desktop i telefon
            LayoutBuilder(
              builder: (context, constraints) {
                final co2Card = MetricCard(
                  title: 'Aktuální oxid uhličitý',
                  value: '$_liveCo2',
                  unit: 'ppm',
                  accentColor: const Color(0xFF0087CD),
                  subtitle: 'Aktualizováno: ${DateFormat('HH:mm:ss').format(_lastMeasurementTime)}',
                );
                final tempCard = MetricCard(
                  title: 'Aktuální teplota',
                  value: _liveTemp.toStringAsFixed(1),
                  unit: '°C',
                  accentColor: const Color(0xFF059669),
                  subtitle: 'Optimum: 20 – 24 °C',
                );
                final humCard = MetricCard(
                  title: 'Relativní vlhkost',
                  value: _liveHum.toStringAsFixed(0),
                  unit: '% RH',
                  accentColor: const Color(0xFF0284C7),
                  subtitle: 'Optimum: 40 – 60 %',
                );

                if (constraints.maxWidth < 560) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      co2Card,
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: tempCard),
                          const SizedBox(width: 12),
                          Expanded(child: humCard),
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 4, child: co2Card),
                    const SizedBox(width: 12),
                    Expanded(flex: 3, child: tempCard),
                    const SizedBox(width: 12),
                    Expanded(flex: 3, child: humCard),
                  ],
                );
              },
            ),

            const SizedBox(height: 12),

            // Indikátor stavu místnosti (semafor)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFD9D9D9)),
              ),
              child: Row(
                children: [
                  const Text(
                    'STAV MÍSTNOSTI:',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                      color: Color(0xFF4B5563),
                    ),
                  ),
                  const Spacer(),
                  TrafficLightBadge(co2: _liveCo2),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // Horní graf: Živý průběh měření CO2 v čase
            AirQualityChart(
              title: 'Aktuální průběh měření CO2 v čase',
              lineLegend: 'Živé měření',
              isLive: true,
              dataPoints: _liveDataBuffer,
            ),

            const SizedBox(height: 20),

            // Volič období pro dlouhodobý přehled
            PeriodSelector(
              currentPeriod: _selectedPeriod,
              selectedMonth: _selectedMonth,
              selectedYear: _selectedYear,
              onPeriodChanged: (period) {
                setState(() => _selectedPeriod = period);
                _loadHistoricalOnly();
              },
              onMonthChanged: (m) {
                setState(() => _selectedMonth = m);
                _loadHistoricalOnly();
              },
              onYearChanged: (y) {
                setState(() => _selectedYear = y);
                _loadHistoricalOnly();
              },
            ),

            const SizedBox(height: 12),

            // Spodní graf: Dlouhodobý přehled podle vybraného období
            AirQualityChart(
              title: _getHistoricalChartTitle(),
              lineLegend: 'Průměrné CO2',
              isLive: false,
              dataPoints: historicalData,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAlertBox(String title, String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFEBEE),
        border: Border.all(color: const Color(0xFFB71C1C), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: Color(0xFFB71C1C),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            message,
            style: const TextStyle(fontSize: 12, color: Color(0xFF7F1D1D)),
          ),
        ],
      ),
    );
  }
}
