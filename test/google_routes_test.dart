import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/comparison.dart';
import 'package:maga/main.dart';
import 'package:maga/guidance.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart'
    as sdk;
import 'package:maga/trips.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const a = Place('Galle Face Green', LatLng(6.92496, 79.84446));
const b = Place('Fort Railway Station', LatLng(6.9333, 79.85));
const auth = {
  'X-Goog-Api-Key': 'test-only',
  'X-Android-Package': 'lk.maga.maga',
  'X-Android-Cert': 'mock',
};
const shapes = [
  '_pgi@{rifNoYzZsXo}@',
  '_pgi@{rifNoYbHsXwj@',
  '_pgi@{rifNoY{NsXwQ',
];
Json candidate(int i, {bool bike = false, String instruction = 'Start east'}) {
  final polyline = {'encodedPolyline': shapes[i]};
  return {
    'routeToken': 'candidate-$i',
    'routeLabels': [
      ['DEFAULT_ROUTE'],
      ['SHORTER_DISTANCE'],
      ['DEFAULT_ROUTE_ALTERNATE'],
    ][i],
    'duration': ['600.25s', '2400s', '900s'][i],
    'staticDuration': ['620s', '600s', '900s'][i],
    'distanceMeters': [13000, 10000, 12000][i],
    'polyline': polyline,
    'legs': [
      {
        'steps': [
          {
            'polyline': polyline,
            'distanceMeters': [13000, 10000, 12000][i],
            'navigationInstruction': {
              'instructions': instruction,
              'maneuver': 'DEPART',
            },
            'travelMode': bike ? 'TWO_WHEELER' : 'DRIVE',
            'staticDuration': ['620s', '600s', '900s'][i],
          },
        ],
      },
    ],
  };
}

http.Response response(List<Json> routes) =>
    http.Response(jsonEncode({'routes': routes}), 200);
TripApi api(MockClientHandler handler) =>
    TripApi(MockClient(handler), googleHeaders: auth);

