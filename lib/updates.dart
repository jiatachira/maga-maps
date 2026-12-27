import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _repo = 'jiatachira/maga-maps';
final _endpoint = Uri.https('api.github.com', '/repos/$_repo/releases/latest');
const _timeout = Duration(seconds: 30);

class AppRelease {
  const AppRelease(this.version, this.uri, this.size, this.digest, this.notes);
  final String version, digest, notes;
  final Uri uri;
  final int size;

  static List<int> _parts(String value) {
    if (!RegExp(r'^\d{1,9}\.\d{1,9}\.\d{1,9}$').hasMatch(value)) {
      throw const FormatException('Invalid version');
    }
    return value.split('.').map(int.parse).toList();
  }

  static AppRelease? newer(String response, String installed) {
    final data = jsonDecode(response) as Map;
    if (data['draft'] != false || data['prerelease'] != false) return null;
    final tag = data['tag_name'] as String;
    if (!tag.startsWith('v')) throw const FormatException('Invalid tag');
    final version = tag.substring(1);
    final remote = _parts(version), local = _parts(installed);
    for (var i = 0; i < 3; i++) {
      if (remote[i] > local[i]) break;
      if (remote[i] < local[i] || i == 2) return null;
    }
    final name = 'Maga-Maps-$version.apk';
    final url = 'https://github.com/$_repo/releases/download/$tag/$name';
    final asset = (data['assets'] as List).singleWhere(
      (a) => a['name'] == name,
    );
    final digest = asset['digest'] as String;
    final size = asset['size'] as int;
    if (asset['state'] != 'uploaded' ||
        asset['browser_download_url'] != url ||
        size <= 0 ||
        size > 300 * 1024 * 1024 ||
        !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('Invalid release asset');
    }
    return AppRelease(
      version,
      Uri.parse(url),
      size,
      digest.substring(7),
      data['body'] as String? ?? '',
    );
  }

  Future<bool> matches(File apk) async =>
      await apk.exists() &&
      await apk.length() == size &&
      (await sha256.bind(apk.openRead()).single).toString() == digest;

  Future<void> download(
    http.Client client,
    File apk,
    ValueChanged<double> progress,
  ) async {
    if (await matches(apk)) return;
    await apk.parent.create(recursive: true);
    final response = await client
        .send(http.Request('GET', uri))
        .timeout(_timeout);
    if (response.statusCode != 200 ||
        (response.contentLength != null && response.contentLength != size)) {
      throw const HttpException('Unexpected download response');
    }
    var count = 0;
    final part = File('${apk.path}.part');
    try {
      await response.stream
          .timeout(_timeout)
          .map((chunk) {
            count += chunk.length;
            if (count > size) throw const FormatException('Oversized APK');
            progress(count / size);
            return chunk;
          })
          .pipe(part.openWrite());
      if (!await matches(part)) {
        throw const FormatException('Checksum mismatch');
      }
      await part.rename(apk.path);
    } finally {
      if (await part.exists()) await part.delete();
    }
  }
}

class AppUpdates extends ChangeNotifier {
  AppUpdates({http.Client Function()? createClient})
    : _client = createClient ?? http.Client.new;
  static const _channel = MethodChannel('lk.maga.maga/updates');
  final http.Client Function() _client;
  late SharedPreferencesAsync _prefs;
  late File _apk;
  String? installed;
  String? _dismissed;
  bool get showNotice => available != null && _dismissed != available!.version;
  void dismissNotice() {
    _dismissed = available?.version;
    _refresh();
  }

  AppRelease? available;
  bool busy = false, ready = false, _closed = false;
  double? progress;
  String message = '';

  void _refresh() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  Future<void> initialize(SharedPreferencesAsync prefs) async {
    _prefs = prefs;
    try {
      final info = await _channel.invokeMapMethod<String, String>('info');
      _apk = File(info!['path']!);
      installed = info['version']!;
    } catch (_) {
      message = 'Updates are available on Android only.';
      _refresh();
      return;
    }
    await check(automatic: true);
  }

