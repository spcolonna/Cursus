import 'package:flutter/painting.dart';

// ─── Marca del estudio (Oraki Games) ───
// Colores y tipografía de la intro del estudio, iguales en todos los juegos de
// Oraki. No son parte de la identidad de Via Imperia: solo los usa
// `BrandIntroGate`.
abstract final class OrakiBrand {
  /// Fondo de la pantalla de carga nativa (`flutter_native_splash` en pubspec).
  static const background = Color(0xFF231E1A);

  /// Dorado de "GAMES".
  static const gold = Color(0xFFD9A84E);

  /// Halo cálido detrás del logo.
  static const glow = Color(0xFFE07A3A);

  /// Destello de la estrella.
  static const star = Color(0xFFFFE3A0);

  static const logo = 'assets/brand/oraki_logo_light_on_dark.webp';

  static const gamesStyle = TextStyle(
    fontFamily: 'ZenKakuGothic',
    fontWeight: FontWeight.w700,
    fontSize: 13,
    letterSpacing: 9,
    decoration: TextDecoration.none,
    color: gold,
  );
}
