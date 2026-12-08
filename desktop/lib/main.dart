import 'package:flutter/material.dart';

import 'icons/icon_search.dart';
import 'services/app_state.dart';
import 'services/engine.dart';
import 'services/shell.dart';
import 'setup/setup.dart';
import 'ui/home_page.dart';
import 'ui/wizard_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final engine = Engine();
  final state = AppState(engine);
  await state.load();
  final shell = Shell(onQuit: engine.stop);
  await shell.init();
  runApp(DesktopApp(state: state, shell: shell, icons: IconIndex.load()));
}

class DesktopApp extends StatelessWidget {
  const DesktopApp({super.key, required this.state, required this.shell, required this.icons});

  final AppState state;
  final Shell shell;
  final Future<IconIndex> icons;

  // Interface colors are limited to black, white and grays, as on the tablet.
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
      home: _Start(state: state, shell: shell, icons: icons),
    );
  }
}

/// Opens the setup wizard first while a required step is missing; the engine starts once setup
/// is finished or skipped.
class _Start extends StatefulWidget {
  const _Start({required this.state, required this.shell, required this.icons});

  final AppState state;
  final Shell shell;
  final Future<IconIndex> icons;

  @override
  State<_Start> createState() => _StartState();
}

class _StartState extends State<_Start> {
  bool? _needsSetup;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    var needed = false;
    for (final step in setupSteps()) {
      if (!step.optional && (await step.check()).state == SetupState.needed) needed = true;
    }
    if (!needed) widget.state.engine.start();
    setState(() => _needsSetup = needed);
  }

  @override
  Widget build(BuildContext context) {
    final home = HomePage(state: widget.state, shell: widget.shell, icons: widget.icons);
    return switch (_needsSetup) {
      null => const Scaffold(),
      false => home,
      true => WizardPage(
          onDone: () {
            widget.state.engine.start();
            setState(() => _needsSetup = false);
          },
        ),
    };
  }
}
