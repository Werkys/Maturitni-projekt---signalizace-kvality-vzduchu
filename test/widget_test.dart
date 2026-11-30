import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:air_monitor_app/main.dart';
import 'package:air_monitor_app/services/auth_service.dart';
import 'package:air_monitor_app/services/device_config_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AuthService.instance.init();
    await DeviceConfigService.instance.init();
    await AuthService.instance.logout();
    await DeviceConfigService.instance.setActiveNetwork('jancik');
  });

  testWidgets('App loads and renders title test', (WidgetTester tester) async {
    await tester.pumpWidget(const AirMonitorApp());
    expect(find.text('Sledování kvality ovzduší'), findsOneWidget);
    expect(find.text('Domov'), findsOneWidget);
    expect(find.text('Nastavení'), findsOneWidget);
  });

  testWidgets('Navigation to Nastavení shows login card when logged out', (WidgetTester tester) async {
    await tester.pumpWidget(const AirMonitorApp());
    await tester.tap(find.text('Nastavení'));
    await tester.pumpAndSettle();

    expect(find.text('Nastavení a konfigurace'), findsOneWidget);
    expect(find.text('PŘIHLÁŠENÍ SPRÁVCE'), findsOneWidget);
    expect(find.text('PŘÍSTUP UZAMČEN'), findsOneWidget);
  });

  testWidgets('Login with admin/admin unlocks account and config sections', (WidgetTester tester) async {
    await tester.pumpWidget(const AirMonitorApp());
    await tester.tap(find.text('Nastavení'));
    await tester.pumpAndSettle();

    // Vyplnění přihlašovacích údajů
    await tester.enterText(find.widgetWithText(TextField, 'např. admin'), 'admin');
    await tester.enterText(find.widgetWithText(TextField, 'zadejte heslo'), 'admin');
    await tester.tap(find.text('PŘIHLÁSIT SE'));
    await tester.pumpAndSettle();

    // Ověření odemčení sekcí
    expect(find.text('PŘIHLÁŠENÝ SPRÁVCE:'), findsOneWidget);
    expect(find.text('NASTAVENÍ ÚČTU'), findsOneWidget);
    expect(find.text('KONFIGURACE ZAŘÍZENÍ'), findsOneWidget);
    expect(find.text('ODHLÁSIT SE'), findsOneWidget);
    expect(find.text('ODPOJIT OD SÍTĚ'), findsOneWidget);
  });

  testWidgets('Disconnecting Wi-Fi updates state immediately', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1024, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(const AirMonitorApp());
    await tester.tap(find.text('Nastavení'));
    await tester.pumpAndSettle();

    // Přihlášení
    await tester.enterText(find.widgetWithText(TextField, 'např. admin'), 'admin');
    await tester.enterText(find.widgetWithText(TextField, 'zadejte heslo'), 'admin');
    await tester.tap(find.text('PŘIHLÁSIT SE'));
    await tester.pumpAndSettle();

    // Odpojení Wi-Fi
    final disconnectWifiBtn = find.text('ODPOJIT OD SÍTĚ');
    await tester.ensureVisible(disconnectWifiBtn);
    await tester.tap(disconnectWifiBtn);
    await tester.pumpAndSettle();

    // Ověření stavu po odpojení
    expect(find.text('Zařízení není připojeno k žádné Wi-Fi síti.'), findsOneWidget);
  });

  testWidgets('Account credentials persist and allow login with new credentials', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1024, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(const AirMonitorApp());
    await tester.tap(find.text('Nastavení'));
    await tester.pumpAndSettle();

    // Přihlášení výchozím účtem
    await tester.enterText(find.widgetWithText(TextField, 'např. admin'), 'admin');
    await tester.enterText(find.widgetWithText(TextField, 'zadejte heslo'), 'admin');
    await tester.tap(find.text('PŘIHLÁSIT SE'));
    await tester.pumpAndSettle();

    // Změna údajů účtu
    final saveBtn = find.text('ULOŽIT ZMĚNY');
    await tester.ensureVisible(saveBtn);
    await tester.enterText(find.widgetWithText(TextField, 'např. administrátor'), 'Štěpán Jančík');
    await tester.enterText(find.widgetWithText(TextField, 'např. admin'), 'stepan');
    await tester.enterText(find.widgetWithText(TextField, 'zadejte nové heslo'), 'noveheslo123');
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    // Odhlášení
    final logoutBtn = find.text('ODHLÁSIT SE');
    await tester.ensureVisible(logoutBtn);
    await tester.tap(logoutBtn);
    await tester.pumpAndSettle();

    // Pokus o přihlášení starým heslem musí selhat
    await tester.enterText(find.widgetWithText(TextField, 'např. admin'), 'admin');
    await tester.enterText(find.widgetWithText(TextField, 'zadejte heslo'), 'admin');
    await tester.tap(find.text('PŘIHLÁSIT SE'));
    await tester.pumpAndSettle();
    expect(find.text('PŘIHLÁŠENÝ SPRÁVCE:'), findsNothing);

    // Přihlášení novými údaji musí uspět
    await tester.enterText(find.widgetWithText(TextField, 'např. admin'), 'stepan');
    await tester.enterText(find.widgetWithText(TextField, 'zadejte heslo'), 'noveheslo123');
    await tester.tap(find.text('PŘIHLÁSIT SE'));
    await tester.pumpAndSettle();

    expect(find.text('PŘIHLÁŠENÝ SPRÁVCE:'), findsOneWidget);
    expect(find.text('Štěpán Jančík'), findsNWidgets(2));
  });
}
