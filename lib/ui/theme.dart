import 'package:flutter/material.dart';

const Color presentColor = Color(0xFF4CAF7A);
const Color absentColor = Color(0xFFE5675F);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF5B7CFA),
    brightness: Brightness.dark,
  ).copyWith(
    surface: const Color(0xFF121316),
    surfaceContainerLowest: const Color(0xFF0E0F12),
    surfaceContainerLow: const Color(0xFF1A1B1F),
    surfaceContainer: const Color(0xFF1E1F24),
    surfaceContainerHigh: const Color(0xFF26272D),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
  );
}
