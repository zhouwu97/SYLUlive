import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';
import '../../widgets/app_art_icon.dart';
import 'dorm_platform.dart';

class DeviceArt extends StatelessWidget {
  const DeviceArt(
      {super.key, this.running = false, this.device = DormDevice.washer});
  final bool running;
  final DormDevice device;

  @override
  Widget build(BuildContext context) {
    if (running && !AppMotion.reducedMotion(context)) {
      return const _MovingWater();
    }
    return Image.asset(
        switch (device) {
          DormDevice.washer => AppArt.laundry.asset,
          DormDevice.dryer => 'assets/icons/entry/dryer.webp',
          DormDevice.water => 'assets/icons/entry/water.webp',
        },
        excludeFromSemantics: true,
        filterQuality: FilterQuality.medium);
  }
}

class _MovingWater extends StatefulWidget {
  const _MovingWater();
  @override
  State<_MovingWater> createState() => _MovingWaterState();
}

class _MovingWaterState extends State<_MovingWater>
    with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400))
    ..repeat(reverse: true);
  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
          child: Stack(fit: StackFit.expand, children: [
        Image.asset('assets/icons/entry/washer_drum.webp',
            excludeFromSemantics: true, filterQuality: FilterQuality.medium),
        AnimatedBuilder(
            animation: _wave,
            child: Image.asset('assets/icons/entry/washer_wave.webp',
                excludeFromSemantics: true,
                filterQuality: FilterQuality.medium),
            builder: (_, child) => Transform.rotate(
                key: const ValueKey('laundry-wave'),
                alignment: const Alignment(0, 14 / 84),
                angle: (Curves.easeInOut.transform(_wave.value) * 14 - 7) *
                    math.pi /
                    180,
                child: child)),
      ]));
}
