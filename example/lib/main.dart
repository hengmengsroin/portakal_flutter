import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'src/pages/example_gallery_page.dart';
import 'src/pages/hardware_validation_page.dart';
import 'src/transport/hardware_printer_transport.dart';

void main() {
  runApp(const PortakalApp());
}

/// Main Portakal Example Application featuring the 20-use-case gallery.
class PortakalApp extends StatelessWidget {
  final HardwarePrinterTransport? transport;

  const PortakalApp({super.key, this.transport});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Portakal Print Lab',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepOrange,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: ExampleGalleryPage(transport: transport),
    );
  }
}

/// Dedicated test bench entry widget for physical printer validation.
class PortakalHardwareApp extends StatefulWidget {
  final HardwarePrinterTransport? transport;
  final String targetDeviceName;

  const PortakalHardwareApp({
    super.key,
    this.transport,
    this.targetDeviceName = 'Printer0001-328F',
  });

  @override
  State<PortakalHardwareApp> createState() => _PortakalHardwareAppState();
}

class _PortakalHardwareAppState extends State<PortakalHardwareApp> {
  HardwarePrinterTransport? _ownedTransport;

  @override
  void dispose() {
    _ownedTransport?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Portakal Hardware Validation',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepOrange,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: kIsWeb && widget.transport == null
          ? const Scaffold(
              body: Center(
                child: Text('Physical printer bench requires a native device.'),
              ),
            )
          : HardwareValidationPage(
              transport:
                  widget.transport ??
                  (_ownedTransport ??= FlutterThermalPrinterTransport()),
              targetDeviceName: widget.targetDeviceName,
            ),
    );
  }
}
