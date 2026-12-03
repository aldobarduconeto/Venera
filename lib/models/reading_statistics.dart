class ReadingDayStatistics {
  const ReadingDayStatistics({
    required this.date,
    required this.pages,
    required this.books,
  });

  final DateTime date;
  final int pages;
  final int books;
}

class ReadingBookStatistics {
  const ReadingBookStatistics({
    required this.id,
    required this.sourceType,
    required this.title,
    required this.pages,
  });

  final String id;
  final int sourceType;
  final String title;
  final int pages;
}

class ReadingStatistics {
  const ReadingStatistics({
    required this.days,
    required this.booksRead,
    required this.topBooks,
    required this.currentStreak,
    required this.longestStreak,
  });

  final List<ReadingDayStatistics> days;
  final int booksRead;
  final List<ReadingBookStatistics> topBooks;
  final int currentStreak;
  final int longestStreak;

  int get pagesRead => days.fold(0, (total, day) => total + day.pages);

  int get activeDays => days.where((day) => day.pages > 0).length;
}
