import 'package:flutter/material.dart';

import 'trip_record.dart';

class TripSummary extends StatelessWidget {
  const TripSummary(
    this.trip,
    this.finished,
    this.destination, {
    this.park,
    this.parkingHint,
    this.replace = false,
    this.fuel,
    this.cost,
    this.savings,
    this.animate = true,
    super.key,
  });
  final VoidCallback? park;
  final String? parkingHint;
  final bool replace, animate;
  final double? fuel, cost, savings;
  final TripRecord trip;
  final DateTime finished;
  final String destination;

  @override
  Widget build(BuildContext context) {
    final elapsed = trip.elapsed(finished);
    final missing = elapsed - trip.stopped - trip.moving;
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (animate)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 540),
                curve: Curves.easeOutBack,
                builder: (_, v, child) =>
                    Transform.scale(scale: v, child: child),
                child: const Icon(
                  Icons.check_circle_rounded,
                  size: 46,
                  color: Color(0xff099771),
                ),
              ),
            Text(
              'Trip summary',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(destination, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Distance travelled',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                  Text(
                    '${(trip.metres / 1000).toStringAsFixed(2)} km',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            if (cost != null && fuel != null)
              Text(
                'Estimated ${fuel!.toStringAsFixed(2)} L  ·  LKR ${cost!.round()}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            if ((savings ?? 0) >= 1)
              Text('Planned saving vs fastest · LKR ${savings!.round()}'),
            if (park != null) ...[
              const SizedBox(height: 14),
              Text(
                'Save your parking location?',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (parkingHint != null) Text(parkingHint!),
              FilledButton.icon(
                onPressed: park,
                icon: const Icon(Icons.local_parking),
                label: Text(
                  replace ? "Replace saved location" : "Save location",
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Not now'),
              ),
            ],
            for (final item in [
              (Icons.schedule, 'Total time', elapsed),
              (Icons.route_outlined, 'Moving time', trip.moving),
              (Icons.pause_circle_outline, 'Stopped time', trip.stopped),
              if (missing.inSeconds > 0)
                (Icons.gps_off, 'Untracked time', missing),
            ])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(item.$1),
                title: Text(item.$2),
                trailing: Text(
                  tripTime(item.$3),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const Text(
              'Distance and stops are estimated from GPS while navigation is open.',
            ),
            const SizedBox(height: 16),
            if (park == null)
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
          ],
        ),
      ),
    );
  }
}

class TripProgress extends StatelessWidget {
  const TripProgress(this.done, this.planned, {super.key});
  final double done, planned;
  @override
  Widget build(BuildContext context) {
    final total = planned < done ? done : planned;
    final fraction = total > 0 ? (done / total).clamp(0.0, 1.0) : 0.0;
    final colors = Theme.of(context).colorScheme;
    final precision = total < 1000 ? 2 : 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                '${(done / 1000).toStringAsFixed(precision)} / ${(total / 1000).toStringAsFixed(precision)} km',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              '${(fraction * 100).floor()}%',
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        TweenAnimationBuilder<double>(
          duration: const Duration(milliseconds: 650),
          curve: Curves.easeOutCubic,
          tween: Tween(begin: 0.0, end: fraction),
          builder: (_, value, _) => SizedBox(
            height: 16,
            child: Stack(
              alignment: Alignment.center,
              children: [
                LinearProgressIndicator(
                  semanticsLabel: 'Trip progress',
                  value: value,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(8),
                  color: colors.primary,
                  backgroundColor: colors.surfaceContainerHighest,
                ),
                Align(
                  alignment: Alignment(value * 2 - 1, 0),
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.primary,
                      border: Border.all(color: colors.surface, width: 2),
                      boxShadow: const [
                        BoxShadow(color: Colors.black26, blurRadius: 4),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
