import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ffi' as ffi;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ChangeNotifier;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/image_provider/image_favorites_provider.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/models/reading_statistics.dart';
import 'package:venera/utils/channel.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/translations.dart';

import 'app.dart';
import 'consts.dart';

part "image_favorites.dart";

typedef HistoryType = ComicType;

abstract mixin class HistoryMixin {
  String get title;

  String? get subTitle;

  String get cover;

  String get id;

  int? get maxPage => null;

  HistoryType get historyType;
}

class History implements Comic {
  HistoryType type;

  DateTime time;

  @override
  String title;

  @override
  String subtitle;

  @override
  String cover;

  /// index of chapters. 1-based.
  int ep;

  /// index of pages. 1-based.
  int page;

  /// index of chapter groups. 1-based.
  /// If [group] is not null, [ep] is the index of chapter in the group.
  int? group;

  @override
  String id;

  /// readEpisode is a set of episode numbers that have been read.
  /// For normal chapters, it is a set of chapter numbers.
  /// For grouped chapters, it is a set of strings in the format of "group_number-chapter_number".
  /// 1-based.
  Set<String> readEpisode;

  @override
  int? maxPage;

  History.fromModel({
    required HistoryMixin model,
    required this.ep,
    required this.page,
    this.group,
    Set<String>? readChapters,
    DateTime? time,
  }) : type = model.historyType,
       title = model.title,
       subtitle = model.subTitle ?? '',
       cover = model.cover,
       id = model.id,
       readEpisode = readChapters ?? <String>{},
       time = time ?? DateTime.now();

  History.fromMap(Map<String, dynamic> map)
    : type = HistoryType(map["type"]),
      time = DateTime.fromMillisecondsSinceEpoch(map["time"]),
      title = map["title"],
      subtitle = map["subtitle"],
      cover = map["cover"],
      ep = map["ep"],
      page = map["page"],
      id = map["id"],
      readEpisode = Set<String>.from(
        (map["readEpisode"] as List<dynamic>?)?.toSet() ?? const <String>{},
      ),
      maxPage = map["max_page"],
      group = map["chapter_group"] ?? map["group"];

  @override
  String toString() {
    return 'History{type: $type, time: $time, title: $title, subtitle: $subtitle, cover: $cover, ep: $ep, page: $page, id: $id}';
  }

  History.fromRow(Row row)
    : type = HistoryType(row["type"]),
      time = DateTime.fromMillisecondsSinceEpoch(row["time"]),
      title = row["title"],
      subtitle = row["subtitle"],
      cover = row["cover"],
      ep = row["ep"],
      page = row["page"],
      id = row["id"],
      readEpisode = Set<String>.from(
        (row["readEpisode"] as String)
            .split(',')
            .where((element) => element != ""),
      ),
      maxPage = row["max_page"],
      group = row["chapter_group"];

  @override
  bool operator ==(Object other) {
    return other is History && type == other.type && id == other.id;
  }

  @override
  int get hashCode => Object.hash(id, type);

  @override
  String get description {
    var res = "";
    if (group != null) {
      res += "${"Group @group".tlParams({"group": group!})} - ";
    }
    if (ep >= 1) {
      res += "Chapter @ep".tlParams({"ep": ep});
    }
    if (page >= 1) {
      if (ep >= 1) {
        res += " - ";
      }
      res += "Page @page".tlParams({"page": page});
    }
    return res;
  }

  @override
  String? get favoriteId => null;

  @override
  String? get language => null;

  @override
  String get sourceKey => type == ComicType.local
      ? 'local'
      : type.comicSource?.key ?? "Unknown:${type.value}";

  @override
  double? get stars => null;

  @override
  List<String>? get tags => null;

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": type.value,
      "time": time.millisecondsSinceEpoch,
      "title": title,
      "subtitle": subtitle,
      "cover": cover,
      "ep": ep,
      "page": page,
      "group": group,
      "id": id,
      "readEpisode": readEpisode.toList(),
      "max_page": maxPage,
    };
  }
}

class ReadingBookmark {
  const ReadingBookmark({
    required this.id,
    required this.comicId,
    required this.sourceKey,
    required this.title,
    required this.chapter,
    required this.chapterGroup,
    required this.page,
    required this.note,
    required this.createdAt,
  });

  final int id;
  final String comicId;
  final String sourceKey;
  final String title;
  final int chapter;
  final int? chapterGroup;
  final int page;
  final String note;
  final DateTime createdAt;

