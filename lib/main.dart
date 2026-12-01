/// SmartBoard AI — entry point.
///
/// Loads [SettingsService] and [BoardStore] before runApp, then serves
/// [HomeScreen] with locale/theme driven by settings. RTL follows the
/// locale automatically via flutter_localizations.
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/localization/app_strings.dart';
import 'core/services/board_store.dart';
import 'core/services/settings_service.dart';
import 'core/theme/app_theme.dart';
import 'features/ai/register.dart';
import 'features/board/board_controller.dart';
import 'features/board/board_screen.dart';
import 'features/collaboration/register.dart';
import 'features/drawing/register.dart';
import 'features/export/register.dart';
import 'features/home/home_screen.dart';
import 'features/import/register.dart';
import 'features/media/register.dart';
import 'features/settings/settings_screen.dart';
import 'features/tools/register.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = SettingsService();
  await settings.load();
  // Feature registration (integration phase): each register function
  // adds its tools + strings to the registries. Order: drawing, tools,
  // import, export, ai, media, collaboration.
  registerDrawingTools();
  registerTools();
  registerImportTools();
  registerExportTools();
  registerAiTools();
  registerMediaTools();
  registerCollaborationTools();
  final store = BoardStore();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        Provider<BoardStore>.value(value: store),
        ChangeNotifierProvider<BoardController>(
          create: (_) => BoardController(store: store),
        ),
      ],
      child: const SmartBoardApp(),
    ),
  );
}

class SmartBoardApp extends StatelessWidget {
  const SmartBoardApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    return MaterialApp(
      title: AppStrings.t('appTitle', settings.locale),
      debugShowCheckedModeBanner: false,
      locale: Locale(settings.locale),
      supportedLocales: const [
        Locale('ar'),
        Locale('en'),
        Locale('fr'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: settings.themeMode,
      home: const HomeScreen(),
      routes: {
        '/settings': (_) => const SettingsScreen(),
      },
      onGenerateRoute: (routeSettings) {
        if (routeSettings.name == '/board') {
          final boardId = routeSettings.arguments as String?;
          if (boardId != null) {
            return MaterialPageRoute<void>(
              builder: (_) => BoardScreen(boardId: boardId),
            );
          }
        }
        return null;
      },
    );
  }
}