  Future<void> check({bool automatic = false}) async {
    if (busy || installed == null || _closed || (automatic && ready)) return;
    busy = true;
    message = 'Checking GitHub…';
    _refresh();
    final client = _client();
    try {
      final now = clock.now().millisecondsSinceEpoch;
      const key = 'stableRelease';
      if (automatic) {
        try {
          final last = await _prefs.getInt('checkedAt') ?? 0;
          final cache = await _prefs.getString(key);
          if (cache != null &&
              now >= last &&
              now - last < Duration.millisecondsPerHour) {
            available = AppRelease.newer(cache, installed!);
            message = available == null ? 'You’re up to date.' : '';
            return;
          }
        } catch (_) {
          // Fall through to the network if the local cache is unusable.
        }
      }
      final response = await client
          .get(
            _endpoint,
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'MagaMaps/$installed',
            },
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw const HttpException('Release check failed');
      }
      final body = utf8.decode(response.bodyBytes);
      available = AppRelease.newer(body, installed!);
      ready = false;
      message = available == null ? 'You’re up to date.' : '';
      try {
        await _prefs.setString(key, body);
        await _prefs.setInt('checkedAt', now);
      } catch (_) {
        // A missing cache only means another check on next launch.
      }
    } catch (_) {
      message = 'Could not check GitHub. Try again later.';
    } finally {
      client.close();
      busy = false;
      _refresh();
    }
  }

  Future<void> install() async {
    final release = available;
    if (busy || release == null || _closed) return;
    busy = true;
    message = ready ? 'Verifying update…' : 'Downloading update…';
    _refresh();
    final client = _client();
    try {
      await release.download(client, _apk, (value) {
        if (progress != null && value < progress! + 0.01 && value < 1) return;
        progress = value;
        if (value == 1) message = 'Verifying update…';
        _refresh();
      });
      if (_closed) return;
      ready = true;
      final result = await _channel.invokeMethod<String>('install', {
        'version': release.version,
      });
      message = result == 'permission'
          ? 'Allow installs from Maga Maps in Android settings, return here and tap Install update.'
          : 'Confirm the update in the Android installer.';
    } on PlatformException catch (e) {
      message = e.code == 'invalid'
          ? 'This update has a different signature or incompatible version. Installation blocked.'
          : 'Could not open the Android installer.';
    } on FormatException {
      message = 'Download verification failed. Please retry.';
    } catch (_) {
      message = 'Download failed. Check your connection and free space.';
    } finally {
      client.close();
      busy = false;
      progress = null;
      _refresh();
    }
  }
}

class UpdateNotice extends StatelessWidget {
  const UpdateNotice(this.updates, this.open, {super.key});
  final AppUpdates updates;
  final VoidCallback open;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      if (!updates.showNotice) return const SizedBox.shrink();
      final colors = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: open,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.system_update_rounded,
                          color: colors.onPrimaryContainer,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Maga Maps ${updates.available!.version} available',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: colors.onPrimaryContainer,
                                ),
                              ),
                              Text(
                                'View update  →',
                                style: TextStyle(
                                  color: colors.onPrimaryContainer,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Dismiss update',
                onPressed: updates.dismissNotice,
                icon: Icon(Icons.close, color: colors.onPrimaryContainer),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class UpdatePanel extends StatelessWidget {
  const UpdatePanel(this.updates, {super.key});
  final AppUpdates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final release = updates.available;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('App updates', style: Theme.of(context).textTheme.titleMedium),
          if (updates.installed != null)
            Text('Maga Maps ${updates.installed} · Checks GitHub while open'),
          if (release != null) ...[
            const SizedBox(height: 8),
            Text(
              'Version ${release.version} available · ${(release.size / 1000000).toStringAsFixed(1)} MB',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (release.notes.isNotEmpty)
              Text(release.notes, maxLines: 5, overflow: TextOverflow.ellipsis),
            FilledButton.icon(
              onPressed: updates.busy ? null : updates.install,
              icon: const Icon(Icons.system_update),
              label: Text(
                updates.ready ? 'Install update' : 'Download and install',
              ),
            ),
          ],
          if (updates.busy) LinearProgressIndicator(value: updates.progress),
          if (updates.message.isNotEmpty) Text(updates.message),
          OutlinedButton(
            onPressed: updates.busy || updates.installed == null
                ? null
                : updates.check,
            child: const Text('Check for updates'),
          ),
        ],
      );
    },
  );
}
