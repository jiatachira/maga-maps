import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maga/updates.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const bytes = [1, 2, 3, 4];

String feed({
  String version = '0.10.0',
  bool preview = false,
  bool draft = false,
  String? url,
  int size = 4,
  String? digest,
}) {
  final name = 'Maga-Maps-$version.apk';
  return jsonEncode({
    'tag_name': 'v$version',
    'draft': draft,
    'prerelease': preview,
    'assets': [
      {
        'name': name,
        'size': size,
        'state': 'uploaded',
        'digest': digest ?? 'sha256:${sha256.convert(bytes)}',
        'browser_download_url':
            url ??
            'https://github.com/jiatachira/maga-maps/releases/download/v$version/$name',
      },
    ],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'compares numeric versions and skips old, current and preview builds',
    () {
      expect(AppRelease.newer(feed(), '0.9.9')?.version, '0.10.0');
      expect(AppRelease.newer(feed(), '0.10.0'), isNull);
      expect(AppRelease.newer(feed(), '1.0.0'), isNull);
      expect(AppRelease.newer(feed(preview: true), '0.6.0'), isNull);
      expect(AppRelease.newer(feed(draft: true), '0.6.0'), isNull);
    },
  );
  test('rejects unexpected sources, versions, hashes and sizes', () {
    for (final bad in [
      feed(url: 'https://example.org/app.apk'),
      feed(version: '../bad'),
      feed(digest: 'md5:123'),
      feed(size: 0),
      feed(size: 400000000),
    ]) {
      expect(() => AppRelease.newer(bad, '0.6.0'), throwsFormatException);
    }
  });
  late File apk;
  const channel = MethodChannel('lk.maga.maga/updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    apk = File('${(await Directory.systemTemp.createTemp()).path}/maga.apk');
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await apk.parent.delete(recursive: true);
  });
  testWidgets(
    'Update notice opens on tap, dismisses for one release and refreshes hourly',
    (t) async {
      var checks = 0, opens = 0;
      var now = DateTime(2026, 1, 1);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'path': apk.path, 'version': '2.0.2'},
      );
      final updates = AppUpdates(
        createClient: () => MockClient((request) async {
          expect(request.url.host, 'api.github.com');
          return http.Response(feed(version: '2.0.${2 + ++checks}'), 200);
        }),
      );
      await withClock(Clock(() => now), () async {
        await updates.initialize(SharedPreferencesAsync());
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(body: UpdateNotice(updates, () => opens++)),
          ),
        );
        expect(find.text('Maga Maps 2.0.3 available'), findsOneWidget);
        await t.tap(find.textContaining('View update'));
        expect(opens, 1);
        await t.tap(find.byTooltip('Dismiss update'));
        await updates.check(automatic: true);
        await t.pumpAndSettle();
        expect(checks, 1);
        expect(find.textContaining('View update'), findsNothing);
        now = now.add(const Duration(hours: 1));
        await updates.check(automatic: true);
        await t.pumpAndSettle();
        expect(find.text('Maga Maps 2.0.4 available'), findsOneWidget);
        expect(checks, 2);
        updates.dispose();
      });
    },
  );

  test('truncated and corrupted downloads leave no installer file', () async {
    final release = AppRelease.newer(feed(), '0.6.0')!;
    for (final contents in [
      [1, 2],
      [4, 3, 2, 1],
    ]) {
      final client = MockClient(
        (_) async => http.Response.bytes(contents, 200),
      );
      await expectLater(
        release.download(client, apk, (_) {}),
        throwsA(anyOf(isA<HttpException>(), isA<FormatException>())),
      );
      expect(apk.parent.listSync(), isEmpty);
      client.close();
    }
  });
  test(
    'daily cache, manual refresh, install approval and verified retry',
    () async {
      var checks = 0, downloads = 0, installs = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'info') {
          return {'path': apk.path, 'version': '0.6.0'};
        }
        expect(call.method, 'install');
        expect(call.arguments, {'version': '0.10.0'});
        expect(await apk.readAsBytes(), bytes);
        return ++installs == 1 ? 'permission' : 'installer';
      });
      final updates = AppUpdates(
        createClient: () => MockClient((request) async {
          if (request.url.host == 'api.github.com') {
            checks++;
            return http.Response(feed(), 200);
          }
          downloads++;
          return http.Response.bytes(bytes, 200);
        }),
      );
      await updates.initialize(SharedPreferencesAsync());
      await updates.check(automatic: true);
      expect(checks, 1);
      expect(updates.available?.version, '0.10.0');
      await updates.check();
      expect(checks, 2);
      expect(downloads, 0);
      await updates.install();
      expect(updates.message, contains('Allow installs'));
      await updates.install();
      expect(updates.message, contains('Confirm'));
      expect(installs, 2);
      expect(downloads, 1);
      updates.dispose();
    },
  );
}
