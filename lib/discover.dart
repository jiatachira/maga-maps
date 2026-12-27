import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import 'catalog.dart';
import 'trips.dart';

(IconData, Color) symbolFor(String kind) => switch (kind) {
  'restaurant' ||
  'fast_food' ||
  'food_court' ||
  'bakery' => (Icons.restaurant_rounded, const Color(0xffbf5408)),
  'cafe' ||
  'bar' ||
  'ice_cream' => (Icons.local_cafe_rounded, const Color(0xff995939)),
  'fuel' || 'charging_station' => (
    Icons.local_gas_station_rounded,
    const Color(0xff047963),
  ),
  'hospital' ||
  'clinic' ||
  'doctors' ||
  'dentist' => (Icons.local_hospital_rounded, const Color(0xffc43351)),
  'pharmacy' => (Icons.local_pharmacy_rounded, const Color(0xff008773)),
  'supermarket' ||
  'convenience' ||
  'mall' => (Icons.shopping_cart_rounded, const Color(0xff8141bc)),
  'atm' || 'bank' => (Icons.account_balance_rounded, const Color(0xff237e5a)),
  'school' ||
  'university' ||
  'college' => (Icons.school_rounded, const Color(0xff52628c)),
  'hotel' ||
  'guest_house' ||
  'hostel' => (Icons.hotel_rounded, const Color(0xff8642aa)),
  'parking' => (Icons.local_parking_rounded, const Color(0xff285dcd)),
  'bus_stop' ||
  'bus_station' => (Icons.directions_bus_rounded, const Color(0xff2865b0)),
  'train_station' => (Icons.train_rounded, const Color(0xff2865b0)),
  'fitness_centre' ||
  'gym' => (Icons.fitness_center_rounded, const Color(0xff8654ac)),
  'car_repair' ||
  'motorcycle_repair' => (Icons.car_repair_rounded, const Color(0xff516686)),
  'park' ||
  'attraction' ||
  'viewpoint' => (Icons.park_rounded, const Color(0xff278154)),
  _ => (Icons.place_rounded, const Color(0xff4567a5)),
};

class DiscoverLayer extends StatefulWidget {
  const DiscoverLayer(this.catalog, this.open, {super.key});
  final PlaceCatalog catalog;
  final ValueChanged<Place> open;
  @override
  State<DiscoverLayer> createState() => _DiscoverState();
}

class _DiscoverState extends State<DiscoverLayer> {
  Timer? timer;
  List<Place> items = [];
  int sequence = 0;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final camera = MapCamera.of(context);
    final id = ++sequence;
    timer?.cancel();
    if (camera.zoom < 14) return;
    timer = Timer(const Duration(milliseconds: 250), () async {
      final list = await widget.catalog.lookup(
        '',
        camera.center,
        radius: camera.zoom >= 17
            ? 400
            : camera.zoom >= 16
            ? 850
            : 2000,
      );
      if (mounted && sequence == id) setState(() => items = list);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    if (camera.zoom < 14) return const SizedBox.shrink();
    final used = <Offset>[];
    final markers = <Marker>[];
    final limit = camera.zoom >= 17
        ? 32
        : camera.zoom >= 16
        ? 20
        : 10;
    final gap = camera.zoom >= 17
        ? 48
        : camera.zoom >= 16
        ? 62
        : 82;
    final bounds = camera.visibleBounds;
    final sorted = items.where((p) => bounds.contains(p.point)).toList();
    if (camera.zoom < 16) {
      const major = {
        'fuel',
        'hospital',
        'train_station',
        'supermarket',
        'hotel',
        'bank',
        'university',
        'attraction',
      };
      sorted.sort(
        (a, b) => (major.contains(a.kind) ? 0 : 1).compareTo(
          major.contains(b.kind) ? 0 : 1,
        ),
      );
    }
    for (final place in sorted) {
      final at = camera.latLngToScreenOffset(place.point);
      if (used.any((e) => (e - at).distance < gap)) continue;
      used.add(at);
      final (icon, color) = symbolFor(place.kind);
      markers.add(
        Marker(
          point: place.point,
          width: 44,
          height: 44,
          child: Semantics(
            label: place.name,
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.open(place),
              child: Center(
                child: Container(
                  width: 27,
                  height: 27,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 4,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(icon, color: Colors.white, size: 16),
                ),
              ),
            ),
          ),
        ),
      );
      if (markers.length == limit) break;
    }
    return MarkerLayer(markers: markers);
  }
}

