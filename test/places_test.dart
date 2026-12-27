import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/main.dart';
import 'package:maga/trips.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const colombo = LatLng(6.9175, 79.863);
Json station(String name, double lat) => {
  'properties': {'name': name, 'osm_key': 'amenity', 'osm_value': 'fuel'},
  'geometry': {
    'coordinates': [79.863, lat],
  },
};
http.Response nearbyData() => http.Response(
  jsonEncode({
    'features': [
      station('Station B', 6.931),
      station('Station A', 6.919),
      station('Station A', 6.9191),
      station('Too far', 7.01),
    ],
  }),
  200,
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'The Flutter bundle resolves the local gazetteer in a worker isolate',
    () async {
      final results = await localSearch('Nugeoda', colombo);
      expect(results.first.name, 'Nugegoda');
    },
  );
  test(
    'Sri Lanka search defaults locally with an explicit worldwide option',
    () async {
      final requests = <Uri>[];
      final api = TripApi(
        MockClient((req) async {
          requests.add(req.url);
          return http.Response('{"features":[]}', 200);
        }),
      );
      await api.search('Keells', colombo);
      await api.search('Keells', colombo, sriLanka: false);
      expect(requests.first.queryParameters['limit'], '30');
      expect(requests.first.queryParameters['countrycode'], 'LK');
      expect(requests.last.queryParameters.containsKey('countrycode'), false);
    },
  );
  test(
    'GeoNames includes alternate Sinhala, Tamil and English place names',
    () {
      final data = File('assets/lk.tsv').readAsStringSync();
      expect(matchLocal(data, 'යාපනය', colombo).first.name, 'Jaffna');
      expect(matchLocal(data, 'யாழ்ப்பாணம்', colombo).first.name, 'Jaffna');
      expect(matchLocal(data, 'Nugeoda', colombo).first.name, 'Nugegoda');
    },
  );
  test('Merging retains separate branches and promotes exact names', () {
    const a = Place('Keells', colombo),
        b = Place('Keells', LatLng(7.01, 80.0)),
        c = Place('Keells building', LatLng(7.1, 80.0));
    expect(
      combinePlaces(
        [c, b, a],
        [const Place('KEELLS', LatLng(6.9176, 79.863))],
        centre: colombo,
        query: 'Keells',
      ),
      [a, b, c],
    );
  });
  test('Nearby fuel uses correct tag, sorts, filters and caches', () async {
    int requests = 0;
    final api = TripApi(
      MockClient((req) async {
        expect(req.url.queryParameters['osm_tag'], 'amenity:fuel');
        requests++;
        return nearbyData();
      }),
    );
    final data = await api.nearby(Nearby.fuel, colombo);
    expect(data.map((p) => p.name), ['Station A', 'Station B']);
    await api.nearby(Nearby.fuel, colombo);
    expect(requests, 1);
  });
  test('Overpass fallback handles area centres and point results', () async {
    final api = TripApi(
      MockClient((req) async {
        if (req.url.path == '/reverse') {
          return http.Response('bad gateway', 502);
        }
        expect(
          req.url.queryParameters['data'],
          contains('["shop"="supermarket"]'),
        );
        return http.Response(
          '{"elements":[{"center":{"lat":6.92,"lon":79.863},"tags":{"name":"Shop"}},{"lat":6.93,"lon":79.863,"tags":{"name":"Store"}}]}',
          200,
        );
      }),
    );
    expect((await api.nearby(Nearby.groceries, colombo)).map((p) => p.name), [
      'Shop',
      'Store',
    ]);
  });
  testWidgets(
    'From category to numbered map pins to destination on small phone',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 570);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        Maga(tiles: false, client: MockClient((_) async => nearbyData())),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await t.ensureVisible(find.text('Fuel').first);
      await t.pumpAndSettle();
      await tap(find.text('Fuel'));
      expect(find.text('Station A'), findsOneWidget);
      await tap(find.text('Map'));
      await tap(find.text('2'));
      expect(find.text('Station B'), findsOneWidget);
      await tap(find.text('Set destination'));
      expect(find.text('Station B'), findsOneWidget);
      expect(find.text('From my location'), findsOneWidget);
    },
  );
}
