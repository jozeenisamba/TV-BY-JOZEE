import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_by_jozee/playlist_service.dart';

void main() {
  group('PlaylistService.parseM3U', () {
    test('uses the playlist country and resolves its continent', () {
      final channels = PlaylistService.parseM3U(
        '#EXTM3U\n'
        '#EXTINF:-1 tvg-country="KE",Citizen TV\n'
        'https://example.com/citizen.m3u8\n',
      );

      expect(channels, hasLength(1));
      expect(channels.single.country, 'Kenya');
      expect(channels.single.continent, 'Africa');
    });

    test('maps known channel names and leaves unknown countries unknown', () {
      final channels = PlaylistService.parseM3U(
        '#EXTM3U\n'
        '#EXTINF:-1,BBC News\n'
        'https://example.com/bbc.m3u8\n'
        '#EXTINF:-1,BBC Earth Czechia\n'
        'https://example.com/bbc-czechia.m3u8\n'
        '#EXTINF:-1,Unlisted Channel\n'
        'https://example.com/unlisted.m3u8\n',
      );

      expect(channels[0].country, 'United Kingdom');
      expect(channels[0].continent, 'Europe');
      expect(channels[1].country, 'Czechia');
      expect(channels[1].continent, 'Europe');
      expect(channels[2].country, 'Unknown');
      expect(channels[2].continent, 'Other / Unknown');
    });

    test(
      'uses available categories and infers categories from channel names',
      () {
        final channels = PlaylistService.parseM3U(
          '#EXTM3U\n'
          '#EXTINF:-1 group-title="Sports",Example TV\n'
          'https://example.com/sports.m3u8\n'
          '#EXTINF:-1,BBC News\n'
          'https://example.com/news.m3u8\n'
          '#EXTINF:-1,Unlisted Channel\n'
          'https://example.com/general.m3u8\n',
        );

        expect(channels.map((channel) => channel.category), [
          'Sports',
          'News',
          'General',
        ]);
      },
    );

    test('loads and categorizes all packaged playlist channels', () {
      final content = File('assets/channels_streams.m3u').readAsStringSync();
      final channels = PlaylistService.parseM3U(content);

      expect(channels, hasLength(11483));
      expect(channels.every((channel) => channel.category.isNotEmpty), isTrue);
    });
  });
}
