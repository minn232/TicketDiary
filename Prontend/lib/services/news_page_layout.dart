import '../models/news_model.dart';
import 'news_card_identity.dart';

class NewsPageEntry {
  const NewsPageEntry.news(this.news) : adPage = null;
  const NewsPageEntry.ad(this.adPage) : news = null;
  final NewsModel? news;
  final int? adPage;
}

/// Preserve all news in order. Only even-numbered pages (2, 4, ...) can have an
/// ad slot, and they must contain three real news cards. Slots are reserved
/// before loading so late or failed ads never shift news between pages.
List<List<NewsPageEntry>> buildNewsPages(
  List<NewsModel> ordered, {
  required bool reserveAdSlots,
}) {
  final pages = <List<NewsPageEntry>>[];
  var cursor = 0;
  while (cursor < ordered.length) {
    final page = pages.length;
    final showAd = page.isOdd && reserveAdSlots && ordered.length - cursor >= 3;
    final count = showAd ? 3 : 4;
    final news = ordered.skip(cursor).take(count).toList();
    pages.add([
      for (final item in news) NewsPageEntry.news(item),
      if (showAd) NewsPageEntry.ad(page),
    ]);
    cursor += news.length;
  }
  return pages;
}

int newsPageForKey(List<List<NewsPageEntry>> pages, String? key) {
  if (key == null) return -1;
  return pages.indexWhere(
    (page) => page.any(
      (entry) => entry.news != null && newsCardKey(entry.news!) == key,
    ),
  );
}
