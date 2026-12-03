import 'package:venera/foundation/history.dart';
import 'package:venera/models/reading_statistics.dart';

class ReadingStatsService {
  const ReadingStatsService();

  ReadingStatistics load({required DateTime start, required DateTime end}) {
    return HistoryManager().getReadingStatistics(start: start, end: end);
  }

  void recordPageViews({
    required History history,
    required String chapterKey,
    required Iterable<int> pageNumbers,
  }) {
    HistoryManager().recordReadPages(
      id: history.id,
      sourceType: history.type.value,
      title: history.title,
      chapterKey: chapterKey,
      pageNumbers: pageNumbers,
    );
  }
}
