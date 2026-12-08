import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'services/settings.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Applies the stored panel config (pen, performance) before the surface opens.
  Settings.instance;
  runApp(const JustaboardApp());
}

class JustaboardApp extends StatelessWidget {
  const JustaboardApp({super.key});

  // Interface colors are limited to black, white and grays.
  static ThemeData theme(Brightness brightness) => ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.grey,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Justaboard',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: const HomeScreen(),
    );
  }
}
