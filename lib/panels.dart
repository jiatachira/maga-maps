import 'dart:async';

import 'catalog.dart';
import 'discover.dart';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:latlong2/latlong.dart';

import 'trips.dart';
import 'street_tiles.dart';
import 'comparison.dart';

import 'package:google_maps_flutter/google_maps_flutter.dart' as g;

const blue = Color(0xff1455df);
const ink = Color(0xff122340);
const green = Color(0xff007955);
const muted = Color(0xff596b84);
const pale = Color(0xffeff4fb);
const title = TextStyle(
  fontSize: 21,
  fontWeight: FontWeight.w800,
  letterSpacing: -.6,
);
const landmarks = [
  Place('Galle Face Green', LatLng(6.92496, 79.84446), 'Colombo'),
  Place('Fort Railway Station', LatLng(6.9333, 79.8500), 'Colombo'),
  Place('Independence Square', LatLng(6.9044, 79.8682), 'Colombo'),
  Place(
    'Bandaranaike International Airport',
    LatLng(7.1808, 79.8841),
    'Katunayake',
  ),
  campus,
];

enum Pick { gps, pin }

extension CategoryIcon on Nearby {
  IconData get icon => switch (this) {
    Nearby.fuel => Icons.local_gas_station,
    Nearby.food => Icons.restaurant,
    Nearby.groceries => Icons.shopping_cart_outlined,
    Nearby.pharmacy => Icons.local_pharmacy,
    Nearby.hospital => Icons.local_hospital,
    Nearby.atm => Icons.atm,
    Nearby.hotel => Icons.hotel,
    Nearby.cafe => Icons.local_cafe,
    Nearby.school => Icons.school,
    Nearby.bank => Icons.account_balance,
    Nearby.repair => Icons.car_repair,
    Nearby.toilets => Icons.wc,
    Nearby.parking => Icons.local_parking,
  };
}

