import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/main.dart';
import 'package:maga/trips.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const fort = Place('Fort Railway Station', LatLng(6.9333, 79.85));
const query = 'LNBTI japanese it university maharagama';
Json directions({
  bool highway = false,
  bool toll = false,
  String road = 'High Level Road',
  String type = 'motorcycle',
}) => {
  'trip': {
    'status': 0,
    'units': 'kilometers',
    'summary': {
      'length': 18.592,
      'time': 2400,
      'has_highway': highway,
      'has_toll': false,
    },
    'legs': [
      {
        'summary': {'has_highway': false, 'has_toll': toll},
        'shape': r'grdfL_`thwCfzjDyzgD',
        'maneuvers': [
          for (final i in [0, 1])
            {
              'type': i == 0 ? 1 : 4,
              'instruction': i == 0 ? 'Head south' : 'Arrive',
              'travel_type': type,
              'street_names': [road],
              'begin_shape_index': i,
              'end_shape_index': 1,
              'length': i == 0 ? 18.592 : 0,
              'time': i == 0 ? 2400 : 0,
            },
        ],
      },
    ],
  },
};

http.Response ok(Json json) =>
    http.Response.bytes(utf8.encode(jsonEncode(json)), 200);
void main() {
  test(
    'Valhalla ramp, exit and keep directions match the manoeuvre codes',
    () async {
      final data = directions();
      final List steps = data['trip']['legs'][0]['maneuvers'];
      for (final code in [18, 19, 20, 21, 22, 23, 24, 25, 26]) {
        steps.insert(steps.length - 1, {
          ...steps.first as Map<String, Object>,
          'type': code,
          if (code == 26) 'roundabout_exit_count': 2,
        });
      }
      final api = TripApi(MockClient((_) async => ok(data)));
      final drive = (await api.routes(
        fort,
        campus,
        mode: TravelMode.motorcycle,
      )).first;
      expect(drive.steps.skip(1).take(8).map((s) => s.modifier), [
        'right',
        'left',
        'right',
        'left',
        'straight',
        'right',
        'left',
        'straight',
      ]);
      expect(drive.steps[9].instruction, contains('left and take exit 2'));
    },
  );

  test(
    'Motorcycle trips validate every stop, including the second leg',
    () async {
      const via = Place('Stop', LatLng(6.91, 79.88));
      for (final illegal in [true, false]) {
        final data = directions();
        final second = directions(
          road: illegal ? 'Southern Expressway' : 'High Level Road',
        );
        data['trip']['legs'].add(second['trip']['legs'].first);
        final api = TripApi(
          MockClient((r) async {
            final query = jsonDecode(r.url.queryParameters['json']!);
            expect(query['locations'], hasLength(3));
            expect(query['locations'][1]['lon'], via.point.longitude);
            expect(query.containsKey('alternates'), false);
            return ok(data);
          }),
        );
        final response = api.routes(
          fort,
          campus,
          mode: TravelMode.motorcycle,
          stops: [via],
        );
        if (illegal) {
          await expectLater(response, throwsA(isA<TripError>()));
        } else {
          expect((await response).single.legs, hasLength(2));
        }
      }
    },
  );

  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  test(
    'Avoid narrow sends wider road preferences and preserves bike restrictions',
    () async {
      for (final mode in TravelMode.values) {
        final bike = mode == TravelMode.motorcycle;
        final api = TripApi(
          MockClient((request) async {
            expect(request.url.host, TripApi.directionsHost);
            final query = jsonDecode(request.url.queryParameters['json']!);
            if (mode == TravelMode.walk) {
              expect(query['costing'], 'pedestrian');
              expect(query.containsKey('costing_options'), false);
              final walk = directions(type: 'foot');
              for (final m in walk['trip']['legs'][0]['maneuvers']) {
                m['travel_mode'] = 'pedestrian';
              }
              return ok(walk);
            }
            final opts = query['costing_options'][bike ? 'motorcycle' : 'auto'];
            expect(opts['service_penalty'], 120);
            expect(opts['use_living_streets'], 0);
            expect(opts['use_tracks'], 0);
            if (bike) {
              expect(opts['use_highways'], 0);
              expect(opts['use_tolls'], 0);
              expect(opts['width'], isNull);
            } else {
              expect(opts['width'], 2.2);
            }
            return ok(directions(type: bike ? 'motorcycle' : 'car'));
          }),
        );
        expect(
          await api.routes(fort, campus, mode: mode, avoidNarrow: true),
          hasLength(1),
        );
      }
    },
  );
  test('Main campus aliases match without hijacking town searches', () {
    for (final name in [
      'lnbti',
      query,
      'Lanka Nippon BizTech Institute',
      'Maharagama LNBTI',
      'Japanese IT University',
    ]) {
      expect(knownPlaces(name).single, campus);
    }
    for (final name in [
      'maha',
      'Maharagama',
      'Lanka',
      'LNBTI city campus',
      'University',
    ]) {
      expect(knownPlaces(name), isEmpty);
    }
    const data = 'Maharagama\t\tColombo\t6.84\t79.92\tP';
    expect(
      matchLocal(data, 'Maharagama Colombo', fort.point).single.name,
      'Maharagama',
    );
  });
  test(
    'Only eligible motorcycle alternatives survive, with decoded GPS steps',
    () async {
      final unsafe = directions(highway: true);
      final incomplete = directions();
      incomplete['trip']['summary'].remove('has_toll');
      final flagged = directions();
      flagged['trip']['legs'][0]['maneuvers'][0]['highway'] = true;
      unsafe['alternates'] = [
        incomplete,
        flagged,
        directions(type: 'car'),
        directions(toll: true),
        directions(road: 'E03'),
        directions(road: 'Southern Expressway'),
        directions(),
      ];
      final requests = <Uri>[];
      final api = TripApi(
        MockClient((r) async {
          requests.add(r.url);
          return ok(unsafe);
        }),
      );
      final d = (await api.routes(
        fort,
        campus,
        mode: TravelMode.motorcycle,
      )).single;
      final uri = requests.single;
      expect(uri.host, TripApi.directionsHost);
      final json = jsonDecode(uri.queryParameters['json']!);
      expect(json['costing'], 'motorcycle');
      expect(json['costing_options']['motorcycle'], {
        'use_highways': 0,
        'use_tolls': 0,
      });
      expect(d.path.first, fort.point);
      expect(metresBetween(d.path.last, campus.point), lessThan(1));
      expect(d.metres, 18592);
      expect(d.steps.first.instruction, 'Head south');
      expect(d.locate(d.path.last).arrived, isTrue);
    },
  );
  test('Bike errors and unsafe routes never retry as a car', () async {
    for (final response in [
      ok(directions(highway: true)),
      ok(directions(toll: true)),
      http.Response('', 503),
    ]) {
      final calls = <Uri>[];
      final api = TripApi(
        MockClient((r) async {
          calls.add(r.url);
          return response;
        }),
      );
      await expectLater(
        api.routes(fort, campus, mode: TravelMode.motorcycle),
        throwsA(isA<TripError>()),
      );
      expect(calls.single.host, TripApi.directionsHost);
    }
  });
  test(
    'Unavailable car provider retries with auto and allows expressways',
    () async {
      final calls = <Uri>[];
      final api = TripApi(
        MockClient((r) async {
          calls.add(r.url);
          return calls.length == 1
              ? http.Response('', 503)
              : ok(directions(highway: true, type: 'car'));
        }),
      );
      expect(await api.routes(fort, campus), hasLength(1));
      expect(calls.first.host, TripApi.routeHost);
      expect(
        jsonDecode(calls.last.queryParameters['json']!)['costing'],
        'auto',
      );
    },
  );
  testWidgets(
    'Select LNBTI without Photon, switch during planning and ignore late car result',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 760);
      addTearDown(t.view.reset);
      final lateCar = Completer<http.Response>();
      final calls = <Uri>[];
      final client = MockClient((r) async {
        if (r.url.host == TripApi.searchHost) return ok({'features': []});
        calls.add(r.url);
        if (r.url.host == TripApi.routeHost) return lateCar.future;
        return ok(directions());
      });
      await t.pumpWidget(Maga(client: client, tiles: false));
      await t.pumpAndSettle();
      Future<void> tap(String name) async {
        await t.tap(find.text(name).first);
        await t.pumpAndSettle();
      }

      await tap('Directions');
      await t.enterText(find.byType(TextField), query);
      await t.pump();
      expect(find.text(campus.name), findsOneWidget);
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      await tap(campus.name);
      await tap('Choose another start');
      await t.tap(find.text(fort.name));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(calls.single.host, TripApi.routeHost);
      await tap('Bike');
      expect(find.textContaining('18.6 km'), findsOneWidget);
      lateCar.complete(http.Response('', 503));
      await t.pumpAndSettle();
      expect(find.text('Fuel saver'), findsOneWidget);
      expect(find.textContaining('18.6 km'), findsOneWidget);
      await t.tap(find.byTooltip('Route details'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byTooltip('Fuel settings'));
      await t.tap(find.byTooltip('Fuel settings'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextFormField).first, '39');
      await tap('Save settings');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(const Maga(tiles: false));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Me'));
      await t.pumpAndSettle();
      await t.tap(find.text('Fuel settings'));
      await t.pumpAndSettle();
      expect(find.text('Bike fuel'), findsOneWidget);
      expect(find.text('39.0'), findsOneWidget);
      await tap('Save settings');
      await tap('Car');
      await t.tap(find.byTooltip('Me'));
      await t.pumpAndSettle();
      await t.tap(find.text('Fuel settings'));
      await t.pumpAndSettle();
      expect(find.text('10.0'), findsOneWidget);
    },
  );
}
