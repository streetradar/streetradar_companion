import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:streetradar/models/radar_data.dart';

import 'screens/home_screen.dart';
import 'screens/detection_screen.dart';
import 'screens/alerts_screen.dart';
import 'screens/radar_screen.dart';
import 'services/esp32_service.dart';
import 'services/yolo_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => Esp32Service()),
        ChangeNotifierProxyProvider<Esp32Service, YoloController>(
          create: (_) => YoloController(),
          update: (_, esp32, controller) {
            controller ??= YoloController();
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
        colorScheme: ColorScheme.dark(
          primary: Colors.blueAccent,
          surface: const Color(0xFF141B2D),
        ),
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
    RadarScreen(),
    DetectionScreen(),
    AlertsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    // Show alert badge on the Alerts tab
    final alertCount = context.select<YoloController, int>(
      (s) => s.alerts.where((a) => a.severity == AlertSeverity.critical).length,
    );

    return Scaffold(
      body: IndexedStack(index: _index, children: _screens),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF0A0F1E),
        indicatorColor: Colors.blueAccent.withValues(alpha: 0.25),
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          const NavigationDestination(
            icon: Icon(Icons.radar_outlined),
            selectedIcon: Icon(Icons.radar),
            label: 'Radar',
          ),
          const NavigationDestination(
            icon: Icon(Icons.videocam_outlined),
            selectedIcon: Icon(Icons.videocam),
            label: 'Detect',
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
        ],
      ),
    );
  }
}
