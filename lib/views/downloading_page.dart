import 'package:material_ui/material_ui.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/services/network/download.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

class DownloadingPage extends StatefulWidget {
  const DownloadingPage({super.key});

  @override
  State<DownloadingPage> createState() => _DownloadingPageState();
}

class _DownloadingPageState extends State<DownloadingPage> {
  DownloadTask? firstTask;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    firstTask = LocalManager().downloadingTasks.firstOrNull;
    firstTask?.addListener(update);
  }

  @override
  void initState() {
    LocalManager().addListener(update);
    super.initState();
  }

  @override
  void dispose() {
    LocalManager().removeListener(update);
    firstTask?.removeListener(update);
    super.dispose();
  }

  void update() {
    var currentFirstTask = LocalManager().downloadingTasks.firstOrNull;
    if (currentFirstTask != firstTask) {
      firstTask?.removeListener(update);
      firstTask = currentFirstTask;
      firstTask?.addListener(update);
    }
    if(mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopUpWidgetScaffold(
      title: "",
      body: ListView.builder(
        itemCount: LocalManager().downloadingTasks.length + 1,
        itemBuilder: (BuildContext context, int i) {
          if (i == 0) {
            return buildTop();
          }
          i--;

          return _DownloadTaskTile(
            key: ValueKey(LocalManager().downloadingTasks[i]),
            task: LocalManager().downloadingTasks[i],
          );
        },
      ),
    );
  }

  Widget buildTop() {
    final tasks = LocalManager().downloadingTasks;
    int speed = 0;
    if (tasks.isNotEmpty) {
      speed = tasks.first.speed;
    }
    var first = tasks.firstOrNull;
    final failedTasks = tasks.where((task) => task.isError).toList();
    final progress = tasks.isEmpty
        ? 0.0
        : tasks.fold<double>(0, (sum, task) => sum + task.progress) /
            tasks.length;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: context.colorScheme.outlineVariant,
            width: 0.6,
          ),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  first == null
                      ? 'No downloads'.tl
                      : first.isError
                          ? 'Error'.tl
                          : first.isPaused
                              ? 'Paused'.tl
                              : '${bytesToReadableString(speed)}/s',
                  style: ts.s16.bold,
                ),
              ),
              Text('@count queued'.tlParams({'count': tasks.length})),
              if (first?.isPaused == true && first?.isError != true)
                IconButton(
                  tooltip: 'Resume queue'.tl,
                  onPressed: first!.resume,
                  icon: const Icon(Icons.play_arrow),
                )
              else if (first != null && !first.isPaused)
                IconButton(
                  tooltip: 'Pause queue'.tl,
                  onPressed: first.pause,
                  icon: const Icon(Icons.pause),
                ),
              if (failedTasks.isNotEmpty)
                IconButton(
                  tooltip: 'Retry failed download'.tl,
                  onPressed: () {
                    final task = failedTasks.first;
                    if (tasks.first != task) {
                      LocalManager().moveToFirst(task);
                    }
                    task.resume();
                  },
                  icon: const Icon(Icons.refresh),
                ),
              if (tasks.isNotEmpty)
                IconButton(
                  tooltip: 'Cancel all downloads'.tl,
                  onPressed: _cancelAllDownloads,
                  icon: const Icon(Icons.clear_all),
                ),
            ],
          ).paddingHorizontal(8),
          if (tasks.isNotEmpty)
            LinearProgressIndicator(value: progress).paddingHorizontal(16),
        ],
      ),
    );
  }

  Future<void> _cancelAllDownloads() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel all downloads?'.tl),
        content: Text(
          'This will remove every download from the queue. Partially downloaded files will also be removed.'
              .tl,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Keep downloads'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Cancel all'.tl),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    for (final task in List<DownloadTask>.from(
      LocalManager().downloadingTasks,
    )) {
      task.cancel();
    }
  }
}

class _DownloadTaskTile extends StatefulWidget {
  const _DownloadTaskTile({required this.task, super.key});

  final DownloadTask task;

  @override
  State<_DownloadTaskTile> createState() => _DownloadTaskTileState();
}

class _DownloadTaskTileState extends State<_DownloadTaskTile> {
  late DownloadTask task;

  @override
  void initState() {
    task = widget.task;
    task.addListener(update);
    super.initState();
  }

  @override
  void dispose() {
    task.removeListener(update);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _DownloadTaskTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task != widget.task) {
      task.removeListener(update);
      task = widget.task;
      task.addListener(update);
    }
  }

  void update() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 136,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      child: Row(
        children: [
          Container(
            width: 82,
            height: double.infinity,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: context.colorScheme.primaryContainer,
            ),
            clipBehavior: Clip.antiAlias,
            child: widget.task.cover == null
                ? null
                : Image(
                    image: CachedImageProvider(widget.task.cover!),
                    filterQuality: FilterQuality.medium,
                    fit: BoxFit.cover,
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.task.title,
                        style: Theme.of(context).textTheme.bodyMedium,
                        maxLines: 2,
                      ),
                    ),
                    MenuButton(
                      entries: [
                        MenuEntry(
                          icon: Icons.close,
                          text: "Cancel".tl,
                          onClick: () {
                            widget.task.cancel();
                          },
                        ),
                        MenuEntry(
                          icon: Icons.vertical_align_top,
                          text: "Move To First".tl,
                          onClick: () {
                            LocalManager().moveToFirst(widget.task);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                const Spacer(),
                if (!widget.task.isPaused || widget.task.isError)
                  Text(
                    widget.task.message,
                    style: ts.s12,
                    maxLines: 3,
                  ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: widget.task.progress,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
