import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'advice_config.dart';

class NewsAssessment {
  const NewsAssessment({
    required this.bias,
    required this.blackout,
    required this.status,
    required this.articles,
    this.event,
  });
  final double bias;
  final bool blackout;
  final String status;
  final List<NewsItem> articles;
  final String? event;
}

class NewsItem {
  const NewsItem(
    this.title,
    this.sentiment,
    this.impact,
    this.confidence,
    this.publishedAt,
  );
  final String title, sentiment, impact;
  final double confidence;
  final DateTime publishedAt;
}

/// A conservative headline classifier. Ambiguous titles have neutral bias.
class NewsAnalyzer {
  NewsAssessment assess(
    String symbol,
    List<dynamic> newsRows,
    List<dynamic> calendarRows,
    DateTime now,
  ) {
    final items = <NewsItem>[];
    final seen = <String>{};
    var sum = 0.0;
    var weightSum = 0.0;
    for (final raw in newsRows) {
      if (raw is! Map) continue;
      final title = raw['title']?.toString().trim() ?? '';
      final published = DateTime.tryParse(
        raw['publishedDate']?.toString() ?? '',
      )?.toUtc();
      if (title.isEmpty || published == null || !seen.add(title.toLowerCase()))
        continue;
      final age = now.toUtc().difference(published).inMinutes;
      if (age < 0 || age > AdviceConfig.newsLookbackHours * 60) continue;
      final lower = title.toLowerCase();
      if (!_relevant(symbol, lower)) continue;
      final classified = _classify(symbol, lower);
      items.add(
        NewsItem(title, classified.$1, classified.$2, classified.$3, published),
      );
      final polarity = classified.$1 == 'bullish'
          ? 1.0
          : classified.$1 == 'bearish'
          ? -1.0
          : 0.0;
      final impact = classified.$2 == 'high' ? 1.0 : 0.5;
      final decay = math.exp(-age / (AdviceConfig.newsLookbackHours * 30));
      final weight = impact * classified.$3 * decay;
      sum += polarity * weight;
      weightSum += weight;
    }
    String? event;
    for (final raw in calendarRows) {
      if (raw is! Map ||
          raw['importance'] != 'high' ||
          raw['currency'] != 'USD' ||
          raw['timeMode'] != 'exact')
        continue;
      final time = DateTime.tryParse(raw['time']?.toString() ?? '')?.toUtc();
      if (time == null) continue;
      final minutes = time.difference(now.toUtc()).inMinutes;
      if (minutes >= -AdviceConfig.blackoutMinutesAfter &&
          minutes <= AdviceConfig.blackoutMinutesBefore) {
        event = raw['name']?.toString() ?? 'Event USD';
        break;
      }
    }
    return NewsAssessment(
      bias: weightSum == 0 ? 0 : (sum / weightSum).clamp(-1.0, 1.0),
      blackout: event != null,
      status: 'ok',
      articles: items,
      event: event,
    );
  }

  bool _relevant(String symbol, String text) {
    if (symbol == 'BTCUSD') {
      return _any(text, [
        'bitcoin',
        'btc',
        'crypto',
        'etf',
        'federal reserve',
        'fed ',
        'interest rate',
        'cpi',
        'inflation',
      ]);
    }
    return _any(text, [
      'gold',
      'xau',
      'dollar',
      'usd',
      'federal reserve',
      'fed ',
      'interest rate',
      'cpi',
      'inflation',
      'geopolitic',
    ]);
  }

  (String, String, double) _classify(String symbol, String text) {
    final strongUp = symbol == 'BTCUSD'
        ? [
            'etf approved',
            'etf approval',
            'bitcoin adoption',
            'bitcoin inflows',
            'bitcoin rallies',
            'bitcoin surges',
            'rate cut',
          ]
        : [
            'gold rallies',
            'gold surges',
            'gold rises',
            'dollar weakens',
            'rate cut',
            'dovish fed',
          ];
    final strongDown = symbol == 'BTCUSD'
        ? [
            'etf rejected',
            'etf rejection',
            'bitcoin hack',
            'exchange hack',
            'bitcoin plunges',
            'bitcoin falls',
            'rate hike',
          ]
        : [
            'gold falls',
            'gold plunges',
            'gold drops',
            'dollar strengthens',
            'rate hike',
            'hawkish fed',
          ];
    final up = _any(text, strongUp);
    final down = _any(text, strongDown);
    final impact =
        _any(text, [
          'fed',
          'rate ',
          'cpi',
          'inflation',
          'etf',
          'hack',
          'regulation',
          'sanction',
          'war',
        ])
        ? 'high'
        : 'medium';
    if (up == down) return ('neutral', impact, 0.25);
    return (up ? 'bullish' : 'bearish', impact, 0.6);
  }

