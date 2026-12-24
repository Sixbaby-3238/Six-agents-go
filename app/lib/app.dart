import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'l10n/l10n.dart';
import 'six/six_app.dart';
import 'state/appearance_state.dart';
import 'state/locale_state.dart';
import 'state/settings_state.dart';
import 'ui/theme/app_theme.dart';

class DshApp extends ConsumerWidget {
  const DshApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    final accent = ref.watch(accentProvider);
    final locale = ref.watch(appLanguageProvider).locale;

    return MaterialApp(
      title: 'Six-agents-go',
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppLocale.supported,
      localizationsDelegates: const [
        L10n.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      localeResolutionCallback: (deviceLocale, supported) {
        final resolved = locale ?? AppLocale.resolve(deviceLocale, supported.toList());
        AppLocale.use(resolved);
        return resolved;
      },
      themeMode: themeMode,
      theme: buildLightTheme(accent: accent, locale: locale),
      darkTheme: buildDarkTheme(accent: accent, locale: locale),
      home: const SixShellRoot(),
    );
  }
}
