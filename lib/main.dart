import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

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

TVChannel channelFromBridgeArgs(List<dynamic> args) {
  if ((args.length != 4 && args.length != 5) ||
      args[0] is! String ||
      args[1] is! String ||
      args[2] is! String ||
      args[3] is! String) {
    throw const FormatException('Channel details from the player are invalid.');
  }

  final name = args[0] as String;
  final streamUrl = args[1] as String;
  final country = args[2] as String;
  final category = args[3] as String;
  final headers = <String, String>{};
  if (args.length == 5) {
    final rawHeaders = args[4];
    if (rawHeaders is! Map) {
      throw const FormatException('Channel request headers are invalid.');
    }
    for (final entry in rawHeaders.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! String) {
        throw const FormatException('Channel request headers are invalid.');
      }
      headers[key] = value;
    }
  }

  final uri = Uri.tryParse(streamUrl);
  if (name.isEmpty ||
      uri == null ||
      !uri.hasAuthority ||
      !const {'http', 'https'}.contains(uri.scheme)) {
    throw const FormatException('The channel stream URL is invalid.');
  }

  return TVChannel(
    name: name,
    country: country,
    category: category,
    description: category,
    streamUrl: streamUrl,
    httpHeaders: headers,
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
                  controller.addJavaScriptHandler(
                    handlerName: 'playChannel',
                    callback: (args) async {
                      final channel = channelFromBridgeArgs(args);
                      if (!mounted) return false;
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => PlayerPage(channel: channel),
                        ),
                      );
                      return true;
                    },
                  );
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

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.channel});

  final TVChannel channel;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _controller;
  Timer? _connectionTimeout;
  String? _playerError;
  bool _isBuffering = true;
  bool _isPlaying = false;
  int _playbackAttempt = 0;

  @override
  void initState() {
    super.initState();
    unawaited(WakelockPlus.enable());
    unawaited(_initializePlayer());
  }

  Future<void> _initializePlayer() async {
    final attempt = ++_playbackAttempt;
    _connectionTimeout?.cancel();
    final previousController = _controller;
    _controller = null;
    previousController?.removeListener(_handlePlayerUpdate);
    if (previousController != null) await previousController.dispose();
    if (!mounted || attempt != _playbackAttempt) return;

    final controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.channel.streamUrl),
      httpHeaders: widget.channel.httpHeaders,
    );
    _controller = controller;
    setState(() {
      _isBuffering = true;
      _isPlaying = false;
      _playerError = null;
    });
    controller.addListener(_handlePlayerUpdate);
    _connectionTimeout = Timer(const Duration(seconds: 30), () {
      if (attempt == _playbackAttempt) {
        _showPlaybackError(
          'The stream did not start after 30 seconds. Check your connection '
          'or try another channel.',
        );
      }
    });

    try {
      await controller.initialize();
      if (!mounted || attempt != _playbackAttempt) return;
      _connectionTimeout?.cancel();
      await controller.play();
      if (!mounted || attempt != _playbackAttempt) return;
      _handlePlayerUpdate();
    } on PlatformException catch (error, stackTrace) {
      debugPrint('Native video player failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (attempt == _playbackAttempt) {
        _showPlaybackError(
          'This stream could not be played. It may be offline or use an '
          'unsupported format. Try another channel.',
        );
      }
    }
  }

  void _showPlaybackError(String message) {
    _connectionTimeout?.cancel();
    if (!mounted || _playerError != null) return;
    setState(() {
      _playerError = message;
      _isBuffering = false;
    });
  }

  void _handlePlayerUpdate() {
    final controller = _controller;
    if (!mounted || controller == null) return;

    final value = controller.value;
    if (value.hasError) {
      _showPlaybackError(
        'This stream could not be played. It may be offline or use an '
        'unsupported format. Try another channel.',
      );
      return;
    }
    if (value.isInitialized) _connectionTimeout?.cancel();
    if (_isBuffering == value.isBuffering && _isPlaying == value.isPlaying) {
      return;
    }
    setState(() {
      _isBuffering = value.isBuffering;
      _isPlaying = value.isPlaying;
    });
  }

  Future<void> _togglePlayback() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    try {
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        await controller.play();
      }
    } on PlatformException catch (error, stackTrace) {
      debugPrint('Native playback control failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      _showPlaybackError('Playback controls are unavailable for this stream.');
    }
  }

  Future<void> _seek(Duration offset) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    final duration = controller.value.duration;
    final target = controller.value.position + offset;
    final position = target < Duration.zero
        ? Duration.zero
        : target > duration
        ? duration
        : target;
    try {
      await controller.seekTo(position);
    } on PlatformException catch (error, stackTrace) {
      debugPrint('Native seek failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      _showPlaybackError('Seeking is unavailable for this stream.');
    }
  }

  @override
  void dispose() {
    _playbackAttempt++;
    _connectionTimeout?.cancel();
    unawaited(WakelockPlus.disable());
    final controller = _controller;
    controller?.removeListener(_handlePlayerUpdate);
    unawaited(controller?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final playerController =
        controller != null && controller.value.isInitialized
        ? controller
        : null;
    final seekable =
        playerController != null &&
        playerController.value.duration > Duration.zero;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(widget.channel.name),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (playerController != null)
            Center(
              child: AspectRatio(
                aspectRatio: playerController.value.aspectRatio > 0
                    ? playerController.value.aspectRatio
                    : 16 / 9,
                child: VideoPlayer(playerController),
              ),
            ),
          if (playerController == null && _playerError == null)
            const Center(child: CircularProgressIndicator(color: Colors.white)),
          if (_playerError != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _playerError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      autofocus: true,
                      onPressed: _initializePlayer,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          if (playerController != null)
            Positioned(
              left: 24,
              right: 24,
              bottom: 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VideoProgressIndicator(
                    playerController,
                    allowScrubbing: seekable,
                    colors: const VideoProgressColors(
                      playedColor: Color(0xFFE50932),
                      bufferedColor: Colors.white54,
                      backgroundColor: Colors.white24,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (seekable)
                        IconButton(
                          tooltip: 'Back 10 seconds',
                          onPressed: () => _seek(const Duration(seconds: -10)),
                          icon: const Icon(
                            Icons.replay_10,
                            color: Colors.white,
                            size: 36,
                          ),
                        ),
                      IconButton(
                        autofocus: true,
                        tooltip: _isPlaying ? 'Pause' : 'Play',
                        onPressed: _togglePlayback,
                        icon: Icon(
                          _isPlaying ? Icons.pause : Icons.play_arrow,
                          color: Colors.white,
                          size: 44,
                        ),
                      ),
                      if (seekable)
                        IconButton(
                          tooltip: 'Forward 10 seconds',
                          onPressed: () => _seek(const Duration(seconds: 10)),
                          icon: const Icon(
                            Icons.forward_10,
                            color: Colors.white,
                            size: 36,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          if (_isBuffering && playerController != null)
            const Center(child: CircularProgressIndicator(color: Colors.white)),
        ],
      ),
    );
  }
}