Future<bool?> showPlaceDetails(
  BuildContext context,
  Place p,
  LatLng centre, {
  required bool saved,
  required Future<void> Function(Place) store,
  required String action,
}) {
  final (icon, color) = symbolFor(p.kind);
  final distance = distanceLabel(metresBetween(centre, p.point));
  bool saving = false;
  String? error;
  return showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        Future<void> save() async {
          update(() {
            saving = true;
            error = null;
          });
          try {
            await store(p);
            if (ctx.mounted) update(() => saved = true);
          } catch (_) {
            if (ctx.mounted) update(() => error = 'Could not save this place.');
          } finally {
            if (ctx.mounted) update(() => saving = false);
          }
        }

        Future<void> share() async {
          final url =
              'https://www.openstreetmap.org/?mlat=${p.point.latitude}&mlon=${p.point.longitude}';
          try {
            await const MethodChannel('lk.maga.maga/assist')
                .invokeMethod('share', '${p.name}\n$url');
          } catch (_) {
            if (ctx.mounted) update(() => error = 'Sharing unavailable.');
          }
        }

        final phone = p.phone
            .split(';')
            .first
            .replaceAll(RegExp(r'[\s()-]'), '');
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: color,
                      foregroundColor: Colors.white,
                      child: Icon(icon),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        p.name,
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  [
                    if (p.kind.isNotEmpty) p.kind.replaceAll('_', ' '),
                    '$distance from map centre',
                  ].join(' · '),
                ),
                if (p.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(p.detail),
                  ),
                if (p.hours.isNotEmpty)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.schedule),
                    title: Text(p.hours),
                    subtitle: const Text('Listed hours'),
                  ),
                if (p.phone.isNotEmpty)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.phone_outlined),
                    title: Text(p.phone),
                    onTap: RegExp(r'^\+?[0-9]{6,15}$').hasMatch(phone)
                        ? () async {
                            try {
                              if (await launchUrl(
                                Uri(scheme: 'tel', path: phone),
                              )) {
                                return;
                              }
                            } catch (_) {}
                            if (ctx.mounted) {
                              update(() => error = 'Phone app unavailable.');
                            }
                          }
                        : null,
                  ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.directions),
                      label: Text(action),
                    ),
                    OutlinedButton.icon(
                      onPressed: saved || saving ? null : save,
                      icon: Icon(
                        saved ? Icons.bookmark : Icons.bookmark_outline,
                      ),
                      label: Text(saved ? 'Saved' : 'Save'),
                    ),
                    OutlinedButton.icon(
                      onPressed: share,
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('Share'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class AreaExplorer extends StatefulWidget {
  const AreaExplorer(this.catalog, this.centre, this.details, {super.key});
  final PlaceCatalog catalog;
  final LatLng centre;
  final Future<bool?> Function(BuildContext, Place) details;
  @override
  State<AreaExplorer> createState() => _AreaExplorerState();
}

class _AreaExplorerState extends State<AreaExplorer> {
  static const sections = <String, List<String>>{
    'All': [],
    'Food': ['restaurant', 'fast_food', 'food_court', 'bakery', 'ice_cream'],
    'Coffee': ['cafe'],
    'Attractions': [
      'attraction',
      'museum',
      'park',
      'viewpoint',
      'historic_site',
      'zoo',
      'gallery',
      'theme_park',
      'beach',
    ],
    'Hotels': ['hotel', 'guest_house', 'hostel', 'lodging', 'resort'],
    'Shopping': [
      'supermarket',
      'convenience',
      'mall',
      'shopping',
      'clothes',
      'electronics_store',
      'fashion_and_apparel_store',
      'retail',
    ],
    'Fuel': ['fuel', 'charging_station'],
    'Hospitals': ['hospital', 'clinic', 'doctors'],
    'Parking': ['parking'],
    'Banking': ['atm', 'bank'],
  };
  String category = 'All';
  int request = 0;
  List<Place>? entries;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final id = ++request;
    final places = await widget.catalog.lookup(
      sections[category]!.join('|'),
      widget.centre,
      radius: 4000,
    );
    if (mounted && request == id) {
      setState(
        () => entries = places
            .where((p) => metresBetween(widget.centre, p.point) <= 4000)
            .take(40)
            .toList(),
      );
    }
  }

  Future<void> view(Place p) async {
    final go = await widget.details(context, p);
    if (mounted && go == true) Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FractionallySizedBox(
      heightFactor: .8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              'Discover nearby',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Text('Within 4 km of the map centre'),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final label in sections.keys)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: category == label,
                      onSelected: (_) {
                        setState(() {
                          category = label;
                          entries = null;
                        });
                        load();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: entries == null
                ? const Center(child: CircularProgressIndicator())
                : entries!.isEmpty
                ? const Center(
                    child: Text(
                      'No matches. Move the map or try another category.',
                    ),
                  )
                : ListView.builder(
                    key: ValueKey(category),
                    itemCount: entries!.length,
                    itemBuilder: (ctx, i) {
                      final p = entries![i];
                      final (icon, color) = symbolFor(p.kind);
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: color.withValues(alpha: .13),
                          child: Icon(icon, color: color),
                        ),
                        title: Text(
                          p.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          p.detail.isEmpty
                              ? p.kind.replaceAll('_', ' ')
                              : p.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Text(
                          distanceLabel(metresBetween(widget.centre, p.point)),
                        ),
                        onTap: () => view(p),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}
