import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart'
    as sdk;
import 'package:latlong2/latlong.dart';

import 'comparison.dart';
import 'motion.dart';
import 'trips.dart';

class GuidanceDevice {
  static const _channel = MethodChannel('lk.maga.maga/guidance');
  static Future<void> _call(String method, [Object? value]) async {
    try {
      await _channel.invokeMethod<void>(method, value);
    } on PlatformException {
      // A missing speech engine must not interrupt visual directions.
    } on MissingPluginException {
      // No Android activity in widget tests.
    }
  }

  static Future<void> awake(bool enabled) => _call('awake', enabled);
  static Future<void> say(String text) => _call('say', text);
  static Future<void> silence() => _call('silence');
}

String eta(double seconds) {
  final arrival = DateTime.now().add(Duration(seconds: seconds.round()));
  return '${arrival.hour.toString().padLeft(2, '0')}:${arrival.minute.toString().padLeft(2, '0')}';
}

Future<bool> acceptNavigationTerms() async {
  if (await sdk.GoogleMapsNavigator.areTermsAccepted()) return true;
  return sdk.GoogleMapsNavigator.showTermsAndConditionsDialog(
    'Navigation',
    'Maga Maps',
  );
}

/// Do not silently substitute the default route if a token is rejected.
Future<sdk.NavigationRouteStatus> resolveSelection(
  Drive route,
  Place end,
  TravelMode travel,
  Preference category, {
  Future<sdk.NavigationRouteStatus> Function(sdk.DestinationsWithToken)
      sendToken =
      sdk.GoogleMapsNavigator.setDestinationsWithToken,
  Future<sdk.NavigationRouteStatus> Function(sdk.Destinations) sendDestination =
      sdk.GoogleMapsNavigator.setDestinations,
}) {
  final bike = travel == TravelMode.motorcycle;
  final mode = bike
      ? sdk.NavigationTravelMode.twoWheeler
      : sdk.NavigationTravelMode.driving;
  if (route.routeToken != null) {
    return sendToken(
      sdk.DestinationsWithToken(
        routeToken: route.routeToken!,
        travelMode: mode,
      ),
    );
  }
  return sendDestination(
    sdk.Destinations(
      waypoints: [
        sdk.NavigationWaypoint.withLatLngTarget(
          title: end.name,
          target: sdk.LatLng(
            latitude: end.point.latitude,
            longitude: end.point.longitude,
          ),
        ),
      ],
      displayOptions: sdk.NavigationDisplayOptions(
        showDestinationMarkers: true,
      ),
      routingOptions: sdk.RoutingOptions(
        travelMode: mode,
        avoidHighways: bike,
        avoidTolls: bike,
        locationTimeoutMs: 15000,
        alternateRoutesStrategy: sdk.NavigationAlternateRoutesStrategy.none,
        routingStrategy: category == Preference.short
            ? sdk.NavigationRoutingStrategy.shorter
            : sdk.NavigationRoutingStrategy.defaultBest,
      ),
    ),
  );
}

class SdkGuidance extends StatefulWidget {
  const SdkGuidance({
    super.key,
    required this.route,
    required this.category,
    required this.travel,
    required this.end,
    required this.voice,
  });
  final Drive route;
  final Preference category;
  final TravelMode travel;
  final Place end;
  final bool voice;
  @override
  State<SdkGuidance> createState() => _SdkGuidanceState();
}

