import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/oraki_brand.dart';

// ─── Intro del estudio (Oraki Games) ───
// Misma intro que los otros juegos de Oraki (Grand Dojo, Sandora, Hexiege):
// el logo que dejó la pantalla de carga nativa brilla un momento y da paso a
// la app. Tocar la salta.
//
// Va en el `builder` de MaterialApp.router, por fuera de TabletFrame (cubre
// toda la pantalla también en iPad) y por fuera del router: mientras dura, el
// splash del juego todavía no se construyó, así que su animación y su sonido
// arrancan recién cuando la intro termina.

/// Ancho con que la pantalla nativa muestra el logo: lienzo de 768 px a 192 pt
/// con el logo de 520 px centrado. Así la intro arranca exactamente donde
/// termina la pantalla de carga y no se nota el cambio.
const _logoWidth = 130.0;

/// main() retiene el primer cuadro (la pantalla nativa sigue visible) hasta
/// que la intro tenga el logo decodificado. En tests no se llama y no se
/// retiene nada.
bool _firstFrameDeferred = false;

/// La intro sale una sola vez por arranque.
bool _shown = false;

void deferFirstFrameForBrandIntro() {
  _firstFrameDeferred = true;
  WidgetsBinding.instance.deferFirstFrame();
}

void _allowFirstFrame() {
  if (!_firstFrameDeferred) return;
  _firstFrameDeferred = false;
  WidgetsBinding.instance.allowFirstFrame();
}

/// Muestra la intro de Oraki y después [child], con un fundido.
class BrandIntroGate extends StatefulWidget {
  final Widget child;
  const BrandIntroGate({super.key, required this.child});

  @override
  State<BrandIntroGate> createState() => _BrandIntroGateState();
}

class _BrandIntroGateState extends State<BrandIntroGate> {
  bool _done = _shown;

  void _finish() {
    if (_done || !mounted) return;
    _shown = true;
    setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 900),
      switchInCurve: Curves.easeInOut,
      switchOutCurve: Curves.easeInOut,
      child: _done
          ? KeyedSubtree(key: const ValueKey('app'), child: widget.child)
          : BrandIntro(key: const ValueKey('intro'), onDone: _finish),
    );
  }
}

/// La animación del logo. Llama a [onDone] al terminar o al tocarla.
class BrandIntro extends StatefulWidget {
  final VoidCallback onDone;
  const BrandIntro({super.key, required this.onDone});

  @override
  State<BrandIntro> createState() => _BrandIntroState();
}

class _BrandIntroState extends State<BrandIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1900));
  bool _left = false, _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // La animación arranca recién con el logo decodificado: si no, los
    // primeros cuadros salen sin logo y se ve "cargar dos veces".
    precacheImage(const AssetImage(OrakiBrand.logo), context).whenComplete(_go);
    Future<void>.delayed(const Duration(milliseconds: 700), _go);
  }

  void _go() {
    _allowFirstFrame();
    if (!mounted || _c.isAnimating || _c.isCompleted) return;
    _c.forward().whenComplete(_leave);
  }

  void _leave() {
    if (_left || !mounted) return;
    _left = true;
    _allowFirstFrame();
    widget.onDone();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Barra de estado clara sobre el fondo oscuro del estudio.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _leave,
        child: ColoredBox(
          color: OrakiBrand.background,
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final t = _c.value;
              // 0–0.12 quieto (igual a la pantalla nativa) · brillo y "GAMES" ·
              // se apaga al final.
              final glow =
                  Curves.easeOut.transform(((t - 0.12) / 0.4).clamp(0.0, 1.0));
              final games = Curves.easeOutCubic
                  .transform(((t - 0.25) / 0.3).clamp(0.0, 1.0));
              final out =
                  Curves.easeIn.transform(((t - 0.8) / 0.2).clamp(0.0, 1.0));
              final scale = 1 + 0.035 * glow - 0.02 * out;
              return Opacity(
                opacity: 1 - out,
                child: Center(
                  child: Transform.scale(
                    scale: scale,
                    child: SizedBox(
                      width: _logoWidth,
                      // "GAMES" va fuera del flujo para no mover el logo, que
                      // queda centrado como en la pantalla nativa.
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.topCenter,
                        children: [
                          Positioned.fill(
                              child:
                                  CustomPaint(painter: _GlowPainter(glow, t))),
                          Image.asset(
                            OrakiBrand.logo,
                            width: _logoWidth,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.high,
                          ),
                          Positioned(
                            left: -60,
                            right: -60,
                            bottom: -26 - 6 * (1 - games),
                            child: Opacity(
                              opacity: games,
                              // Marca del estudio: no se traduce.
                              child: const Text('GAMES',
                                  textAlign: TextAlign.center,
                                  style: OrakiBrand.gamesStyle),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Halo cálido detrás del logo y destello de la estrella dorada.
class _GlowPainter extends CustomPainter {
  final double glow, t;
  _GlowPainter(this.glow, this.t);

  // Centro de la estrella dentro del logo (medido sobre la imagen).
  static const _star = Offset(0.712, 0.119);

  @override
  void paint(Canvas canvas, Size size) {
    if (glow <= 0) return;
    final c = Offset(size.width / 2, size.height * 0.38);
    canvas.drawCircle(
      c,
      size.width * 0.9,
      Paint()
        ..shader = RadialGradient(
          colors: [
            OrakiBrand.glow.withValues(alpha: 0.16 * glow),
            OrakiBrand.glow.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: size.width * 0.9)),
    );
    // La estrella titila una vez: cruz de luz que crece y se apaga.
    final s = Offset(_star.dx * size.width, _star.dy * size.height);
    final k = sin(((t - 0.18) / 0.45).clamp(0.0, 1.0) * pi);
    if (k <= 0) return;
    final p = Paint()
      ..color = OrakiBrand.star.withValues(alpha: 0.85 * k)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
    final len = size.width * 0.22 * k;
    canvas.drawRect(Rect.fromCenter(center: s, width: len * 2, height: 1.6), p);
    canvas.drawRect(Rect.fromCenter(center: s, width: 1.6, height: len * 2), p);
    canvas.drawCircle(
      s,
      6 * k,
      Paint()
        ..color = OrakiBrand.star.withValues(alpha: 0.5 * k)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.glow != glow || old.t != t;
}
