import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_by_jozee/main.dart';
import 'package:tv_by_jozee/playlist_service.dart';

void main() {
  test('includes the TV by Jozee reference app and its categories', () async {
    final html = await File('tv-by-jozee.html').readAsString();

    expect(html, contains('<title>TV by Jozee</title>'));
    expect(html, contains("['Categories','Kategoria','Catégories']"));
    expect(html, contains("['Sports','Michezo','Sports']"));
    expect(
      html,
      contains("DATA.countries=topN('co',14);DATA.channelCats=topN('cat')"),
    );
    expect(html, contains('src="tv-by-jozee-ultimate.png"'));
    expect(html, contains("[data-f]:focus{"));
    expect(
      html,
      contains("ArrowLeft:'L',ArrowRight:'R',ArrowUp:'U',ArrowDown:'D'"),
    );
    expect(html, contains('class NativeAdapter'));
    expect(html, contains("callHandler('playChannel'"));
    expect(
      html,
      isNot(contains('Player surface — connect a playback engine here')),
    );
    expect(html, contains(r"const n=$('.ni.on');n&&n.focus();return false"));
  });

  test('uses JavaScript syntax supported by older Android TV WebViews', () async {
    final html = await File('tv-by-jozee.html').readAsString();

    expect(html, isNot(contains('?.')));
    expect(html, isNot(contains('.flatMap(')));
  });

  test(
    'appends playlist channels without dropping the reference data script',
    () {
      const reference =
          '<script id="playlist-data" type="application/json">'
          '{"epg":[],"ch":[["Example","General","Kenya","","url"]]}'
          '</script>';
      const channel = TVChannel(
        name: 'Added channel',
        country: 'Tanzania',
        category: 'Sports',
        description: 'Sports',
        streamUrl: 'https://example.com/live.m3u8',
      );

      final html = appendPlaylistChannelsToHtml(reference, [channel]);
      final dataTag = RegExp(
        r'<script id="playlist-data" type="application/json">(.*?)</script>',
        dotAll: true,
      ).firstMatch(html);

      expect(dataTag, isNotNull);
      final data = jsonDecode(dataTag!.group(1)!) as Map<String, dynamic>;
      expect(data['ch'], hasLength(2));
      expect(data['ch'][1][0], 'Added channel');
      expect(data['ch'][1][1], 'Sports');
    },
  );

  test('validates TV details sent from the WebView player', () {
    final channel = channelFromBridgeArgs([
      'Citizen TV',
      'https://example.com/citizen.m3u8',
      'Kenya',
      'News',
    ]);

    expect(channel.name, 'Citizen TV');
    expect(channel.country, 'Kenya');
    expect(channel.category, 'News');
    expect(channel.streamUrl, 'https://example.com/citizen.m3u8');
    final channelWithHeaders = channelFromBridgeArgs([
      'Protected TV',
      'https://example.com/protected.m3u8',
      'Kenya',
      'News',
      {'Referer': 'https://example.com/', 'User-Agent': 'TV BY JOZEE'},
    ]);
    expect(channelWithHeaders.httpHeaders, {
      'Referer': 'https://example.com/',
      'User-Agent': 'TV BY JOZEE',
    });
    expect(
      () => channelFromBridgeArgs([
        'Invalid TV',
        'javascript:alert(1)',
        'Unknown',
        'General',
      ]),
      throwsFormatException,
    );
  });

  test('combines all reference and M3U channels with categories', () async {
    final reference = await File('tv-by-jozee.html').readAsString();
    final m3u = await File('assets/channels_streams.m3u').readAsString();
    final channels = PlaylistService.parseM3U(m3u);
    final html = appendPlaylistChannelsToHtml(reference, channels);
    final dataTag = RegExp(
      r'<script id="playlist-data" type="application/json">(.*?)</script>',
      dotAll: true,
    ).firstMatch(html);

    expect(dataTag, isNotNull);
    final data = jsonDecode(dataTag!.group(1)!) as Map<String, dynamic>;
    final rows = data['ch'] as List;
    expect(rows, hasLength(12533));
    expect(rows.every((row) => row[1] is String && row[1].isNotEmpty), isTrue);
  });
}
