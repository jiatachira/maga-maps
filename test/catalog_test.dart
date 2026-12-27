import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/catalog.dart';
import 'package:maga/discover.dart';
import 'package:maga/panels.dart' as ui;
import 'package:maga/trips.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class Pins extends PlaceCatalog {
  Pins() : super(MockClient((_) async => http.Response('', 503)));
  @override
  Future<List<Place>> lookup(String q, LatLng p, {double radius = 0}) async => [
    Place('Tea', p, '', 'cafe'),
    Place('Next', p, '', 'bank'),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const town = LatLng(6.9175, 79.863);
  testWidgets(
    'Explore pins respect zoom, suppress overlaps and respond to taps',
    (t) async {
      final map = MapController();
      final pins = Pins();
      addTearDown(() {
        pins.client.close();
        pins.dispose();
        map.dispose();
      });
      Place? selected;
      await t.pumpWidget(
        MaterialApp(
          home: FlutterMap(
            mapController: map,
            options: const MapOptions(initialCenter: town, initialZoom: 13),
            children: [DiscoverLayer(pins, (p) => selected = p)],
          ),
        ),
      );
      expect(find.byIcon(Icons.local_cafe_rounded), findsNothing);
      map.move(town, 16);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.account_balance_rounded), findsNothing);
      await t.tap(find.byIcon(Icons.local_cafe_rounded));
      await t.pumpAndSettle();
      expect(selected?.name, 'Tea');
      map.move(town, 13);
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.local_cafe_rounded), findsNothing);
    },
  );
  final Json meta = jsonDecode(File('assets/pois.json').readAsStringSync());
  final bytes = File('assets/pois.gz').readAsBytesSync();
  test('Sri Lanka data has POIs around Colombo and other towns and validates integrity', () {
    final index = decodeCatalog(bytes, meta);
    expect(index.length, greaterThan(10000));
    const colomboPin = LatLng(6.920575, 79.8467619);
    const restaurant = 'The Bavarian German Restaurant and pub';
    expect(index.search(restaurant, colomboPin).first.name, restaurant);
    expect(
      index.around(colomboPin, 100, kind: 'restaurant').map((p) => p.name),
      contains(restaurant),
    );
    for (final p in [
      town,
      const LatLng(9.6615, 80.0255),
      const LatLng(6.032, 80.216),
    ]) {
      expect(index.around(p, 2000), isNotEmpty);
    }
    final pumps = index.around(town, 4000, kind: 'fuel');
    expect(pumps, isNotEmpty);
    expect(pumps.every((p) => p.kind == 'fuel'), isTrue);
    expect(
      index.search('keells', town).first.name.toLowerCase(),
      startsWith('keells'),
    );
    expect(
      () => decodeCatalog(bytes, {...meta, 'sha256': 'wrong'}),
      throwsFormatException,
    );
  });
  test('Category, Singlish, transposition, Sinhala and distance ranking', () {
    expect(categoryQuery('petrol shed near me'), Nearby.fuel);
    expect(categoryQuery('food nearby'), Nearby.food);
    expect(searchPhrase('Mahargama'), 'maharagama');
    expect(searchPhrase('kolamba'), 'colombo');
    expect(searchPhrase('කොළඹ'), 'colombo');
    expect(searchPhrase('Nuwara Eliya'), 'nuwara eliya');
    final index = PlaceIndex(
      '7.4\t80.6\tcafe\tIsland\tKandy\t\t\t\n6.917\t79.863\tcafe\tIsland\tColombo\t24/7\t123456\tදිවයින\n',
    );
    expect(index.search('Isalnd', town).first.hours, '24/7');
    expect(index.search('දිවයින', town).single.phone, '123456');
    expect(index.search('Island kolamba', town).single.detail, 'Colombo');
  });
  test(
    'Worker starts with packaged data and supports zoom and name requests',
    () async {
      final client = MockClient((_) async => http.Response('', 503));
      final db = PlaceCatalog(client);
      addTearDown(() {
        db.dispose();
        client.close();
      });
      await db.start();
      expect(await db.lookup('keells', town), isNotEmpty);
      expect((await db.lookup('kolamba', town)).first.name, 'Colombo');
      expect((await db.lookup('Mahargama', town)).first.name, 'Maharagama');
      expect(await db.lookup('', town, radius: 1000), isNotEmpty);
    },
  );
  test('A valid update is installed atomically, a damaged refresh keeps the old file', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    var current = meta;
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return req.url.path.endsWith('json')
          ? http.Response(jsonEncode(current), 200)
          : http.Response.bytes(bytes, 200);
    });
    final db = PlaceCatalog(client);
    addTearDown(() {
      db.dispose();
      client.close();
    });
    await db.refresh(dir, {'sha256': 'old'});
    final pointer = File('${dir.path}/current.json');
    final before = await pointer.readAsString();
    await db.refresh(dir, {'sha256': 'old'});
    expect(calls, 2);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    current = {...meta, 'sha256': 'a' * 64};
    await expectLater(
      db.refresh(dir, {'sha256': 'old'}),
      throwsFormatException,
    );
    expect(await pointer.readAsString(), before);
    expect(await File('${dir.path}/${meta["sha256"]}.gz').exists(), true);
  });
  testWidgets(
    'Typing suggests saved matches without submitting or sending partial text',
    (t) async {
      var requests = 0;
      final api = TripApi(
        MockClient((_) async {
          requests++;
          return http.Response('{}', 200);
        }),
      );
      await t.pumpWidget(
        MaterialApp(
          home: ui.Finder(
            api: api,
            centre: town,
            saved: const [Place('Island Coffee', town)],
            origin: false,
            tiles: false,
          ),
        ),
      );
      await t.enterText(find.byType(TextField), 'isla');
      await t.pump(const Duration(milliseconds: 320));
      expect(find.text('Island Coffee'), findsOneWidget);
      expect(requests, 0);
      await t.enterText(find.byType(TextField), 'other');
      await t.enterText(find.byType(TextField), '');
      await t.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Tap Search'), findsNothing);
    },
  );
  testWidgets('Small place card shows only supplied details and saves once', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 570);
    addTearDown(t.view.reset);
    int saves = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showPlaceDetails(
                ctx,
                const Place('Test cafe', town, 'Colombo', 'cafe', '24/7'),
                town,
                saved: false,
                store: (_) async {
                  saves++;
                },
                action: 'Directions',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.text('24/7'), findsOneWidget);
    expect(find.byIcon(Icons.phone_outlined), findsNothing);
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saves, 1);
    expect(find.text('Saved'), findsOneWidget);
    await t.tap(find.text('Directions'));
    await t.pumpAndSettle();
    expect(find.text('Test cafe'), findsNothing);
  });
}
