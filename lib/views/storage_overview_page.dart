import 'package:material_ui/material_ui.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

class _ComicStorageUsage {
  const _ComicStorageUsage({
    required this.title,
    required this.bytes,
    required this.files,
  });

  final String title;
  final int bytes;
  final int files;
}

class StorageOverviewPage extends StatefulWidget {
  const StorageOverviewPage({super.key});

  @override
  State<StorageOverviewPage> createState() => _StorageOverviewPageState();
}

class _StorageOverviewPageState extends State<StorageOverviewPage> {
  bool scanning = false;
  int libraryBytes = 0;
  int cacheBytes = 0;
  List<_ComicStorageUsage> largestComics = [];

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<_ComicStorageUsage> _measureComic(LocalComic comic) async {
    var bytes = 0;
    var files = 0;
    try {
      final directory = Directory(comic.baseDir);
      if (!await directory.exists()) {
        return _ComicStorageUsage(title: comic.title, bytes: 0, files: 0);
      }
      await for (final entity
          in directory.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        try {
          bytes += await entity.length();
          files++;
        } on FileSystemException {
          // A file can be removed while storage is being scanned.
        }
      }
    } on FileSystemException {
      // SAF and removable folders can become unavailable during the scan.
    }
    return _ComicStorageUsage(
      title: comic.title,
      bytes: bytes,
      files: files,
    );
  }

  Future<void> refresh() async {
    if (scanning) return;
    setState(() => scanning = true);
    try {
      final comics = LocalManager().getComics(LocalSortType.timeDesc);
      final usages = <_ComicStorageUsage>[];
      for (final comic in comics) {
        usages.add(await _measureComic(comic));
      }
      usages.sort((a, b) => b.bytes.compareTo(a.bytes));
      if (!mounted) return;
      setState(() {
        libraryBytes = usages.fold(0, (sum, item) => sum + item.bytes);
        cacheBytes = CacheManager().currentSize;
        largestComics = usages.take(5).toList();
      });
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Storage overview'.tl),
        actions: [
          IconButton(
            tooltip: 'Scan again'.tl,
            onPressed: scanning ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (scanning) const LinearProgressIndicator(),
          _UsageCard(
            icon: Icons.collections_bookmark_outlined,
            title: 'Downloaded comics'.tl,
            value: bytesToReadableString(libraryBytes),
          ),
          _UsageCard(
            icon: Icons.cached,
            title: 'Image and network cache'.tl,
            value: bytesToReadableString(cacheBytes),
          ),
          const SizedBox(height: 12),
          Text('Largest comics'.tl,
              style: Theme.of(context).textTheme.titleMedium),
          if (largestComics.isEmpty && !scanning)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text('No downloaded comics found.'.tl),
            ),
          for (final comic in largestComics)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(comic.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('@count files'.tlParams({'count': comic.files})),
              trailing: Text(bytesToReadableString(comic.bytes)),
            ),
          if (!scanning)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Sizes are calculated by scanning downloaded files.'.tl,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

class _UsageCard extends StatelessWidget {
  const _UsageCard({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        trailing: Text(value,
            style: Theme.of(context).textTheme.titleMedium),
      ),
    );
  }
}