  bool _any(String text, List<String> phrases) =>
      phrases.any((phrase) => text.contains(phrase));
}

/// Fetches at most once per 15 minutes per symbol, including after an error.
class NewsFeed {
  NewsFeed({HttpClient? client})
    : _client =
          client ??
          (HttpClient()..connectionTimeout = const Duration(seconds: 6));
  final HttpClient _client;
  final _analyzer = NewsAnalyzer();
  final _cache = <String, NewsAssessment>{};
  final _fetchedAt = <String, DateTime>{};

  /// Makes the next [latest] call fetch again instead of using the cache.
  void invalidate() => _fetchedAt.clear();

  Future<NewsAssessment> latest(String symbol, DateTime now) async {
    final cached = _cache[symbol];
    final fetchedAt = _fetchedAt[symbol];
    if (cached != null &&
        fetchedAt != null &&
        now.difference(fetchedAt).inSeconds < AdviceConfig.newsCacheSeconds) {
      return cached;
    }
    _fetchedAt[symbol] = now;
    try {
      final result = await Future.wait([
        _getList(
          Uri.https('biquote.io', '/api/news/market', {
            'symbol': symbol,
            'maxResults': '${AdviceConfig.newsMaxResults}',
          }),
        ),
        _getList(
          Uri.https('biquote.io', '/api/calendar', {
            'countries': 'US',
            'importance': 'high',
            'limit': '200',
          }),
        ),
      ]);
      final rss = symbol == 'BTCUSD'
          ? await _getRss(
              Uri.https('www.coindesk.com', '/arc/outboundfeeds/rss/'),
            ).catchError((_) => <dynamic>[])
          : <dynamic>[];
      final assessment = _analyzer.assess(
        symbol,
        [...result[0], ...rss],
        result[1],
        now,
      );
      _cache[symbol] = assessment;
      return assessment;
    } catch (_) {
      final fallback = NewsAssessment(
        bias: 0,
        blackout: false,
        status: 'unavailable',
        articles: const [],
      );
      _cache[symbol] = fallback;
      return fallback;
    }
  }

  Future<List<dynamic>> _getList(Uri uri) async {
    final request = await _client
        .getUrl(uri)
        .timeout(const Duration(seconds: 8));
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200)
      throw HttpException('HTTP ${response.statusCode}');
    final body = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 8));
    return jsonDecode(body) as List<dynamic>;
  }

  Future<List<dynamic>> _getRss(Uri uri) async {
    final request = await _client
        .getUrl(uri)
        .timeout(const Duration(seconds: 8));
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200)
      throw HttpException('RSS HTTP ${response.statusCode}');
    final xml = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 8));
    return parseNewsRss(xml);
  }

  List<dynamic> parseNewsRss(String xml) {
    final rows = <dynamic>[];
    final itemPattern = RegExp(r'<item\b[^>]*>(.*?)</item>', dotAll: true);
    final titlePattern = RegExp(r'<title>(.*?)</title>', dotAll: true);
    final datePattern = RegExp(r'<pubDate>(.*?)</pubDate>', dotAll: true);
    for (final match
        in itemPattern.allMatches(xml).take(AdviceConfig.newsMaxResults)) {
      final item = match.group(1)!;
      final title = titlePattern
          .firstMatch(item)
          ?.group(1)
          ?.replaceAll('<![CDATA[', '')
          .replaceAll(']]>', '')
          .replaceAll('&amp;', '&')
          .trim();
      final pubDate = datePattern.firstMatch(item)?.group(1)?.trim();
      if (title == null || pubDate == null) continue;
      try {
        final date = HttpDate.parse(pubDate.replaceAll('+0000', 'GMT')).toUtc();
        rows.add({'title': title, 'publishedDate': date.toIso8601String()});
      } catch (_) {
        /* Ignore malformed items. */
      }
    }
    return rows;
  }

  void close() => _client.close(force: true);
}