class _SdkGuidanceState extends State<SdkGuidance> with WidgetsBindingObserver {
  sdk.GoogleNavigationViewController? view;
  final listeners = <StreamSubscription<dynamic>>[];
  bool initialized = false, active = false, closed = false, rerouting = false;
  late bool voice = widget.voice;
  String? error;
  double? seconds, metres;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      finish('Navigation ended while the app was in the background.');
    } else if (active) {
      GuidanceDevice.awake(state == AppLifecycleState.resumed);
    }
  }

  Future<void> initialize() async {
    try {
      await sdk.GoogleMapsNavigator.initializeNavigationSession(
        taskRemovedBehavior: sdk.TaskRemovedBehavior.quitService,
      );
      if (closed || !mounted) {
        await sdk.GoogleMapsNavigator.cleanup();
        return;
      }
      setState(() => initialized = true);
    } catch (_) {
      fail(
        'Navigation could not start. Check Google Play services, location access and the Navigation SDK key.',
      );
    }
  }

  Future<void> audio() => sdk.GoogleMapsNavigator.setAudioGuidance(
    sdk.NavigationAudioGuidanceSettings(
      guidanceType: voice
          ? sdk.NavigationAudioGuidanceType.alertsAndGuidance
          : sdk.NavigationAudioGuidanceType.silent,
    ),
  );

  Future<void> start(sdk.GoogleNavigationViewController controller) async {
    if (closed || view != null) return;
    view = controller;
    try {
      final status = await resolveSelection(
        widget.route,
        widget.end,
        widget.travel,
        widget.category,
      ).timeout(const Duration(seconds: 30));
      if (closed) return;
      if (status != sdk.NavigationRouteStatus.statusOk) {
        fail(
          'Selected route unavailable (${status.name}). Refresh routes before starting.',
        );
        return;
      }
      final segment = await sdk.GoogleMapsNavigator.getCurrentRouteSegment();
      if (closed) return;
      final path = [
        for (final p in segment?.latLngs ?? <sdk.LatLng?>[])
          if (p != null) LatLng(p.latitude, p.longitude),
      ];
      if (!matchesPlannedPath(widget.route.path, path)) {
        fail(
          'Google could not confirm the selected road. Refresh routes from your location.',
        );
        return;
      }
      await controller.setNavigationUIEnabled(true);
      if (closed) return;
      await controller.setRecenterButtonEnabled(true);
      try {
        await controller.setSpeedometerEnabled(true);
      } on PlatformException {
        // Speed display is optional on unsupported SDK versions.
      }
      await audio();
      if (closed) return;
      listeners.add(
        sdk.GoogleMapsNavigator.setOnArrivalListener(
          (_) => finish('Arrived at the end of your route.'),
        ),
      );
      listeners.add(
        sdk.GoogleMapsNavigator.setOnReroutingListener(() {
          if (!closed) setState(() => rerouting = true);
        }),
      );
      listeners.add(
        sdk.GoogleMapsNavigator.setOnRouteChangedListener(() {
          if (!closed) setState(() => rerouting = false);
        }),
      );
      listeners.add(
        sdk.GoogleMapsNavigator.setOnRemainingTimeOrDistanceChangedListener((
          event,
        ) {
          if (!closed) {
            setState(() {
              seconds = event.remainingTime;
              metres = event.remainingDistance;
            });
          }
        }),
      );
      await sdk.GoogleMapsNavigator.startGuidance();
      if (closed) return;
      setState(() => active = true);
      GuidanceDevice.awake(true);
      await controller.followMyLocation(sdk.CameraPerspective.tilted);
    } catch (_) {
      fail(
        'Could not verify or start the selected route. Recalculate from your current location.',
      );
    }
  }

  void fail(String message) {
    if (!mounted || closed) return;
    setState(() => error = message);
    closeSession();
  }

  Future<void> closeSession() async {
    if (closed) return;
    closed = true;
    GuidanceDevice.awake(false);
    for (final listener in listeners) {
      unawaited(listener.cancel());
    }
    if (initialized) {
      try {
        await sdk.GoogleMapsNavigator.cleanup();
      } catch (_) {
        try {
          await sdk.GoogleMapsNavigator.stopGuidance();
        } catch (_) {}
      }
    }
  }

  Future<void> finish([String? message]) async {
    if (closed && error == null) return;
    await closeSession();
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, message);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    closeSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) finish();
    },
    child: Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(26),
                        child: Text(error!, textAlign: TextAlign.center),
                      ),
                    )
                  : !initialized
                  ? const Center(child: CircularProgressIndicator())
                  : sdk.GoogleMapsNavigationView(
                      onViewCreated: start,
                      initialZoomControlsEnabled: false,
                      initialCameraPosition: sdk.CameraPosition(
                        target: sdk.LatLng(
                          latitude: widget.route.path.first.latitude,
                          longitude: widget.route.path.first.longitude,
                        ),
                        zoom: 16,
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.category.label,
                          style: TextStyle(
                            color: widget.category.color,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (error == null)
                          Text(
                            !active
                                ? 'Checking route…'
                                : rerouting
                                ? 'Rerouting…'
                                : seconds == null
                                ? 'Guidance active'
                                : '${(metres! / 1000).toStringAsFixed(1)} km · ETA ${eta(seconds!)}',
                          ),
                      ],
                    ),
                  ),
                  if (active && !closed) ...[
                    IconButton(
                      tooltip: voice ? 'Mute' : 'Unmute',
                      icon: Icon(voice ? Icons.volume_up : Icons.volume_off),
                      onPressed: () async {
                        setState(() => voice = !voice);
                        await audio();
                      },
                    ),
                    IconButton(
                      tooltip: 'Re-center',
                      icon: const Icon(Icons.my_location),
                      onPressed: () =>
                          view?.followMyLocation(sdk.CameraPerspective.tilted),
                    ),
                  ],
                  FilledButton(
                    onPressed: () => finish(),
                    child: Text(active ? 'End' : 'Back'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