class Categories extends StatelessWidget {
  const Categories({super.key, required this.onTap, this.selected});
  final ValueChanged<Nearby> onTap;
  final Nearby? selected;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final c in Nearby.values)
          Padding(
            padding: const EdgeInsets.only(right: 7, bottom: 5),
            child: Material(
              color: selected == c
                  ? blue
                  : Theme.of(context).colorScheme.surface,
              elevation: 3,
              shadowColor: Colors.black26,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onTap(c),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        c.icon,
                        size: 18,
                        color: selected == c
                            ? Colors.white
                            : Theme.of(context).brightness == Brightness.dark
                            ? Theme.of(context).colorScheme.primary
                            : c == Nearby.fuel
                            ? green
                            : blue,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        c.label,
                        style: TextStyle(
                          color: selected == c ? Colors.white : null,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class Finder extends StatefulWidget {
  const Finder({
    super.key,
    required this.api,
    required this.centre,
    required this.saved,
    required this.origin,
    this.shortcut,
    this.recent = const [],
    this.query,
    this.savedOnly = false,
    this.catalog,
    this.details,
    this.readCurrent,
    this.storeCurrent,
    this.category,
    this.tiles = true,
  });
  final TripApi api;
  final LatLng centre;
  final List<Place> saved;
  final String? query, shortcut;
  final List<Place> recent;
  final bool origin, savedOnly, tiles;
  final PlaceCatalog? catalog;
  final Future<bool?> Function(BuildContext, Place)? details;
  final Future<(LatLng, double)> Function()? readCurrent;
  final Future<void> Function(Place)? storeCurrent;
  final Nearby? category;
  @override
  State<Finder> createState() => _FinderState();
}

class _FinderState extends State<Finder> {
  final text = TextEditingController();
  final scroll = ScrollController();
  List<Place>? results;
  Nearby? category;
  String? message;
  bool waiting = false, sriLanka = true;
  int request = 0;
  Timer? debounce;
  void suggest() {
    reset();
    final q = text.text.trim();
    if (q.length < 2) return;
    final id = request;
    debounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted || id != request) return;
      final nearby = categoryQuery(q);
      final phrase = searchPhrase(q);
      final matches = <Place>[
        ...knownPlaces(q),
        ...widget.saved.where(
          (p) => p.name.toLowerCase().startsWith(q.toLowerCase()),
        ),
        ...widget.recent.where(
          (p) => p.name.toLowerCase().startsWith(q.toLowerCase()),
        ),
      ];
      if (sriLanka && widget.catalog != null) {
        final places = await widget.catalog!.lookup(
          nearby == null ? phrase : nearby.tag.split(':').last,
          widget.centre,
          radius: nearby == null ? 0 : 4000,
        );
        matches.addAll(
          places.where(
            (p) => nearby == null || p.kind == nearby.tag.split(':').last,
          ),
        );
      }
      if (!mounted || id != request) return;
      final list = combinePlaces(
        matches,
        [],
        query: phrase,
        centre: widget.centre,
      );
      setState(() {
        results = list.take(10).toList();
        message = list.isEmpty ? 'Tap Search for online results.' : null;
      });
    });
  }

  Future<void> saveHere() async {
    if (waiting) return;
    setState(() {
      waiting = true;
      message = null;
    });
    try {
      final (point, accuracy) = await widget.readCurrent!();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      for (final place in widget.saved) {
        if (place.point == point) {
          message = 'Already saved as ${place.name}';
          return;
        }
      }
      final detail =
          '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
      setState(() => waiting = false);
      var name = '';
      final label = await showDialog<String>(
        context: context,
        builder: (ctx) {
          void submit() => Navigator.pop(
            ctx,
            name.trim().isEmpty ? 'Saved location' : name.trim(),
          );
          return AlertDialog(
            scrollable: true,
            title: const Text('Save current location'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(detail),
                Text(
                  'GPS ±${accuracy.round()} m${accuracy > 15 ? " · Low accuracy" : ""}',
                ),
                const SizedBox(height: 16),
                TextField(
                  autofocus: true,
                  maxLength: 60,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Place name',
                    hintText: 'Saved location',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => name = v,
                  onSubmitted: (_) => submit(),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: submit,
                child: const Text('Save location'),
              ),
            ],
          );
        },
      );
      if (!mounted || label == null) return;
      await widget.storeCurrent!(Place(label, point, detail));
      message = 'Location saved';
    } on TripError catch (e) {
      message = e.message;
    } finally {
      if (mounted) setState(() => waiting = false);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.category != null) search(widget.category);
    if (widget.query != null) {
      text.text = widget.query!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) search();
      });
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> search([Nearby? nearby]) async {
    debounce?.cancel();
    final raw = text.text.trim();
    nearby ??= categoryQuery(raw);
    final query = sriLanka ? searchPhrase(raw) : raw;
    if (nearby == null && query.isEmpty) return;
    if (waiting && category == nearby) return;
    if (nearby != null) text.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    if (scroll.hasClients) scroll.jumpTo(0);
    final id = ++request;
    setState(() {
      category = nearby;
      waiting = true;
      results = nearby == null ? knownPlaces(query) : [];
      message = null;
    });
    List<Place> online = [], local = nearby == null ? knownPlaces(query) : [];
    bool unavailable = false;
    Future<void> remote() async {
      try {
        online = nearby == null
            ? await widget.api.search(query, widget.centre, sriLanka: sriLanka)
            : await widget.api.nearby(nearby, widget.centre);
      } catch (_) {
        unavailable = true;
      }
    }

    List<Place> pois = [];
    Future<void> businesses() async {
      if (widget.catalog == null || !sriLanka) return;
      pois = await widget.catalog!.lookup(
        nearby == null ? query : nearby.tag.split(':').last,
        widget.centre,
        radius: nearby == null ? 0 : 4000,
      );
      if (nearby != null) {
        pois = pois
            .where(
              (p) =>
                  p.kind == nearby!.tag.split(':').last &&
                  metresBetween(widget.centre, p.point) <= 4000,
            )
            .toList();
      }
    }

    Future<void> offline() async {
      if (nearby != null || !sriLanka || local.isNotEmpty) return;
      try {
        local = await localSearch(query, widget.centre);
        if (mounted && id == request && local.isNotEmpty) {
          setState(() => results = combinePlaces([], local));
        }
      } catch (_) {
        /* Online search remains available without the gazetteer. */
      }
    }

    await Future.wait([remote(), offline(), businesses()]);
    if (!mounted || id != request) return;
    setState(() {
      waiting = false;
      results = combinePlaces(
        [...pois.take(8), ...online, ...pois.skip(8)],
        local,
        query: nearby == null ? query : null,
        centre: widget.centre,
      );
      if (nearby != null) {
        results!.sort(
          (a, b) => metresBetween(
            widget.centre,
            a.point,
          ).compareTo(metresBetween(widget.centre, b.point)),
        );
      }
      results = results!.take(40).toList();
      if (unavailable) {
        message = results!.isEmpty
            ? 'Online search unavailable. Check your connection or choose on map.'
            : 'Online search unavailable. Showing offline Sri Lanka results.';
      } else if (results!.isEmpty) {
        message = nearby == null
            ? 'No matches. Try another spelling or choose on map.'
            : 'No matches within 4 km. Move the map and try again.';
      }
    });
  }

  void reset() {
    debounce?.cancel();
    request++;
    setState(() {
      final matches = knownPlaces(text.text);
      results = matches.isEmpty ? null : matches;
      message = null;
      waiting = false;
      category = null;
    });
  }

  void credits() => showDialog<void>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Place data'),
      children: [
        for (final item in [
          (
            '© OpenStreetMap contributors · Photon and Overpass',
            'https://www.openstreetmap.org/copyright',
          ),
          ('OSRM · Car directions', 'https://project-osrm.org/'),
          (
            'Valhalla · Motorcycle and car directions',
            'https://github.com/valhalla/valhalla',
          ),
          (
            'LNBTI · Maharagama campus address',
            'https://lnbti.lk/contact-details/',
          ),
          (
            'GeoNames · Sri Lanka extract, filtered and reformatted',
            'https://www.geonames.org/',
          ),
          (
            'GeoNames licence · CC BY 4.0',
            'https://creativecommons.org/licenses/by/4.0/',
          ),
        ])
          SimpleDialogOption(
            onPressed: () => launchUrl(Uri.parse(item.$2)),
            child: Text(
              item.$1,
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ),
      ],
    ),
  );

  Future<void> viewMap() async {
    final choice = await Navigator.push<Place>(
      context,
      MaterialPageRoute(
        builder: (_) => ResultMap(
          items: results!,
          centre: widget.centre,
          heading: category?.label ?? text.text.trim(),
          tiles: widget.tiles,
          google: widget.api.google,
          origin: widget.origin,
          icon: category?.icon ?? Icons.location_on,
        ),
      ),
    );
    if (mounted && choice != null) Navigator.pop(context, choice);
  }

  @override
  Widget build(BuildContext context) {
    void pick(Object item) => Navigator.pop(context, item);
    Widget group(
      String label,
      List<Place> items,
      IconData icon, {
      bool matches = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              if (matches)
                TextButton.icon(
                  onPressed: viewMap,
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Map'),
                ),
            ],
          ),
        ),
        for (final p in items)
          ListTile(
            leading: CircleAvatar(
              backgroundColor: pale,
              child: Icon(
                p.kind.isEmpty ? icon : symbolFor(p.kind).$1,
                color: blue,
                size: 21,
              ),
            ),
            title: Text(
              p.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              [
                if (matches)
                  distanceLabel(metresBetween(widget.centre, p.point)),
                if (p.detail.isNotEmpty) p.detail,
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: widget.details == null
                ? null
                : IconButton(
                    tooltip: 'Place details',
                    icon: const Icon(Icons.info_outline_rounded),
                    onPressed: () async {
                      final go = await widget.details!(context, p);
                      if (mounted && go == true) pick(p);
                    },
                  ),
            onTap: () => pick(p),
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.savedOnly
              ? 'Saved places'
              : widget.origin
              ? 'Choose start'
              : widget.shortcut == null
              ? 'Where to?'
              : 'Set ${widget.shortcut}',
          style: title,
        ),
        actions: [
          if (!widget.savedOnly)
            PopupMenuButton<bool>(
              tooltip: 'Search area',
              initialValue: sriLanka,
              onSelected: (value) {
                setState(() => sriLanka = value);
                reset();
                if (text.text.trim().isNotEmpty) search();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: true, child: Text('Sri Lanka')),
                PopupMenuItem(value: false, child: Text('Worldwide')),
              ],
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Text(
                      sriLanka ? 'Sri Lanka' : 'World',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const Icon(Icons.expand_more),
                  ],
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!widget.savedOnly)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: TextField(
                  controller: text,
                  autofocus: widget.category == null,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Place, shop or town',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (text.text.isNotEmpty || category != null)
                          IconButton(
                            tooltip: 'Clear',
                            onPressed: () {
                              text.clear();
                              reset();
                            },
                            icon: const Icon(Icons.close),
                          ),
                        IconButton.filled(
                          tooltip: 'Search',
                          onPressed: () => search(),
                          icon: const Icon(Icons.arrow_forward),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ),
                  ),
                  onChanged: (_) => suggest(),
                  onSubmitted: (_) => search(),
                ),
              ),
            if (waiting) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                controller: scroll,
                children: [
                  if (widget.savedOnly &&
                      widget.readCurrent != null &&
                      widget.storeCurrent != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: FilledButton.icon(
                        icon: const Icon(Icons.my_location_rounded),
                        onPressed: waiting ? null : saveHere,
                        label: const Text('Save current location'),
                      ),
                    ),
                  if (!widget.savedOnly) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 3, 8, 5),
                      child: Categories(selected: category, onTap: search),
                    ),
                    if (results == null && widget.origin)
                      ListTile(
                        leading: const Icon(Icons.my_location),
                        title: const Text('Use my location'),
                        onTap: () => pick(Pick.gps),
                      ),
                  ],
                  if (message != null)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(message!),
                    ),
                  if (results?.isNotEmpty == true)
                    group(
                      category == null
                          ? '${results!.length} matches · from map centre'
                          : '${results!.length} within 4 km of map centre',
                      results!,
                      category?.icon ?? Icons.place_outlined,
                      matches: true,
                    ),
                  if (!widget.savedOnly && widget.shortcut == null)
                    ListTile(
                      leading: const Icon(Icons.pin_drop_outlined),
                      title: const Text('Choose on map'),
                      onTap: () => pick(Pick.pin),
                    ),
                  if (results == null) ...[
                    if (!widget.savedOnly && widget.recent.isNotEmpty)
                      group('Recent', widget.recent, Icons.history),
                    if (widget.saved.isNotEmpty)
                      group(
                        'Saved places',
                        widget.saved,
                        Icons.bookmark_rounded,
                      ),
                    if (!widget.savedOnly)
                      group(
                        'Popular in Sri Lanka',
                        landmarks,
                        Icons.place_outlined,
                      ),
                    if (widget.savedOnly && widget.saved.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Text(
                          'Save where you are now or bookmark a destination to find it here.',
                        ),
                      ),
                  ],
                ],
              ),
            ),
            InkWell(
              onTap: credits,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                  '© OpenStreetMap contributors · GeoNames · Info',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ResultMap extends StatefulWidget {
  const ResultMap({
    super.key,
    required this.items,
    required this.centre,
    required this.heading,
    required this.tiles,
    required this.google,
    required this.origin,
    required this.icon,
  });
  final List<Place> items;
  final LatLng centre;
  final String heading;
  final bool tiles, origin, google;
  final IconData icon;
  @override
  State<ResultMap> createState() => _ResultMapState();
}

class _ResultMapState extends State<ResultMap> {
  final map = MapController();
  g.GoogleMapController? googleMap;
  void showAll() {
    if (widget.google) {
      googleMap?.moveCamera(
        googleFit(widget.items.map((p) => p.point).toList()),
      );
    } else {
      map.fitCamera(fit);
    }
  }

  int index = 0;
  late final bounds = LatLngBounds.fromPoints(
    widget.items.map((p) => p.point).toList(),
  );
  late final fit = CameraFit.bounds(
    bounds: bounds,
    padding: const EdgeInsets.all(42),
    maxZoom: 16,
  );
  late final provider = NetworkTileProvider(
    headers: {'User-Agent': TripApi.agent},
  );
  @override
  void dispose() {
    map.dispose();
    super.dispose();
  }

  void focus(int i) {
    setState(() => index = i);
    if (widget.google) {
      googleMap?.moveCamera(
        g.CameraUpdate.newLatLngZoom(googlePoint(widget.items[i].point), 16),
      );
    } else {
      map.move(widget.items[i].point, 16);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.items[index];
    final count = widget.items.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.heading,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: title,
        ),
        actions: [
          IconButton(
            tooltip: 'Show all places',
            onPressed: showAll,
            icon: const Icon(Icons.fit_screen),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  if (widget.google)
                    g.GoogleMap(
                      colorScheme:
                          Theme.of(context).brightness == Brightness.dark
                          ? g.MapColorScheme.dark
                          : g.MapColorScheme.light,
                      initialCameraPosition: g.CameraPosition(
                        target: googlePoint(p.point),
                        zoom: 16,
                      ),
                      onMapCreated: (controller) {
                        googleMap = controller;
                        showAll();
                      },
                      zoomControlsEnabled: false,
                      mapToolbarEnabled: false,
                      myLocationButtonEnabled: false,
                      markers: {
                        for (int i = 0; i < count; i++)
                          g.Marker(
                            markerId: g.MarkerId(i.toString()),
                            position: googlePoint(widget.items[i].point),
                            icon: g.BitmapDescriptor.defaultMarkerWithHue(
                              i == index
                                  ? g.BitmapDescriptor.hueAzure
                                  : g.BitmapDescriptor.hueRed,
                            ),
                            zIndexInt: i == index ? 1 : 0,
                            onTap: () => focus(i),
                            infoWindow: g.InfoWindow(
                              title: widget.items[i].name,
                            ),
                          ),
                      },
                    )
                  else
                    FlutterMap(
                      mapController: map,
                      options: MapOptions(
                        initialCenter: p.point,
                        initialZoom: 16,
                        initialCameraFit: count > 1 ? fit : null,
                        minZoom: 2,
                        maxZoom: 19,
                        interactionOptions: const InteractionOptions(
                          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                        ),
                      ),
                      children: [
                        if (widget.tiles)
                          TileLayer(
                            tileDisplay: const TileDisplay.instantaneous(),
                            tileBuilder: streetTile,
                            urlTemplate: TripApi.tiles,
                            maxNativeZoom: 19,
                            userAgentPackageName: 'lk.maga.maga',
                            tileProvider: provider,
                            panBuffer: 0,
                          ),
                        MarkerLayer(
                          markers: [
                            for (final i in [
                              for (int j = 0; j < count; j++)
                                if (j != index) j,
                              index,
                            ])
                              Marker(
                                point: widget.items[i].point,
                                width: 42,
                                height: 42,
                                child: GestureDetector(
                                  onTap: () => setState(() => index = i),
                                  behavior: HitTestBehavior.opaque,
                                  child: Tooltip(
                                    message: widget.items[i].name,
                                    child: Center(
                                      child: Container(
                                        width: i == index ? 39 : 29,
                                        height: i == index ? 39 : 29,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: i == index
                                              ? blue
                                              : Colors.white,
                                          border: Border.all(
                                            color: i == index
                                                ? Colors.white
                                                : blue,
                                            width: 2,
                                          ),
                                          boxShadow: const [
                                            BoxShadow(
                                              blurRadius: 5,
                                              color: Colors.black26,
                                            ),
                                          ],
                                        ),
                                        child: Center(
                                          child: Text(
                                            '${i + 1}',
                                            style: TextStyle(
                                              color: i == index
                                                  ? Colors.white
                                                  : blue,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  if (!widget.google)
                    const Positioned(
                      bottom: 4,
                      left: 5,
                      child: ColoredBox(
                        color: Colors.white,
                        child: Padding(
                          padding: EdgeInsets.all(3),
                          child: Text(
                            '© OpenStreetMap contributors · GeoNames',
                            style: TextStyle(fontSize: 11, color: ink),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .42,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          widget.icon,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${index + 1} of $count · ${distanceLabel(metresBetween(widget.centre, p.point))} from centre',
                          ),
                        ),
                        IconButton(
                          tooltip: 'Previous place',
                          onPressed: index > 0 ? () => focus(index - 1) : null,
                          icon: const Icon(Icons.chevron_left),
                        ),
                        IconButton(
                          tooltip: 'Next place',
                          onPressed: index + 1 < count
                              ? () => focus(index + 1)
                              : null,
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                    Text(
                      p.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: title,
                    ),
                    if (p.detail.isNotEmpty)
                      Text(
                        p.detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, p),
                      icon: const Icon(Icons.directions),
                      label: Text(
                        widget.origin ? 'Set as start' : 'Set destination',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class VehicleForm extends StatefulWidget {
  const VehicleForm(this.value, {super.key, this.bike = false});
  final bool bike;
  final Vehicle value;
  @override
  State<VehicleForm> createState() => _VehicleFormState();
}

class _VehicleFormState extends State<VehicleForm> {
  final key = GlobalKey<FormState>();
  late final values = [
    widget.value.kmpl,
    widget.value.idle,
    widget.value.price,
  ];
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Form(
        key: key,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.bike ? 'Bike fuel' : 'Car fuel', style: title),
            const SizedBox(height: 8),
            const Text(
              'Idle fuel covers traffic delays. Both vehicles share the fuel price. Defaults are examples.',
            ),
            for (int i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: TextFormField(
                  initialValue: values[i].toString(),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: [
                      'Vehicle mileage',
                      'Idle fuel rate',
                      'Fuel price',
                    ][i],
                    suffixText: ['km / L', 'L / hour', 'LKR / L'][i],
                  ),
                  validator: (v) {
                    final n = double.tryParse((v ?? '').replaceAll(',', '.'));
                    if (n == null ||
                        !n.isFinite ||
                        (i == 1 ? n < 0 : n <= 0) ||
                        n > (i == 2 ? 100000 : 500)) {
                      return i == 1
                          ? 'Enter zero or a positive rate'
                          : 'Enter a valid positive value';
                    }
                    values[i] = n;
                    return null;
                  },
                ),
              ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () {
                if (key.currentState!.validate()) {
                  Navigator.pop(
                    context,
                    Vehicle(kmpl: values[0], idle: values[1], price: values[2]),
                  );
                }
              },
              child: const Text('Save settings'),
            ),
          ],
        ),
      ),
    ),
  );
}

IconData turnIcon(LegStep step) {
  if (step.type == 'arrive') return Icons.flag_rounded;
  if (step.type == 'depart') return Icons.navigation_rounded;
  if (step.circleEntry) {
    return step.entersLeft ? Icons.roundabout_left : Icons.roundabout_right;
  }
  if (step.circleExit) {
    return step.entersLeft ? Icons.turn_slight_left : Icons.turn_slight_right;
  }
  if (step.modifier == 'uturn left') return Icons.u_turn_left;
  if (step.modifier == 'uturn') return Icons.u_turn_right;
  if (step.modifier.contains('left')) return Icons.turn_left;
  if (step.modifier.contains('right')) return Icons.turn_right;
  return Icons.straight;
}

class StepsPage extends StatelessWidget {
  const StepsPage(this.drive, {super.key});
  final Drive drive;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Directions', style: title)),
    body: SafeArea(
      child: ListView.separated(
        itemCount: drive.steps.length,
        separatorBuilder: (_, _) => const Divider(indent: 64),
        itemBuilder: (context, i) {
          final s = drive.steps[i];
          return ListTile(
            leading: Icon(
              turnIcon(s),
              color: Theme.of(context).colorScheme.primary,
            ),
            title: Text(s.instruction),
            subtitle: s.metres > 0
                ? Text('Follow for ${distanceLabel(s.metres)}')
                : null,
          );
        },
      ),
    ),
  );
}
