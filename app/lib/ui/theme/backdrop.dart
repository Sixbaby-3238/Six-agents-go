// Clean, minimal gradient backdrop for Six-agents-go (stripped of video wallpaper / pet textures).

import 'package:flutter/material.dart';

import 'surfaces.dart';

/// Full-page minimal backdrop matching the active light/dark surface tokens.
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key, required this.child, this.glow = true});

  final Widget child;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [surfaces.backdropTop, surfaces.backdropBottom],
        ),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Soft feathered header/footer veil painted over scrolling content.
class BackdropVeil extends StatelessWidget {
  const BackdropVeil.top({
    super.key,
    required this.height,
    this.feather = 12,
    this.progressiveBlur = false,
    this.blurSigma = 0,
  }) : _top = true;

  const BackdropVeil.bottom({
    super.key,
    required this.height,
    this.feather = 12,
    this.progressiveBlur = false,
    this.blurSigma = 0,
  }) : _top = false;

  final double height;
  final double feather;
  final bool progressiveBlur;
  final double blurSigma;
  final bool _top;

  @override
  Widget build(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    final base = _top ? surfaces.backdropTop : surfaces.backdropBottom;
    final total = height + feather;
    final stop = total <= 0 ? 1.0 : (height / total).clamp(0.0, 1.0);
    return IgnorePointer(
      child: SizedBox(
        height: total,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: _top ? Alignment.topCenter : Alignment.bottomCenter,
              end: _top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: [base, base, base.withValues(alpha: 0)],
              stops: [0.0, stop, 1.0],
            ),
          ),
        ),
      ),
    );
  }
}
