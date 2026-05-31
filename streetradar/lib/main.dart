import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:streetradar/models/radar_data.dart';

import 'screens/home_screen.dart';
import 'screens/alerts_screen.dart';
import 'screens/radar_screen.dart';
import 'services/esp32_service.dart';
import 'services/alert_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => Esp32Service()),
        ChangeNotifierProxyProvider<Esp32Service, AlertController>(
          create: (_) => AlertController(),
          update: (_, esp32, controller) {
            controller ??= AlertController();
            controller.attachDevice(esp32);
            return controller;
          },
        ),
      ],
      child: const StreetRadarApp(),
    ),
  );
}

class StreetRadarApp extends StatelessWidget {
  const StreetRadarApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'StreetRadar',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.light(
          primary: Colors.blue.shade700,
          surface: Colors.grey.shade50,
          onSurface: Colors.grey.shade900,
        ),
        scaffoldBackgroundColor: Colors.grey.shade50,
        useMaterial3: true,
        fontFamily: 'sans-serif',
      ),
      home: const _Shell(),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell();

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _index = 0;

  static const _screens = [
    HomeScreen(),
    AlertsScreen(),
    RadarScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final alertCount = context.select<AlertController, int>(
      (s) => s.alerts.where((a) => a.severity == AlertSeverity.critical).length,
    );

    return Scaffold(
      body: IndexedStack(index: _index, children: _screens),
      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,
        indicatorColor: Colors.blue.shade100,
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: alertCount > 0,
              label: Text('$alertCount'),
              child: const Icon(Icons.notifications_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: alertCount > 0,
              label: Text('$alertCount'),
              child: const Icon(Icons.notifications),
            ),
            label: 'Alerts',
          ),
          const NavigationDestination(
            icon: Icon(Icons.radar_outlined),
            selectedIcon: Icon(Icons.radar),
            label: 'Radar',
          ),
        ],
      ),
    );
  }
}