void main() {
  test('The SDK receives the winning token for every category, never a default after rejection', () async {
    final list = await api(
      (_) async => response([candidate(0), candidate(1), candidate(2)]),
    ).routes(a, b);
    final comparison = Comparison(list, const Vehicle());
    for (final m in Preference.values) {
      final selected = comparison.winners[m]!.drive;
      final status = await resolveSelection(
        selected,
        b,
        TravelMode.car,
        m,
        sendToken: (token) async {
          expect(
            token.routeToken,
            'candidate-${m == Preference.smart ? 0 : m.index}',
          );
          expect(token.travelMode, sdk.NavigationTravelMode.driving);
          return sdk.NavigationRouteStatus.routeNotFound;
        },
        sendDestination: (_) async => fail('Unexpected default route'),
      );
      expect(status, sdk.NavigationRouteStatus.routeNotFound);
    }
  });
  test(
    'SDK without a token retains motorcycle restrictions and destination',
    () async {
      final data = candidate(0, bike: true)..remove('routeToken');
      final drive = (await api(
        (_) async => response([data]),
      ).routes(a, b, mode: TravelMode.motorcycle)).single;
      await resolveSelection(
        drive,
        b,
        TravelMode.motorcycle,
        Preference.short,
        sendToken: (_) async => fail('Unexpected token'),
        sendDestination: (options) async {
          expect(
            options.routingOptions!.travelMode,
            sdk.NavigationTravelMode.twoWheeler,
          );
          expect(options.routingOptions!.avoidHighways, true);
          expect(options.routingOptions!.avoidTolls, true);
          expect(options.waypoints.single.target!.latitude, b.point.latitude);
          return sdk.NavigationRouteStatus.statusOk;
        },
      );
    },
  );

  test(
    'TRAFFIC_AWARE combined request, field mask and distinct winners',
    () async {
      final calls = <http.Request>[];
      final list = await api((r) async {
        calls.add(r);
        return response([
          candidate(0),
          candidate(1),
          candidate(2),
          candidate(2),
        ]);
      }).routes(a, b);
      final call = calls.single;
      expect(call.method, 'POST');
      expect(
        call.url.toString(),
        'https://routes.googleapis.com/directions/v2:computeRoutes',
      );
      expect(call.headers['X-Goog-Api-Key'], auth['X-Goog-Api-Key']);
      expect(call.headers['X-Android-Cert'], 'mock');
      final body = jsonDecode(call.body);
      expect(body['routingPreference'], 'TRAFFIC_AWARE');
      expect(body['travelMode'], 'DRIVE');
      expect(body['computeAlternativeRoutes'], true);
      expect(body['requestedReferenceRoutes'], ['SHORTER_DISTANCE']);
      expect(
        body['origin']['location']['latLng']['latitude'],
        a.point.latitude,
      );
      expect(
        body['destination']['location']['latLng']['longitude'],
        b.point.longitude,
      );
      final fields = call.headers['X-Goog-FieldMask']!.split(',');
      expect(
        fields,
        containsAll([
          'routes.duration',
          'routes.staticDuration',
          'routes.distanceMeters',
          'routes.polyline.encodedPolyline',
          'routes.routeLabels',
          'routes.routeToken',
        ]),
      );
      expect(list, hasLength(3));
      expect(list.first.path.first, a.point);
      expect(list.first.path.last, b.point);
      expect(list.first.seconds, 600.25);
      expect(list.first.steps.first.instruction, 'Start east');
      expect(list.first.locate(b.point).arrived, true);
      const v = Vehicle();
      expect(list[0].fuel(v), 1.3);
      expect(list[1].fuel(v), 1.4);
      expect(list[2].fuel(v), 1.2);
      final result = Comparison(list, v);
      expect(result.lines, hasLength(3));
      for (final m in Preference.values) {
        expect(
          result.winners[m]!.drive,
          same(list[m == Preference.smart ? 0 : m.index]),
        );
        expect(
          result.winners[m]!.drive.routeToken,
          'candidate-${m == Preference.smart ? 0 : m.index}',
        );
        final lines = result.polylines(m);
        expect(lines, hasLength(3));
        final front = lines.singleWhere((p) => p.zIndex == 10);
        expect(front.color, m.color);
        expect(front.width, greaterThan(lines.first.width));
        expect(lines.first.color.a, lessThan(1));
        expect(
          front.points[1],
          googlePoint(list[m == Preference.smart ? 0 : m.index].path[1]),
        );
      }
    },
  );

  test('Rejected combination splits into two queries, then merges repeated geometry', () async {
    final bodies = <Json>[];
    final list = await api((r) async {
      final Json data = jsonDecode(r.body);
      bodies.add(data);
      if (bodies.length == 1) {
        return http.Response(
          '{"error":{"message":"Cannot combine computeAlternativeRoutes and requestedReferenceRoutes"}}',
          400,
        );
      }
      return response([
        candidate(0),
        candidate(data.containsKey('computeAlternativeRoutes') ? 2 : 1),
      ]);
    }).routes(a, b);
    expect(bodies, hasLength(3));
    expect(bodies[1].containsKey('requestedReferenceRoutes'), false);
    expect(bodies[2].containsKey('computeAlternativeRoutes'), false);
    expect(list, hasLength(3));
    expect(Comparison(list, const Vehicle()).lines, hasLength(3));
  });

  test('One genuine path gives one line and all four labels', () async {
    final list = await api((_) async => response([candidate(0), candidate(0)]))
        .routes(a, b);
    final result = Comparison(list, const Vehicle());
    expect(
      result.lines.single.labels,
      'FASTEST + SHORTEST + FUEL SAVER + SMART ROUTE',
    );
    expect(result.polylines(Preference.eco).single.color, Preference.eco.color);
  });

  test(
    'Malformed alternatives are skipped. Missing baseline is never guessed',
    () async {
      final bad = candidate(2)..remove('staticDuration');
      final malformed = candidate(0)..['duration'] = '60min';
      final list = await api(
        (_) async => response([bad, malformed, candidate(1)]),
      ).routes(a, b);
      expect(list.single.metres, 10000);
      await expectLater(
        api((_) async => response([bad])).routes(a, b),
        throwsA(isA<TripError>()),
      );
    },
  );

  test(
    'No automatic retries, provider switch or key disclosure on access failure',
    () async {
      for (final status in [400, 403, 429, 503]) {
        final calls = <Uri>[];
        await expectLater(
          api((r) async {
            calls.add(r.url);
            return http.Response('invalid test-only', status);
          }).routes(a, b),
          throwsA(
            isA<TripError>().having(
              (e) => e.message,
              'error',
              isNot(contains('test-only')),
            ),
          ),
        );
        expect(calls.single.host, 'routes.googleapis.com');
      }
    },
  );

  test('Google bike requests avoid highways, tolls and reject car and expressway steps', () async {
    final list = await api((r) async {
      final body = jsonDecode(r.body);
      expect(body['travelMode'], 'TWO_WHEELER');
      expect(body['routeModifiers'], {
        'avoidHighways': true,
        'avoidTolls': true,
      });
      return response([
        candidate(0),
        candidate(1, bike: true, instruction: 'Take the E03 Expressway'),
        candidate(2, bike: true),
      ]);
    }).routes(a, b, mode: TravelMode.motorcycle);
    expect(list.single.metres, 12000);
  });

  testWidgets(
    'All four preferences, tap focus, idle settings re-rank without another request',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 760);
      addTearDown(t.view.reset);
      int calls = 0;
      final client = MockClient((r) async {
        calls++;
        return response([candidate(0), candidate(1), candidate(2)]);
      });
      await t.pumpWidget(
        Maga(client: client, tiles: false, googleHeaders: auth),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      for (final name in [
        'Directions',
        b.name,
        'Choose another start',
        a.name,
      ]) {
        await tap(find.text(name));
      }
      await tap(find.byTooltip('Route details'));
      expect(find.byType(ChoiceChip), findsNWidgets(4));
      await tap(find.text('SHORTEST'));
      expect(find.text('LKR 420'), findsOneWidget);
      await tap(find.text('FUEL SAVER'));
      expect(find.textContaining('1.20 L'), findsOneWidget);
      expect(find.textContaining('unpaved'), findsOneWidget);
      for (final m in Preference.values) {
        await tap(find.text(m.label));
        expect(t.widget<ChoiceChip>(find.byKey(ValueKey(m))).selected, true);
      }
      await tap(find.byTooltip('Fuel settings'));
      await t.enterText(find.byType(TextFormField).at(1), '0');
      await t.enterText(find.byType(TextFormField).last, '340');
      await tap(find.text('Save settings'));
      await tap(find.text('FUEL SAVER'));
      expect(find.text('LKR 340'), findsOneWidget);
      expect(find.text('Shortest'), findsOneWidget);
      expect(calls, 1);
    },
  );
}
