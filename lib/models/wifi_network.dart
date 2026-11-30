class SavedWifiNetwork {
  final String ssid;
  final String password;
  final DateTime savedAt;
  final bool isActive;

  const SavedWifiNetwork({
    required this.ssid,
    required this.password,
    required this.savedAt,
    this.isActive = false,
  });

  SavedWifiNetwork copyWith({
    String? ssid,
    String? password,
    DateTime? savedAt,
    bool? isActive,
  }) {
    return SavedWifiNetwork(
      ssid: ssid ?? this.ssid,
      password: password ?? this.password,
      savedAt: savedAt ?? this.savedAt,
      isActive: isActive ?? this.isActive,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'ssid': ssid,
      'password': password,
      'savedAt': savedAt.toIso8601String(),
      'isActive': isActive,
    };
  }

  factory SavedWifiNetwork.fromJson(Map<String, dynamic> json) {
    return SavedWifiNetwork(
      ssid: json['ssid'] as String? ?? '',
      password: json['password'] as String? ?? '',
      savedAt: json['savedAt'] != null
          ? DateTime.tryParse(json['savedAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      isActive: json['isActive'] as bool? ?? false,
    );
  }
}

class ScannedWifiNetwork {
  final String ssid;
  final int signalPercent;
  final bool isSecure;

  const ScannedWifiNetwork({
    required this.ssid,
    required this.signalPercent,
    this.isSecure = true,
  });
}
