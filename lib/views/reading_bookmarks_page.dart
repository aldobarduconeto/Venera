import 'package:material_ui/material_ui.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/views/reader/reader.dart';

class ReadingBookmarksPage extends StatefulWidget {
  const ReadingBookmarksPage({super.key});

  @override
  State<ReadingBookmarksPage> createState() => _ReadingBookmarksPageState();
}

class _ReadingBookmarksPageState extends State<ReadingBookmarksPage> {
  final searchController = TextEditingController();
  var searchQuery = '';
  var bookmarks = HistoryManager().getReadingBookmarks();

  @override
  void initState() {
    super.initState();
    HistoryManager().addListener(_refresh);
  }

  @override
  void dispose() {
    HistoryManager().removeListener(_refresh);
    searchController.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() => bookmarks = HistoryManager().getReadingBookmarks());
  }

  List<ReadingBookmark> get visibleBookmarks {
    final query = searchQuery.trim().toLowerCase();
    if (query.isEmpty) return bookmarks;
    return bookmarks
        .where((bookmark) =>
            bookmark.title.toLowerCase().contains(query) ||
            bookmark.note.toLowerCase().contains(query))
        .toList();
  }

  Future<void> _editNote(ReadingBookmark bookmark) async {
    final controller = TextEditingController(text: bookmark.note);
    final note = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Bookmark note'.tl),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(hintText: 'Add a note'.tl),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text('Save'.tl),
          ),
        ],
      ),
    );
    controller.dispose();
    if (note == null) return;
    HistoryManager().updateReadingBookmarkNote(bookmark.id, note);
  }

  void _openBookmark(ReadingBookmark bookmark) {
    context.to(
      () => ReaderWithLoading(
        id: bookmark.comicId,
        sourceKey: bookmark.sourceKey,
        initialEp: bookmark.chapter,
        initialChapterGroup: bookmark.chapterGroup,
        initialPage: bookmark.page,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = visibleBookmarks;
    return Scaffold(
      appBar: AppBar(title: Text('Reading bookmarks'.tl)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              controller: searchController,
              onChanged: (value) => setState(() => searchQuery = value),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search bookmarks'.tl,
                border: const OutlineInputBorder(),
                suffixIcon: searchQuery.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          searchController.clear();
                          setState(() => searchQuery = '');
                        },
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(bookmarks.isEmpty
                        ? 'Save a page from the reader to find it here.'.tl
                        : 'No matching bookmarks'.tl),
                  )
                : ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final bookmark = visible[index];
                      final source = ComicSource.find(bookmark.sourceKey);
                      final chapter = bookmark.chapterGroup == null
                          ? 'Chapter @chapter'.tlParams(
                              {'chapter': bookmark.chapter},
                            )
                          : 'Group @group · Chapter @chapter'.tlParams({
                              'group': bookmark.chapterGroup!,
                              'chapter': bookmark.chapter,
                            });
                      return ListTile(
                        leading: const Icon(Icons.bookmark),
                        title: Text(bookmark.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text([
                          '${source?.name ?? bookmark.sourceKey} · $chapter · ${'Page @page'.tlParams({'page': bookmark.page})}',
                          if (bookmark.note.isNotEmpty) bookmark.note,
                        ].join('\n'), maxLines: 3, overflow: TextOverflow.ellipsis),
                        isThreeLine: bookmark.note.isNotEmpty,
                        onTap: () => _openBookmark(bookmark),
                        trailing: PopupMenuButton<String>(
                          onSelected: (action) {
                            if (action == 'note') {
                              _editNote(bookmark);
                            } else {
                              HistoryManager().removeReadingBookmark(bookmark.id);
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'note',
                              child: Text('Edit note'.tl),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Remove bookmark'.tl),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
