import 'package:provider/provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:streetradar/main.dart';
import 'package:streetradar/services/esp32_service.dart';
import 'package:streetradar/services/yolo_controller.dart';

void main() {
  testWidgets('app exposes home, radar, detect, and alerts tabs', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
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
    await tester.pumpAndSettle();

    expect(find.text('StreetRadar'), findsOneWidget);
    expect(find.text('Home'), findsWidgets);
    expect(find.text('Radar'), findsWidgets);
    expect(find.text('Detect'), findsWidgets);
    expect(find.text('Alerts'), findsWidgets);
  });
}
