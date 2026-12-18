import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;

import 'playlist_service.dart';

final Uri _remoteConfigUri = Uri.parse(
  'https://jozeenisamba.github.io/TV-BY-JOZEE/app-config.json',
);
const _coverImageMarker = 'src="tv-by-jozee-ultimate.png"';

String _replaceCoverImage(String html, String imageUri) {
  if (!html.contains(_coverImageMarker)) {
    throw const FormatException('The app cover image is missing from HTML.');
  }
  return html.replaceAll(_coverImageMarker, 'src="$imageUri"');
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TVByJozeeApp());
}

class TVByJozeeApp extends StatelessWidget {
  const TVByJozeeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TV BY JOZEE',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: const TVByJozeePage(),
    );
  }
}

String appendPlaylistChannelsToHtml(String html, List<TVChannel> channels) {
  const scriptStart = '<script id="playlist-data" type="application/json">';
  final dataTag = RegExp(
    r'<script id="playlist-data" type="application/json">(.*?)</script>',
    dotAll: true,
  ).firstMatch(html);
  if (dataTag == null) {
    throw const FormatException('Reference playlist data is missing.');
  }

  final decoded = jsonDecode(dataTag.group(1)!);
  if (decoded is! Map) {
    throw const FormatException('Reference playlist data is invalid.');
  }

  final playlist = Map<String, dynamic>.from(decoded);
  final sampleChannels = playlist['ch'];
  if (sampleChannels is! List) {
    throw const FormatException('Reference channel list is invalid.');
  }

  playlist['ch'] = [
    ...sampleChannels,
    for (final channel in channels)
      [
        channel.name,
        channel.category,
        channel.country,
        channel.logo ?? '',
        channel.streamUrl,
        '',
        '',
        '',
        '',
        0,
      ],
  ];

  final safeJson = jsonEncode(playlist).replaceAll('<', r'\u003C');
  return html.replaceRange(
    dataTag.start,
    dataTag.end,
    '$scriptStart$safeJson</script>',
  );
}

class TVByJozeePage extends StatefulWidget {
  const TVByJozeePage({super.key});

  @override
  State<TVByJozeePage> createState() => _TVByJozeePageState();
}

class _TVByJozeePageState extends State<TVByJozeePage> {
  late Future<String> _html;
  InAppWebViewController? _webViewController;

  @override
  void initState() {
    super.initState();
    _html = _loadHtml();
  }

  Future<String> _loadHtml() async {
    try {
      return await _loadRemoteHtml();
    } on http.ClientException catch (error, stackTrace) {
      _logRemoteFallback(error, stackTrace);
    } on FormatException catch (error, stackTrace) {
      _logRemoteFallback(error, stackTrace);
    } on TimeoutException catch (error, stackTrace) {
      _logRemoteFallback(error, stackTrace);
    } on SocketException catch (error, stackTrace) {
      _logRemoteFallback(error, stackTrace);
    }

    return _loadBundledHtml();
  }

  Future<String> _loadRemoteHtml() async {
    final configResponse = await _fetchRemote(_remoteConfigUri);
    final decoded = jsonDecode(configResponse.body);
    if (decoded is! Map) {
      throw const FormatException('Remote app configuration is invalid.');
    }

    final config = Map<String, dynamic>.from(decoded);
    final version = config['version'];
    if (version is! String || version.isEmpty) {
      throw const FormatException('Remote app version is missing.');
    }

    final htmlUri = _resolveRemoteAsset(config['html']);
    final playlistUri = _resolveRemoteAsset(config['playlist']);
    final coverUri = _resolveRemoteAsset(config['cover'])
        .replace(queryParameters: {'v': version});
    final responses = await Future.wait([
      _fetchRemote(htmlUri, version: version),
      _fetchRemote(playlistUri, version: version),
    ]);

    return appendPlaylistChannelsToHtml(
      _replaceCoverImage(responses[0].body, coverUri.toString()),
      PlaylistService.parseM3U(responses[1].body),
    );
  }

  Future<http.Response> _fetchRemote(Uri uri, {String? version}) async {
    final requestUri = version == null
        ? uri
        : uri.replace(queryParameters: {'v': version});
    final response = await http
        .get(requestUri, headers: const {'Cache-Control': 'no-cache'})
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw http.ClientException(
        'Remote content request failed (${response.statusCode}).',
        requestUri,
      );
    }
    return response;
  }

  Uri _resolveRemoteAsset(Object? path) {
    if (path is! String || path.isEmpty) {
      throw const FormatException('Remote content path is missing.');
    }
    final relativeUri = Uri.tryParse(path);
    if (relativeUri == null ||
        relativeUri.hasScheme ||
        relativeUri.hasAuthority ||
        path.startsWith('/')) {
      throw const FormatException('Remote content path must be relative.');
    }

    final baseUri = _remoteConfigUri.resolve('.');
    final resolvedUri = baseUri.resolveUri(relativeUri);
    if (resolvedUri.scheme != baseUri.scheme ||
        resolvedUri.host != baseUri.host ||
        !resolvedUri.path.startsWith(baseUri.path)) {
      throw const FormatException('Remote content path is outside the site.');
    }
    return resolvedUri;
  }

  Future<String> _loadBundledHtml() async {
    final html = await rootBundle.loadString('tv-by-jozee.html');
    final m3u = await rootBundle.loadString('assets/channels_streams.m3u');
    final cover = await rootBundle.load(
      'assets/images/tv_by_jozee_ultimate.png',
    );
    final playlistChannels = PlaylistService.parseM3U(m3u);
    final coverData = base64Encode(
      cover.buffer.asUint8List(cover.offsetInBytes, cover.lengthInBytes),
    );
    return appendPlaylistChannelsToHtml(
      _replaceCoverImage(html, 'data:image/png;base64,$coverData'),
      playlistChannels,
    );
  }

  void _logRemoteFallback(Object error, StackTrace stackTrace) {
    debugPrint('Remote app content unavailable; using bundled content: $error');
    debugPrintStack(stackTrace: stackTrace);
  }

  void _reload() {
    setState(() {
      _html = _loadHtml();
    });
  }

  Future<void> _handleSystemBack() async {
    final controller = _webViewController;
    if (controller == null) {
      await SystemNavigator.pop();
      return;
    }

    final handled = await controller.evaluateJavascript(source: 'back()');
    if (mounted && (handled == false || handled == 'false')) {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: PopScope<void>(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_handleSystemBack());
          },
          child: FutureBuilder<String>(
            future: _html,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Imeshindikana kufungua TV by Jozee.'),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _reload,
                        child: const Text('Jaribu tena'),
                      ),
                    ],
                  ),
                );
              }

              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              return InAppWebView(
                onWebViewCreated: (controller) {
                  _webViewController = controller;
                },
                initialData: InAppWebViewInitialData(
                  data: snapshot.requireData,
                  baseUrl: WebUri('https://tv-by-jozee.local/'),
                ),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  mediaPlaybackRequiresUserGesture: true,
                  allowsInlineMediaPlayback: true,
                  supportZoom: false,
                  loadsImagesAutomatically: true,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