  factory ReadingBookmark.fromRow(Row row) => ReadingBookmark(
    id: row['id'] as int,
    comicId: row['comic_id'] as String,
    sourceKey: row['source_key'] as String,
    title: row['title'] as String,
    chapter: row['chapter'] as int,
    chapterGroup: (row['chapter_group'] as int) == 0
        ? null
        : row['chapter_group'] as int,
    page: row['page'] as int,
    note: row['note'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
  );
}

class HistoryManager with ChangeNotifier {
  static HistoryManager? cache;

  HistoryManager.create();

  factory HistoryManager() =>
      cache == null ? (cache = HistoryManager.create()) : cache!;

  late Database _db;

  int get length => _db.select("select count(*) from history;").first[0] as int;

  /// Cache of history ids. Improve the performance of find operation.
  Map<String, bool>? _cachedHistoryIds;

  /// Cache records recently modified by the app. Improve the performance of listeners.
  final cachedHistories = <String, History>{};

  bool isInitialized = false;

  Future<void> init() async {
    if (isInitialized) {
      return;
    }
    _db = sqlite3.open("${App.dataPath}/history.db");

    _db.execute("""
        create table if not exists history  (
          id text primary key,
          title text,
          subtitle text,
          cover text,
          time int,
          type int,
          ep int,
          page int,
          readEpisode text,
          max_page int,
          chapter_group int
        );
      """);

    var columns = _db.select("PRAGMA table_info(history);");
    if (!columns.any((element) => element["name"] == "chapter_group")) {
      _db.execute("alter table history add column chapter_group int;");
    }

    _db.execute("""
      create table if not exists reading_pages (
        date_key text not null,
        comic_id text not null,
        source_type int not null,
        chapter_key text not null,
        page_index int not null,
        title text not null,
        primary key (date_key, comic_id, source_type, chapter_key, page_index)
      );
    """);
    _db.execute(
      'create index if not exists reading_pages_date on reading_pages(date_key);',
    );
    _db.execute("""
      create table if not exists reading_bookmarks (
        id integer primary key autoincrement,
        comic_id text not null,
        source_key text not null,
        title text not null,
        chapter int not null,
        chapter_group int not null default 0,
        page int not null,
        note text not null default '',
        created_at int not null,
        unique (comic_id, source_key, chapter, chapter_group, page)
      );
    """);

    notifyListeners();
    ImageFavoriteManager().init();
    isInitialized = true;
  }

  static const _insertHistorySql = """
        insert or replace into history (id, title, subtitle, cover, time, type, ep, page, readEpisode, max_page, chapter_group)
        values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      """;

  static Future<void> _addHistoryAsync(int dbAddr, History newItem) {
    return Isolate.run(() {
      var db = sqlite3.fromPointer(ffi.Pointer.fromAddress(dbAddr));
      db.execute(_insertHistorySql, [
        newItem.id,
        newItem.title,
        newItem.subtitle,
        newItem.cover,
        newItem.time.millisecondsSinceEpoch,
        newItem.type.value,
        newItem.ep,
        newItem.page,
        newItem.readEpisode.join(','),
        newItem.maxPage,
        newItem.group,
      ]);
    });
  }

  bool _haveAsyncTask = false;

  /// Create a isolate to add history to prevent blocking the UI thread.
  Future<void> addHistoryAsync(History newItem) async {
    while (_haveAsyncTask) {
      await Future.delayed(Duration(milliseconds: 20));
    }

    _haveAsyncTask = true;
    try {
      await _addHistoryAsync(_db.handle.address, newItem);
      if (_cachedHistoryIds == null) {
        updateCache();
      } else {
        _cachedHistoryIds![newItem.id] = true;
      }
      cachedHistories[newItem.id] = newItem;
      if (cachedHistories.length > 10) {
        cachedHistories.remove(cachedHistories.keys.first);
      }
      notifyListeners();
    } finally {
      _haveAsyncTask = false;
    }
  }

  /// add history. if exists, update time.
  ///
  /// This function would be called when user start reading.
  void addHistory(History newItem) {
    _db.execute(_insertHistorySql, [
      newItem.id,
      newItem.title,
      newItem.subtitle,
      newItem.cover,
      newItem.time.millisecondsSinceEpoch,
      newItem.type.value,
      newItem.ep,
      newItem.page,
      newItem.readEpisode.join(','),
      newItem.maxPage,
      newItem.group,
    ]);
    if (_cachedHistoryIds == null) {
      updateCache();
    } else {
      _cachedHistoryIds![newItem.id] = true;
    }
    cachedHistories[newItem.id] = newItem;
    if (cachedHistories.length > 10) {
      cachedHistories.remove(cachedHistories.keys.first);
    }
    notifyListeners();
  }

