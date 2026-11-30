import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/wifi_network.dart';
import '../services/auth_service.dart';
import '../services/device_config_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final AuthService _auth = AuthService.instance;
  final DeviceConfigService _deviceConfig = DeviceConfigService.instance;

  // Pole pro přihlášení
  final TextEditingController _loginUsernameController = TextEditingController();
  final TextEditingController _loginPasswordController = TextEditingController();
  bool _obscureLoginPassword = true;
  String? _loginError;

  // Pole pro nastavení účtu
  late TextEditingController _displayNameController;
  late TextEditingController _usernameController;
  late TextEditingController _passwordController;
  bool _obscureAccountPassword = true;

  // Rozbalovací sekce
  bool _isAccountSectionExpanded = true;
  bool _isConfigSectionExpanded = true;

  // Skenování sítí
  List<ScannedWifiNetwork>? _scannedNetworks;
  ScannedWifiNetwork? _selectedScannedNetwork;
  final TextEditingController _scannedPasswordController = TextEditingController();
  bool _obscureScannedPassword = true;

  // Manuální zadání nové sítě
  final TextEditingController _manualSsidController = TextEditingController();
  final TextEditingController _manualPasswordController = TextEditingController();
  bool _obscureManualPassword = true;

  @override
  void initState() {
    super.initState();
    _auth.addListener(_onServiceUpdate);
    _deviceConfig.addListener(_onServiceUpdate);

    _displayNameController = TextEditingController(text: _auth.displayName);
    _usernameController = TextEditingController(text: _auth.username);
    _passwordController = TextEditingController(text: _auth.password);
  }

  void _onServiceUpdate() {
    if (mounted) {
      setState(() {
        if (_auth.isLoggedIn) {
          _displayNameController.text = _auth.displayName;
          _usernameController.text = _auth.username;
          _passwordController.text = _auth.password;
        }
      });
    }
  }

  @override
  void dispose() {
    _auth.removeListener(_onServiceUpdate);
    _deviceConfig.removeListener(_onServiceUpdate);

    _loginUsernameController.dispose();
    _loginPasswordController.dispose();
    _displayNameController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _scannedPasswordController.dispose();
    _manualSsidController.dispose();
    _manualPasswordController.dispose();

    super.dispose();
  }

  Future<void> _handleLogin() async {
    final user = _loginUsernameController.text.trim();
    final pass = _loginPasswordController.text;

    if (user.isEmpty || pass.isEmpty) {
      setState(() {
        _loginError = 'Vyplňte prosím uživatelské jméno i heslo.';
      });
      return;
    }

    final success = await _auth.login(user, pass);
    if (!success) {
      setState(() {
        _loginError = 'Nesprávné uživatelské jméno nebo heslo.';
      });
    } else {
      setState(() {
        _loginError = null;
        _loginPasswordController.clear();
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Přihlášení proběhlo úspěšně.'),
            backgroundColor: Color(0xFF0087CD),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _handleLogout() async {
    await _auth.logout();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Správce byl odhlášen.'),
          backgroundColor: Color(0xFF4B5563),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _handleSaveAccount() async {
    final newDisplay = _displayNameController.text.trim();
    final newUser = _usernameController.text.trim();
    final newPass = _passwordController.text;

    if (newDisplay.isEmpty || newUser.isEmpty || newPass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vyplňte prosím všechna pole účtu.'),
          backgroundColor: Color(0xFFDC2626),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    final success = await _auth.updateCredentials(
      newDisplayName: newDisplay,
      newUsername: newUser,
      newPassword: newPass,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Údaje správce byly úspěšně uloženy.'
                : 'Při ukládání údajů došlo k chybě.',
          ),
          backgroundColor: success ? const Color(0xFF0087CD) : const Color(0xFFDC2626),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _handleScanNetworks() async {
    setState(() {
      _selectedScannedNetwork = null;
      _scannedPasswordController.clear();
    });
    final results = await _deviceConfig.scanNetworks();
    if (mounted) {
      setState(() {
        _scannedNetworks = results;
      });
    }
  }

  Future<void> _handleConnectScannedNetwork() async {
    if (_selectedScannedNetwork == null) return;
    final ssid = _selectedScannedNetwork!.ssid;
    final pass = _scannedPasswordController.text;

    await _deviceConfig.saveNetwork(ssid, pass, setActive: true);

    if (mounted) {
      setState(() {
        _selectedScannedNetwork = null;
        _scannedPasswordController.clear();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Přepojuji zařízení na síť: $ssid'),
          backgroundColor: const Color(0xFF0087CD),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _handleDisconnectWifi() async {
    await _deviceConfig.disconnectWifi();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Zařízení bylo odpojeno od Wi-Fi sítě.'),
          backgroundColor: Color(0xFF4B5563),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _handleSaveManualNetwork() async {
    final ssid = _manualSsidController.text.trim();
    final pass = _manualPasswordController.text;

    if (ssid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Zadejte prosím název sítě SSID.'),
          backgroundColor: Color(0xFFDC2626),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    await _deviceConfig.saveNetwork(ssid, pass, setActive: true);

    if (mounted) {
      _manualSsidController.clear();
      _manualPasswordController.clear();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Přepojuji zařízení na síť: $ssid'),
          backgroundColor: const Color(0xFF0087CD),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        toolbarHeight: 56,
        backgroundColor: const Color(0xFF0087CD),
        title: const Text(
          'Nastavení a konfigurace',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
            color: Colors.white,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Karta stavu přihlášení / přihlašovací formulář
            _buildAuthHeaderCard(),

            const SizedBox(height: 20),

            if (!_auth.isLoggedIn) ...[
              // Zamčená sekce s upozorněním
              _buildLockedNoticeCard(),
            ] else ...[
              // Sekce 1: Nastavení účtu
              _buildAccountSettingsSection(),

              const SizedBox(height: 16),

              // Sekce 2: Konfigurace zařízení
              _buildDeviceConfigSection(),
            ],
          ],
        ),
      ),
    );
  }

  // Horní karta přihlášení nebo stavu přihlášeného správce
  Widget _buildAuthHeaderCard() {
    if (_auth.isLoggedIn) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFFD9D9D9)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 44,
              height: 44,
              color: const Color(0xFF0087CD),
              child: const Icon(
                Icons.admin_panel_settings_sharp,
                color: Colors.white,
                size: 26,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PŘIHLÁŠENÝ SPRÁVCE:',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      color: Color(0xFF6B7280),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _auth.displayName,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF111827),
                    ),
                  ),
                  Text(
                    'Účet: ${_auth.username}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: Color(0xFF4B5563),
                    ),
                  ),
                ],
              ),
            ),
            InkWell(
              onTap: _handleLogout,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  border: Border.all(color: const Color(0xFFDC2626)),
                ),
                child: const Text(
                  'ODHLÁSIT SE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                    color: Color(0xFFDC2626),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFD9D9D9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                color: const Color(0xFF0087CD),
                child: const Icon(
                  Icons.lock_outline_sharp,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PŘIHLÁŠENÍ SPRÁVCE',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                        color: Color(0xFF111827),
                      ),
                    ),
                    Text(
                      'Pro konfiguraci zařízení zadejte přihlašovací údaje',
                      style: TextStyle(
                        fontSize: 11,
                        color: Color(0xFF6B7280),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_loginError != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFEBEE),
                border: Border.all(color: const Color(0xFFB71C1C)),
              ),
              child: Text(
                _loginError!,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFB71C1C),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
          _buildTextField(
            controller: _loginUsernameController,
            label: 'Uživatelské jméno',
            hint: 'např. admin',
          ),
          const SizedBox(height: 12),
          _buildTextField(
            controller: _loginPasswordController,
            label: 'Heslo',
            hint: 'zadejte heslo',
            obscureText: _obscureLoginPassword,
            onToggleObscure: () => setState(() => _obscureLoginPassword = !_obscureLoginPassword),
          ),
          const SizedBox(height: 16),
          InkWell(
            onTap: _handleLogin,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFF0087CD),
              ),
              child: const Text(
                'PŘIHLÁSIT SE',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Karta zamčeného obsahu pro nepřihlášeného uživatele
  Widget _buildLockedNoticeCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFD9D9D9)),
      ),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            color: const Color(0xFFF3F4F6),
            child: const Icon(
              Icons.lock_clock_sharp,
              size: 28,
              color: Color(0xFF9CA3AF),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'PŘÍSTUP UZAMČEN',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: Color(0xFF374151),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Konfigurace měřicího zařízení i správa účtu jsou dostupné pouze po úspěšném přihlášení správce.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: Color(0xFF6B7280),
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  // Sekce 1: Nastavení účtu (akordeon)
  Widget _buildAccountSettingsSection() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFD9D9D9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildAccordionHeader(
            title: 'NASTAVENÍ ÚČTU',
            icon: Icons.manage_accounts_sharp,
            isExpanded: _isAccountSectionExpanded,
            onToggle: () => setState(() => _isAccountSectionExpanded = !_isAccountSectionExpanded),
          ),
          if (_isAccountSectionExpanded) ...[
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildTextField(
                    controller: _displayNameController,
                    label: 'Zobrazené jméno',
                    hint: 'např. administrátor',
                  ),
                  const SizedBox(height: 12),
                  _buildTextField(
                    controller: _usernameController,
                    label: 'Uživatelské jméno',
                    hint: 'např. admin',
                  ),
                  const SizedBox(height: 12),
                  _buildTextField(
                    controller: _passwordController,
                    label: 'Heslo',
                    hint: 'zadejte nové heslo',
                    obscureText: _obscureAccountPassword,
                    onToggleObscure: () => setState(() => _obscureAccountPassword = !_obscureAccountPassword),
                  ),
                  const SizedBox(height: 16),
                  InkWell(
                    onTap: _handleSaveAccount,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: const BoxDecoration(
                        color: Color(0xFF0087CD),
                      ),
                      child: const Text(
                        'ULOŽIT ZMĚNY',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // Sekce 2: Konfigurace zařízení
  Widget _buildDeviceConfigSection() {
    final activeSsid = _deviceConfig.activeSsid;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFD9D9D9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildAccordionHeader(
            title: 'KONFIGURACE ZAŘÍZENÍ',
            icon: Icons.settings_input_composite_sharp,
            isExpanded: _isConfigSectionExpanded,
            onToggle: () => setState(() => _isConfigSectionExpanded = !_isConfigSectionExpanded),
          ),
          if (_isConfigSectionExpanded) ...[
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Přehledný stav aktivní sítě s možností odpojení
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F7F7),
                      border: Border.all(color: const Color(0xFFD9D9D9)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.wifi_sharp,
                          size: 20,
                          color: activeSsid != null ? const Color(0xFF16A34A) : const Color(0xFF9CA3AF),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'AKTIVNÍ WI-FI SÍŤ:',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.3,
                                  color: Color(0xFF6B7280),
                                ),
                              ),
                              Text(
                                activeSsid != null
                                    ? 'Připojeno: $activeSsid'
                                    : 'Zařízení není připojeno k žádné Wi-Fi síti.',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  fontFamily: 'monospace',
                                  color: activeSsid != null ? const Color(0xFF111827) : const Color(0xFFDC2626),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (activeSsid != null) ...[
                          InkWell(
                            onTap: _handleDisconnectWifi,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(color: const Color(0xFFDC2626)),
                              ),
                              child: const Text(
                                'ODPOJIT OD SÍTĚ',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFDC2626),
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Podsekce 1: Uložené sítě
                  _buildSavedNetworksSubSection(),

                  const SizedBox(height: 20),

                  // Podsekce 2: Skenování reálných dostupných sítí
                  _buildScanNetworksSubSection(),

                  const SizedBox(height: 20),

                  // Podsekce 3: Manuální zadání sítě
                  _buildManualNetworkSubSection(),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // 1. Podsekce: Uložené sítě
  Widget _buildSavedNetworksSubSection() {
    final saved = _deviceConfig.savedNetworks;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'ULOŽENÉ SÍTĚ V ZAŘÍZENÍ',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            color: Color(0xFF374151),
          ),
        ),
        const SizedBox(height: 8),
        if (saved.isEmpty) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFD9D9D9)),
            ),
            child: const Text(
              'Žádné uložené sítě v paměti zařízení.',
              style: TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
            ),
          ),
        ] else ...[
          for (final net in saved) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFD9D9D9)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.wifi_sharp,
                    size: 18,
                    color: net.isActive ? const Color(0xFF0087CD) : const Color(0xFF9CA3AF),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          net.ssid,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'monospace',
                            color: Color(0xFF111827),
                          ),
                        ),
                        Text(
                          'Uloženo: ${DateFormat('d. M. yyyy').format(net.savedAt)}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Color(0xFF6B7280),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (net.isActive && _deviceConfig.isWifiConnected) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        border: Border.all(color: const Color(0xFF16A34A)),
                      ),
                      child: const Text(
                        'AKTIVNÍ',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF16A34A),
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ] else ...[
                    InkWell(
                      onTap: () async {
                        await _deviceConfig.setActiveNetwork(net.ssid);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Přepojuji zařízení na síť: ${net.ssid}'),
                              backgroundColor: const Color(0xFF0087CD),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xFF0087CD)),
                        ),
                        child: const Text(
                          'AKTIVOVAT',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0087CD),
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_sharp, size: 18, color: Color(0xFFDC2626)),
                    tooltip: 'Smazat síť',
                    onPressed: () async {
                      await _deviceConfig.removeNetwork(net.ssid);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Síť ${net.ssid} byla odstraněna.'),
                            backgroundColor: const Color(0xFF4B5563),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  // 2. Podsekce: Skenování reálných dostupných sítí
  Widget _buildScanNetworksSubSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'SKENOVÁNÍ DOSTUPNÝCH SÍTÍ',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            color: Color(0xFF374151),
          ),
        ),
        const SizedBox(height: 8),
        InkWell(
          onTap: _deviceConfig.isScanning ? null : _handleScanNetworks,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(
              color: _deviceConfig.isScanning ? const Color(0xFF9CA3AF) : const Color(0xFF0087CD),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_deviceConfig.isScanning) ...[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Vyhledávám reálné sítě v okolí...',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: Colors.white,
                    ),
                  ),
                ] else ...[
                  const Icon(Icons.radar_sharp, size: 16, color: Colors.white),
                  const SizedBox(width: 6),
                  const Text(
                    'VYHLEDAT SÍTĚ V OKOLÍ',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: Colors.white,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_scannedNetworks != null && _scannedNetworks!.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text(
            'Reálné Wi-Fi sítě v dosahu:',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF4B5563),
            ),
          ),
          const SizedBox(height: 6),
          for (final net in _scannedNetworks!) ...[
            InkWell(
              onTap: () {
                setState(() {
                  _selectedScannedNetwork = net;
                  _scannedPasswordController.clear();
                });
              },
              child: Container(
                margin: const EdgeInsets.only(bottom: 5),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: _selectedScannedNetwork?.ssid == net.ssid
                      ? const Color(0xFFE8F4FB)
                      : Colors.white,
                  border: Border.all(
                    color: _selectedScannedNetwork?.ssid == net.ssid
                        ? const Color(0xFF0087CD)
                        : const Color(0xFFD9D9D9),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      net.isSecure ? Icons.lock_outline_sharp : Icons.lock_open_sharp,
                      size: 15,
                      color: const Color(0xFF6B7280),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        net.ssid,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                          color: Color(0xFF111827),
                        ),
                      ),
                    ),
                    Text(
                      '${net.signalPercent} %',
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: Color(0xFF4B5563),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],

        // Formulář pro zadání hesla k vybrané reálné síti ze skenu
        if (_selectedScannedNetwork != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F7F7),
              border: Border.all(color: const Color(0xFF0087CD)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Heslo pro síť: ${_selectedScannedNetwork!.ssid}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
                const SizedBox(height: 8),
                _buildTextField(
                  controller: _scannedPasswordController,
                  label: 'Heslo k síti',
                  hint: 'zadejte heslo',
                  obscureText: _obscureScannedPassword,
                  onToggleObscure: () => setState(() => _obscureScannedPassword = !_obscureScannedPassword),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: _handleConnectScannedNetwork,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: const BoxDecoration(
                            color: Color(0xFF0087CD),
                          ),
                          child: const Text(
                            'PŘIPOJIT A ULOŽIT',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => setState(() => _selectedScannedNetwork = null),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xFFD9D9D9)),
                        ),
                        child: const Text(
                          'ZRUŠIT',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF4B5563),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // 3. Podsekce: Manuální zadání sítě
  Widget _buildManualNetworkSubSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'MANUÁLNÍ ZADÁNÍ NOVÉ SÍTĚ',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            color: Color(0xFF374151),
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Pro skryté sítě nebo přednastavení zařízení bez skenování',
          style: TextStyle(fontSize: 10.5, color: Color(0xFF6B7280)),
        ),
        const SizedBox(height: 8),
        _buildTextField(
          controller: _manualSsidController,
          label: 'Název sítě SSID',
          hint: 'zadejte SSID',
        ),
        const SizedBox(height: 10),
        _buildTextField(
          controller: _manualPasswordController,
          label: 'Heslo k síti',
          hint: 'zadejte heslo',
          obscureText: _obscureManualPassword,
          onToggleObscure: () => setState(() => _obscureManualPassword = !_obscureManualPassword),
        ),
        const SizedBox(height: 12),
        InkWell(
          onTap: _handleSaveManualNetwork,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: const BoxDecoration(
              color: Color(0xFF0087CD),
            ),
            child: const Text(
              'ULOŽIT A AKTIVOVAT SÍŤ',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAccordionHeader({
    required String title,
    required IconData icon,
    required bool isExpanded,
    required VoidCallback onToggle,
  }) {
    return InkWell(
      onTap: onToggle,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F7F7),
          border: Border(
            bottom: BorderSide(
              color: isExpanded ? const Color(0xFFD9D9D9) : Colors.transparent,
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: const Color(0xFF0087CD)),
            const SizedBox(width: 10),
            Text(
              title,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: Color(0xFF111827),
              ),
            ),
            const Spacer(),
            Icon(
              isExpanded ? Icons.keyboard_arrow_up_sharp : Icons.keyboard_arrow_down_sharp,
              color: const Color(0xFF4B5563),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    bool obscureText = false,
    VoidCallback? onToggleObscure,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Color(0xFF374151),
          ),
        ),
        const SizedBox(height: 4),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFFD9D9D9)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  obscureText: obscureText,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF111827),
                  ),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: InputBorder.none,
                  ),
                ),
              ),
              if (onToggleObscure != null) ...[
                IconButton(
                  icon: Icon(
                    obscureText ? Icons.visibility_off_sharp : Icons.visibility_sharp,
                    size: 18,
                    color: const Color(0xFF6B7280),
                  ),
                  onPressed: onToggleObscure,
                  splashRadius: 18,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
