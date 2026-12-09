import 'package:flutter/material.dart';

/// The licence mark over exported audio previews and shared screens (drawn on a 1920×1080 canvas).
///  - 'trial': a small, quiet mark in the corner during the free trial.
///  - 'expired': a large mark across the screen after the trial, until a licence is activated.
class LicenseWatermark extends StatelessWidget {
  const LicenseWatermark({super.key, required this.kind});

  final String kind;

  @override
  Widget build(BuildContext context) {
    if (kind.isEmpty) return const SizedBox.shrink();
    if (kind == 'trial') {
      return IgnorePointer(
        child: Align(
          alignment: Alignment.bottomRight,
          child: Container(
            margin: const EdgeInsets.all(28),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(14)),
            child: Text('QsoundsXpro · Trial',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 26, fontWeight: FontWeight.w500, letterSpacing: 1, decoration: TextDecoration.none)),
          ),
        ),
      );
    }
    return IgnorePointer(
      child: Stack(fit: StackFit.expand, children: [
        Center(
          child: Transform.rotate(
            angle: -0.28,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('QsoundsXpro',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.22), fontSize: 170, fontWeight: FontWeight.w800, decoration: TextDecoration.none)),
              Text('UNLICENSED COPY',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.22), fontSize: 90, fontWeight: FontWeight.w600, letterSpacing: 12, decoration: TextDecoration.none)),
            ]),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            margin: const EdgeInsets.only(bottom: 30),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(14)),
            child: const Text('The free trial has ended. Activate a licence to remove this mark.',
                style: TextStyle(color: Color(0xFFBDBDBD), fontSize: 30, fontWeight: FontWeight.w500, decoration: TextDecoration.none)),
          ),
        ),
      ]),
    );
  }
}
