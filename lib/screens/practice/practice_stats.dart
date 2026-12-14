import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/player.dart';
import '../../core/cockpit.dart';
import '../../data/local_db.dart';
import '../../widgets/cockpit_widgets.dart';

/// Minutes practised on each of the last seven days. Kept on the device; works offline.
class PracticeStats extends StatelessWidget {
  const PracticeStats({super.key});

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    return Obx(() {
      final key = Player.to.kind.value; // reload when playback starts or stops
      return FutureBuilder<List<(DateTime, int)>>(
        key: ValueKey(key),
        future: LocalDb.instance.practiceByDay(),
        builder: (context, snap) {
          final days = snap.data ?? const <(DateTime, int)>[];
          final total = days.fold<int>(0, (a, d) => a + d.$2);
          final most = days.fold<int>(1, (a, d) => d.$2 > a ? d.$2 : a);
          return CPanel(
            title: 'This week',
            trailing: Text('${(total / 60).round()} min', style: TextStyle(color: c.muted)),
            child: SizedBox(
              height: 120,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final d in days)
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Text(d.$2 >= 60 ? '${(d.$2 / 60).round()}' : '', style: TextStyle(color: c.muted, fontSize: 11)),
                      const SizedBox(height: 4),
                      Container(
                        height: 4 + 72 * d.$2 / most,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: d.$2 > 0 ? c.brand : c.bezel,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(_days[d.$1.weekday - 1], style: TextStyle(color: c.muted, fontSize: 11)),
                    ]),
                  ),
              ]),
            ),
          );
        },
      );
    });
  }
}
