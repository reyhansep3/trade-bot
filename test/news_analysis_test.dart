import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/news_analysis.dart';

void main() {
  final now = DateTime.utc(2026, 12, 19, 12);
  test('classifies relevant recent headlines and ignores old items', () {
    final result = NewsAnalyzer().assess(
      'BTCUSD',
      [
        {
          'title': 'Bitcoin ETF approval drives inflows',
          'publishedDate': now
              .subtract(const Duration(hours: 2))
              .toIso8601String(),
        },
        {
          'title': 'Bitcoin exchange hack hits traders',
          'publishedDate': now
              .subtract(const Duration(hours: 30))
              .toIso8601String(),
        },
        {
          'title': 'Apple releases new phone',
          'publishedDate': now.toIso8601String(),
        },
      ],
      [],
      now,
    );
    expect(result.articles.length, 1);
    expect(result.articles.single.sentiment, 'bullish');
    expect(result.articles.single.impact, 'high');
    expect(result.articles.single.confidence, inInclusiveRange(0, 1));
    expect(result.bias, greaterThan(0));
  });

  test('blackout requires exact upcoming high-impact USD time', () {
    final event = {
      'name': 'Consumer Price Index',
      'currency': 'USD',
      'importance': 'high',
      'timeMode': 'exact',
      'time': now.add(const Duration(minutes: 45)).toIso8601String(),
    };
    expect(NewsAnalyzer().assess('XAUUSD', [], [event], now).blackout, isTrue);
    expect(
      NewsAnalyzer().assess('XAUUSD', [], [
        {...event, 'timeMode': 'date'},
      ], now).blackout,
      isFalse,
    );
  });

  test('news network error is neutral and cached', () async {
    final client = _FailingClient();
    final feed = NewsFeed(client: client);
    final first = await feed.latest('BTCUSD', now);
    final second = await feed.latest(
      'BTCUSD',
      now.add(const Duration(minutes: 1)),
    );
    expect(first.status, 'unavailable');
    expect(first.bias, 0);
    expect(first.blackout, isFalse);
    expect(identical(first, second), isTrue);
    expect(client.calls, 2); // News and calendar; no second fetch.
  });

  test('CoinDesk RSS title and UTC publication time parse', () {
    const rss =
        '<rss><channel><item><title><![CDATA[Bitcoin ETF approval]]></title>'
        '<pubDate>Sat, 19 Dec 2026 15:00:00 +0000</pubDate></item></channel></rss>';
    final rows = NewsFeed().parseNewsRss(rss);
    expect(rows, hasLength(1));
    expect((rows.single as Map)['title'], 'Bitcoin ETF approval');
    expect(
      (rows.single as Map)['publishedDate'],
      contains('2026-12-19T15:00:00'),
    );
  });
}

class _FailingClient implements HttpClient {
  int calls = 0;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    calls++;
    throw const SocketException('offline');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
