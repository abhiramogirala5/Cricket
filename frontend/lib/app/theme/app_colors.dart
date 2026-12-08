import 'package:flutter/material.dart';

/// The colours of the app: crisp stadium slate & royal indigo with selective pitch/signal accents.
abstract final class AppColors {
  /// Primary brand colours: broadcast navy & royal blue for navigation, actions, and focus.
  static const Color brandPrimary = Color(0xFF1D4ED8);
  static const Color brandDark = Color(0xFF0F172A);
  static const Color brandInk = Color(0xFF1E3A8A);
  static const Color brandTint = Color(0xFFE8F0FE);

  /// Cricket emerald: reserved for live match pills, boundaries, legal balls, and pitch turf.
  static const Color pitchGreen = Color(0xFF059669);
  static const Color pitchGreenDark = Color(0xFF065F46);

  /// Subtle mint tint reserved for positive cricket/legal highlights.
  static const Color grassTint = Color(0xFFECFDF5);

  /// The red of the ball: errors, wickets, destructive actions, and live recording state.
  static const Color ballRed = Color(0xFFDC2626);
  static const Color ballRedTint = Color(0xFFFEE2E2);

  /// Crease-line amber: warnings, wides/no-balls, and review highlights.
  static const Color creaseAmber = Color(0xFFD97706);
  static const Color creaseAmberTint = Color(0xFFFEF3C7);
  static const Color creaseAmberInk = Color(0xFF78350F);

  /// Sky blue: information and the simulation badge.
  static const Color skyBlue = Color(0xFF0284C7);
  static const Color skyBlueTint = Color(0xFFE0F2FE);
  static const Color skyBlueInk = Color(0xFF0C4A6E);

  /// Page background, card surfaces, slate ink, and hairline borders.
  static const Color background = Color(0xFFF4F6FA);
  static const Color surface = Colors.white;
  static const Color surfaceMuted = Color(0xFFF1F5F9);
  static const Color ink = Color(0xFF0F172A);
  static const Color inkMuted = Color(0xFF475569);
  static const Color outline = Color(0xFFE2E8F0);
}
