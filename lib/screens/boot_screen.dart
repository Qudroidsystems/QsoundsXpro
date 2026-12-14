import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../core/config.dart';
import '../services/boot.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'home_screen.dart';

/// The animated start: the logo rises in with a glow, sound bars dance, the steps tick by,
/// and "Developed by Qudroid Systems" — then it hands over to the home screen.
class BootScreen extends StatefulWidget {
  const BootScreen({super.key});

  @override
  State<BootScreen> createState() => _BootScreenState();
}

class _BootScreenState extends State<BootScreen> with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(vsync: this, duration: QsMotion.d(1400));
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
  bool _ready = Boot.done;

  @override
  void initState() {
    super.initState();
    if (_ready) return;
    _intro.forward();
    _run();
  }

  Future<void> _run() async {
    final shownFor = Future.delayed(QsMotion.d(1900)); // long enough to enjoy, short enough not to wait
    await Boot.start();
    await shownFor;
    if (mounted) setState(() => _ready = true);
  }

  @override
  void dispose() {
    _intro.dispose();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: QsMotion.d(700),
      switchInCurve: QsMotion.curve,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: child),
      ),
      child: !_ready ? _splash() : (Boot.fatal ? _failed() : const HomeScreen(key: ValueKey('home'))),
    );
  }

  /// A step that every screen needs failed: say what, instead of showing a broken window.
  Widget _failed() {
    final text = Boot.problems.isEmpty ? 'A part of the app did not start.' : Boot.problems.join('\n\n');
    return Scaffold(
      key: const ValueKey('failed'),
      backgroundColor: Qs.bg,
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 720),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(color: Qs.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: Qs.red)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.error_outline, color: Qs.red),
              const SizedBox(width: 10),
              Text('QsoundsXpro could not start', style: Qs.title),
            ]),
            const SizedBox(height: 12),
            Text('This is what went wrong. Copy it and send it to the developer:', style: Qs.small),
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(maxHeight: 360),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Qs.bg, borderRadius: BorderRadius.circular(8)),
              child: SingleChildScrollView(child: SelectableText(text, style: TextStyle(color: Qs.text, fontSize: 12, fontFamily: 'monospace'))),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () => Clipboard.setData(ClipboardData(text: text)),
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('Copy'),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _splash() {
    final logoIn = CurvedAnimation(parent: _intro, curve: const Interval(0, 0.55, curve: Curves.easeOutBack));
    final textIn = CurvedAnimation(parent: _intro, curve: const Interval(0.35, 0.8, curve: Curves.easeOutCubic));
    final byIn = CurvedAnimation(parent: _intro, curve: const Interval(0.6, 1, curve: Curves.easeOut));
    return Scaffold(
      key: const ValueKey('splash'),
      backgroundColor: Qs.bg,
      body: Stack(children: [
        // A slow glow behind the logo.
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _loop,
            builder: (context, _) => DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.15 + 0.05 * sin(_loop.value * 2 * pi)),
                  radius: 0.9,
                  colors: [Qs.purple.withValues(alpha: Qs.dark ? 0.28 : 0.16), Qs.bg],
                ),
              ),
            ),
          ),
        ),
        Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ScaleTransition(
              scale: logoIn,
              child: FadeTransition(
                opacity: logoIn,
                child: Container(
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(40), boxShadow: [BoxShadow(color: Qs.purple.withValues(alpha: 0.45), blurRadius: 60, spreadRadius: -6)]),
                  child: Image.asset('assets/logos/qsounds_icon.png', width: 140, height: 140),
                ),
              ),
            ),
            const SizedBox(height: 26),
            FadeTransition(
              opacity: textIn,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(textIn),
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: AppConfig.nameMain, style: TextStyle(color: Qs.text, fontSize: 38, fontWeight: FontWeight.w800, letterSpacing: 1)),
                  TextSpan(text: 'X', style: TextStyle(color: Qs.orange, fontSize: 38, fontWeight: FontWeight.w800)),
                  TextSpan(text: AppConfig.nameEnd, style: TextStyle(color: Qs.muted, fontSize: 38, fontWeight: FontWeight.w700)),
                ])),
              ),
            ),
            const SizedBox(height: 6),
            FadeTransition(opacity: textIn, child: Text('Practice like the band is in the room', style: TextStyle(color: Qs.muted, fontSize: 15))),
            const SizedBox(height: 34),
            // Dancing sound bars.
            SizedBox(
              height: 34,
              child: AnimatedBuilder(
                animation: _loop,
                builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 0; i < 9; i++)
                    Container(
                      width: 5,
                      height: 8 + 26 * (0.5 + 0.5 * sin(_loop.value * 2 * pi * 2 + i * 0.7)).abs(),
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        gradient: LinearGradient(colors: [Qs.purple, Qs.cyan], begin: Alignment.bottomCenter, end: Alignment.topCenter),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: 260,
              child: Obx(() => Column(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: Boot.progress.value),
                        duration: QsMotion.d(300),
                        builder: (context, v, _) => LinearProgressIndicator(value: v, minHeight: 4, backgroundColor: Qs.field, color: Qs.purple),
                      ),
                    ),
                    const SizedBox(height: 10),
                    AnimatedSwitcher(
                      duration: QsMotion.d(250),
                      child: Text(Boot.step.value, key: ValueKey(Boot.step.value), style: Qs.small),
                    ),
                  ])),
            ),
          ]),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 34,
          child: FadeTransition(
            opacity: byIn,
            child: Column(children: [
              Text('Developed by', style: TextStyle(color: Qs.faint, fontSize: 12, letterSpacing: 1.5)),
              const SizedBox(height: 4),
              Text('QUDROID SYSTEMS', style: TextStyle(color: Qs.text, fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: 3)),
              const SizedBox(height: 6),
              Text('v${AppConfig.version}', style: TextStyle(color: Qs.faint, fontSize: 11)),
            ]),
          ),
        ),
      ]),
    );
  }
}