  void clearHistory() {
    _db.execute("delete from history;");
    updateCache();
    notifyListeners();
  }

  void clearUnfavoritedHistory() {
    _db.execute('BEGIN TRANSACTION;');
    try {
      final idAndTypes = _db.select("""
      select id, type from history;
    """);
      for (var element in idAndTypes) {
        final id = element["id"] as String;
        final type = ComicType(element["type"] as int);
        if (!LocalFavoritesManager().isExist(id, type)) {
          _db.execute(
            """
          delete from history
          where id == ? and type == ?;
        """,
            [id, type.value],
          );
        }
      }
      _db.execute('COMMIT;');
    } catch (e) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    updateCache();
    notifyListeners();
  }

  void remove(String id, ComicType type) async {
    _db.execute(
      """
      delete from history
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    updateCache();
    notifyListeners();
  }

  void updateCache() {
    _cachedHistoryIds = {};
    var res = _db.select("""
        select id from history;
      """);
    for (var element in res) {
      _cachedHistoryIds![element["id"] as String] = true;
    }
    for (var key in cachedHistories.keys.toList()) {
      if (!_cachedHistoryIds!.containsKey(key)) {
        cachedHistories.remove(key);
      }
    }
  }

  History? find(String id, ComicType type) {
    if (_cachedHistoryIds == null) {
      updateCache();
    }
    if (!_cachedHistoryIds!.containsKey(id)) {
      return null;
    }
    if (cachedHistories.containsKey(id)) {
      return cachedHistories[id];
    }

    var res = _db.select(
      """
      select * from history
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    if (res.isEmpty) {
      return null;
    }
    return History.fromRow(res.first);
  }

  List<History> getAll() {
    var res = _db.select("""
      select * from history
      order by time DESC;
    """);
    return res.map((element) => History.fromRow(element)).toList();
  }

  /// 获取最近阅读的漫画
  List<History> getRecent() {
    var res = _db.select("""
      select * from history
      order by time DESC
      limit 20;
    """);
    return res.map((element) => History.fromRow(element)).toList();
  }

  /// 获取历史记录的数量
  int count() {
    var res = _db.select("""
      select count(*) from history;
    """);
    return res.first[0] as int;
  }

  List<ReadingBookmark> getReadingBookmarks() {
    return _db
        .select('select * from reading_bookmarks order by created_at desc;')
        .map(ReadingBookmark.fromRow)
        .toList();
  }

  bool hasReadingBookmark({
    required String comicId,
    required String sourceKey,
    required int chapter,
    required int? chapterGroup,
    required int page,
  }) {
    return _db
        .select(
          """
      select id from reading_bookmarks
      where comic_id = ? and source_key = ? and chapter = ?
        and chapter_group = ? and page = ?;
    """,
          [comicId, sourceKey, chapter, chapterGroup ?? 0, page],
        )
        .isNotEmpty;
  }

  void addReadingBookmark({
    required String comicId,
    required String sourceKey,
    required String title,
    required int chapter,
    required int? chapterGroup,
    required int page,
    required String note,
  }) {
    _db.execute(
      """
      insert or ignore into reading_bookmarks
        (comic_id, source_key, title, chapter, chapter_group, page, note, created_at)
      values (?, ?, ?, ?, ?, ?, ?, ?);
    """,
      [
        comicId,
        sourceKey,
        title,
        chapter,
        chapterGroup ?? 0,
        page,
        note,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    notifyListeners();
  }

  void removeReadingBookmark(int id) {
    _db.execute('delete from reading_bookmarks where id = ?;', [id]);
    notifyListeners();
  }

  void updateReadingBookmarkNote(int id, String note) {
    _db.execute('update reading_bookmarks set note = ? where id = ?;', [
      note,
      id,
    ]);
    notifyListeners();
  }

  String _readingDateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Stores each comic page once per local calendar day.
  void recordReadPages({
    required String id,
    required int sourceType,
    required String title,
    required String chapterKey,
    required Iterable<int> pageNumbers,
  }) {
    if (!isInitialized) return;
    final dateKey = _readingDateKey(DateTime.now());
    _db.execute('BEGIN TRANSACTION;');
    try {
      for (final page in pageNumbers.toSet()) {
        if (page < 1) continue;
        _db.execute(
          """
          insert or ignore into reading_pages
            (date_key, comic_id, source_type, chapter_key, page_index, title)
          values (?, ?, ?, ?, ?, ?);
        """,
          [dateKey, id, sourceType, chapterKey, page, title],
        );
      }
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  ReadingStatistics getReadingStatistics({
    required DateTime start,
    required DateTime end,
  }) {
    final firstDay = DateTime.utc(start.year, start.month, start.day);
    final lastDay = DateTime.utc(end.year, end.month, end.day);
    final from = _readingDateKey(firstDay);
    final to = _readingDateKey(lastDay);
    final dailyRows = _db.select(
      """
      select date_key, count(*) as pages,
        count(distinct cast(source_type as text) || ':' || comic_id) as books
      from reading_pages
      where date_key between ? and ?
      group by date_key
      order by date_key;
    """,
      [from, to],
    );
    final daily = {
      for (final row in dailyRows)
        row['date_key'] as String: ReadingDayStatistics(
          date: DateTime.parse(row['date_key'] as String),
          pages: row['pages'] as int,
          books: row['books'] as int,
        ),
    };
    final books =
        _db
                .select(
                  """
      select count(distinct cast(source_type as text) || ':' || comic_id)
        as books
      from reading_pages
      where date_key between ? and ?;
    """,
                  [from, to],
                )
                .first['books']
            as int;
    final topBookRows = _db.select(
      """
      select comic_id, source_type, title, count(*) as pages
      from reading_pages
      where date_key between ? and ?
      group by comic_id, source_type
      order by pages desc, title collate nocase asc
      limit 5;
    """,
      [from, to],
    );
    final topBooks = topBookRows
        .map(
          (row) => ReadingBookStatistics(
            id: row['comic_id'] as String,
            sourceType: row['source_type'] as int,
            title: row['title'] as String,
            pages: row['pages'] as int,
          ),
        )
        .toList();

    final activityDates = _db
        .select(
          'select distinct date_key from reading_pages order by date_key;',
        )
        .map((row) => DateTime.parse(row['date_key'] as String))
        .toList();
    var longestStreak = 0;
    var streak = 0;
    DateTime? previous;
    for (final date in activityDates) {
      streak =
          previous != null &&
              DateTime.utc(date.year, date.month, date.day)
                      .difference(
                        DateTime.utc(
                          previous.year,
                          previous.month,
                          previous.day,
                        ),
                      )
                      .inDays ==
                  1
          ? streak + 1
          : 1;
      if (streak > longestStreak) longestStreak = streak;
      previous = date;
    }
    final today = DateTime.now();
    final todayKey = _readingDateKey(today);
    final yesterdayKey = _readingDateKey(
      today.subtract(const Duration(days: 1)),
    );
    final hasToday = activityDates.any(
      (date) => _readingDateKey(date) == todayKey,
    );
    final hasYesterday = activityDates.any(
      (date) => _readingDateKey(date) == yesterdayKey,
    );
    var currentStreak = 0;
    if (hasToday || hasYesterday) {
      var expected = DateTime(today.year, today.month, today.day);
      if (!hasToday) expected = expected.subtract(const Duration(days: 1));
      final activityKeys = activityDates.map(_readingDateKey).toSet();
      while (activityKeys.contains(_readingDateKey(expected))) {
        currentStreak++;
        expected = expected.subtract(const Duration(days: 1));
      }
    }

    final dayCount = lastDay.difference(firstDay).inDays + 1;
    final days = List.generate(dayCount, (index) {
      final date = firstDay.add(Duration(days: index));
      return daily[_readingDateKey(date)] ??
          ReadingDayStatistics(date: date, pages: 0, books: 0);
    });
    return ReadingStatistics(
      days: days,
      booksRead: books,
      topBooks: topBooks,
      currentStreak: currentStreak,
      longestStreak: longestStreak,
    );
  }

  void close() {
    isInitialized = false;
    _db.close();
  }

  void batchDeleteHistories(List<ComicID> histories) {
    if (histories.isEmpty) return;
    _db.execute('BEGIN TRANSACTION;');
    try {
      for (var history in histories) {
        _db.execute(
          """
          delete from history
          where id == ? and type == ?;
        """,
          [history.id, history.type.value],
        );
      }
      _db.execute('COMMIT;');
    } catch (e) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    updateCache();
    notifyListeners();
  }

  /// Refresh history info from comic source.
  /// Fetches the latest cover, title and subtitle from the source.
  /// Keeps the reading progress (ep, page, etc.).
  Future<bool> refreshHistoryInfo(History history) async {
    if (history.sourceKey == 'local') {
      // Local comics don't need refresh
      return false;
    }

    return await _refreshSingleHistory(history);
  }

  /// Internal method to refresh a single history
  /// Retries up to 3 times on failure with 2 second delay between retries
  Future<bool> _refreshSingleHistory(History history) async {
    var comicSource = ComicSource.find(history.sourceKey);
    if (comicSource == null || comicSource.loadComicInfo == null) {
      return false;
    }

    int retries = 3;
    while (true) {
      try {
        var res = await comicSource.loadComicInfo!(history.id);
        if (res.error) {
          await Future.delayed(const Duration(seconds: 2));
          retries--;
          if (retries == 0) {
            return false;
          }
          continue;
        }

        var comicDetails = res.data;
        // Update history info while keeping reading progress
        var updatedHistory = History.fromMap({
          'type': history.type.value,
          'time': history.time.millisecondsSinceEpoch,
          'title': comicDetails.title,
          'subtitle': comicDetails.subTitle ?? '',
          'cover': comicDetails.cover,
          'ep': history.ep,
          'page': history.page,
          'id': history.id,
          'readEpisode': history.readEpisode.toList(),
          'max_page': history.maxPage,
        });
        updatedHistory.group = history.group;

        addHistory(updatedHistory);
        return true;
      } catch (e, s) {
        Log.error("History", "Exception while refreshing history info: $e\n$s");
        await Future.delayed(const Duration(seconds: 2));
        retries--;
        if (retries == 0) {
          return false;
        }
      }
    }
  }

  /// Refresh all histories from comic sources.
  /// Returns a stream with progress updates.
  /// From e0ea449c.
  Stream<RefreshProgress> refreshAllHistoriesStream() {
    var canceled = false;
    final channel = Channel<History>(10);
    final controller = StreamController<RefreshProgress>(
      onCancel: () {
        canceled = true;
        channel.close();
      },
    );
    _refreshAllHistoriesBase(controller, channel, () => canceled);
    return controller.stream;
  }

  void _refreshAllHistoriesBase(
    StreamController<RefreshProgress> controller,
    Channel<History> channel,
    bool Function() isCanceled,
  ) async {
    var histories = getAll();
    int total = histories.length;
    int current = 0;
    int success = 0;
    int failed = 0;
    int skipped = 0;

    controller.add(RefreshProgress(total, current, success, failed, skipped));

    var historiesToRefresh = <History>[];
    for (var history in histories) {
      if (isCanceled()) break;
      if (history.sourceKey == 'local') {
        skipped++;
        current++;
        controller.add(
          RefreshProgress(total, current, success, failed, skipped),
        );
        continue;
      }
      historiesToRefresh.add(history);
    }

    total = historiesToRefresh.length;
    current = 0;
    controller.add(RefreshProgress(total, current, success, failed, skipped));

    () async {
      var c = 0;
      for (var history in historiesToRefresh) {
        if (isCanceled()) break;
        await channel.push(history);
        if (isCanceled()) break;
        c++;
        if (c % 5 == 0) {
          var delay = c % 100 + 1;
          if (delay > 10) {
            delay = 10;
          }
          await Future.delayed(Duration(seconds: delay));
        }
      }
      channel.close();
    }();

    var updateFutures = <Future>[];
    for (var i = 0; i < 5; i++) {
      var f = () async {
        while (!isCanceled()) {
          var history = await channel.pop();
          if (history == null || isCanceled()) {
            break;
          }
          var result = await _refreshSingleHistory(history);
          current++;
          if (result) {
            success++;
          } else {
            failed++;
          }
          if (!isCanceled()) {
            controller.add(
              RefreshProgress(total, current, success, failed, skipped),
            );
          }
        }
      }();
      updateFutures.add(f);
    }

    await Future.wait(updateFutures);

    notifyListeners();
    channel.close();
    if (!controller.isClosed) controller.close();
  }
}

class RefreshProgress {
  final int total;
  final int current;
  final int success;
  final int failed;
  final int skipped;

  RefreshProgress(
    this.total,
    this.current,
    this.success,
    this.failed,
    this.skipped,
  );
}
