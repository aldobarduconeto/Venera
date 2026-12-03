import 'package:material_ui/material_ui.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/models/reading_statistics.dart';
import 'package:venera/services/reading_stats_service.dart';
import 'package:venera/utils/translations.dart';

class ReadingStatisticsPage extends StatefulWidget {
  const ReadingStatisticsPage({super.key});

  @override
  State<ReadingStatisticsPage> createState() => _ReadingStatisticsPageState();
}

class _ReadingStatisticsPageState extends State<ReadingStatisticsPage> {
  static const _periods = <int, String>{
    1: 'Day',
    7: 'Week',
    30: 'Month',
    365: 'Year',
  };

  int period = 7;
  late ReadingStatistics statistics;

  int get dailyGoal =>
      ((appdata.settings['dailyReadingGoal'] as int?) ?? 20).clamp(5, 200);

  @override
  void initState() {
    super.initState();
    statistics = _loadStatistics();
  }

  ReadingStatistics _loadStatistics() {
    final today = DateTime.now();
    final end = DateTime.utc(today.year, today.month, today.day);
    final start = end.subtract(Duration(days: period - 1));
    return const ReadingStatsService().load(start: start, end: end);
  }

  void _changePeriod(int days) {
    setState(() {
      period = days;
      statistics = _loadStatistics();
    });
  }

  @override
  Widget build(BuildContext context) {
    final todayPages = statistics.days.isEmpty ? 0 : statistics.days.last.pages;
    final goalProgress = (todayPages / dailyGoal).clamp(0.0, 1.0).toDouble();
    return Scaffold(
      appBar: AppBar(title: Text('Reading statistics'.tl)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            'Reading stats start counting from this update.'.tl,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: _periods.entries.map((entry) {
              return ChoiceChip(
                label: Text(entry.value.tl),
                selected: period == entry.key,
                onSelected: (_) => _changePeriod(entry.key),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 10.0;
              final columns = constraints.maxWidth < 420 ? 2 : 3;
              final cardWidth =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  _MetricCard(
                    width: cardWidth,
                    icon: Icons.menu_book_outlined,
                    value: statistics.booksRead,
                    label: 'Books read'.tl,
                  ),
                  _MetricCard(
                    width: cardWidth,
                    icon: Icons.auto_stories_outlined,
                    value: statistics.pagesRead,
                    label: 'Pages read'.tl,
                  ),
                  _MetricCard(
                    width: cardWidth,
                    icon: Icons.event_available_outlined,
                    value: statistics.activeDays,
                    label: 'Reading days'.tl,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: 'Daily reading goal'.tl,
            trailing: IconButton(
              tooltip: 'Change goal'.tl,
              onPressed: _editGoal,
              icon: const Icon(Icons.edit_outlined),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('@pages of @goal pages today'.tlParams({
                  'pages': todayPages,
                  'goal': dailyGoal,
                })),
                const SizedBox(height: 10),
                LinearProgressIndicator(value: goalProgress, minHeight: 8),
                const SizedBox(height: 6),
                Text(goalProgress >= 1
                    ? 'Daily goal complete'.tl
                    : '${(goalProgress * 100).round()}%'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: 'Reading streak'.tl,
            child: Row(
              children: [
                Expanded(
                  child: _StreakMetric(
                    value: statistics.currentStreak,
                    label: 'Current days'.tl,
                  ),
                ),
                Expanded(
                  child: _StreakMetric(
                    value: statistics.longestStreak,
                    label: 'Best streak'.tl,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: 'Pages by day'.tl,
            child: _ActivityChart(days: statistics.days),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: 'Most read'.tl,
            child: statistics.topBooks.isEmpty
                ? Text('Your reading activity will appear here.'.tl)
                : Column(
                    children: [
                      for (var index = 0;
                          index < statistics.topBooks.length;
                          index++)
                        _TopBookRow(
                          rank: index + 1,
                          book: statistics.topBooks[index],
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required Widget child,
    Widget? trailing,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title,
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                if (trailing != null) trailing,
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }

  Future<void> _editGoal() async {
    var value = dailyGoal.clamp(5, 200).toDouble();
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Daily reading goal'.tl),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('@count pages'.tlParams({'count': value.round()})),
              Slider(
                value: value,
                min: 5,
                max: 200,
                divisions: 39,
                label: value.round().toString(),
                onChanged: (next) => setDialogState(() => value = next),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, value.round()),
              child: Text('Save'.tl),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    appdata.settings['dailyReadingGoal'] = selected;
    await appdata.saveData();
    setState(() {});
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.width,
    required this.icon,
    required this.value,
    required this.label,
  });

  final double width;
  final IconData icon;
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value.toString(),
                    style: Theme.of(context).textTheme.headlineSmall),
              ),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _StreakMetric extends StatelessWidget {
  const _StreakMetric({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$value', style: Theme.of(context).textTheme.headlineMedium),
        Text(label),
      ],
    );
  }
}

class _ActivityChart extends StatelessWidget {
  const _ActivityChart({required this.days});

  final List<ReadingDayStatistics> days;

  @override
  Widget build(BuildContext context) {
    final maxPages = days.fold<int>(
      1,
      (maxValue, day) => day.pages > maxValue ? day.pages : maxValue,
    );
    final compact = days.length > 30;
    final barWidth = compact ? 6.0 : days.length == 1 ? 64.0 : 22.0;
    return SizedBox(
      height: 152,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var index = 0; index < days.length; index++)
              Padding(
                padding: EdgeInsets.only(right: compact ? 3 : 6),
                child: SizedBox(
                  width: barWidth,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (!compact)
                        Text('${days[index].pages}',
                            style: Theme.of(context).textTheme.labelSmall),
                      const SizedBox(height: 4),
                      Tooltip(
                        message:
                            '${days[index].date.month}/${days[index].date.day}: ${days[index].pages}',
                        child: Container(
                          height: 84 * days[index].pages / maxPages + 3,
                          decoration: BoxDecoration(
                            color: days[index].pages == 0
                                ? Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest
                                : Theme.of(context).colorScheme.primary,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (compact)
                        OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: 0,
                          maxWidth: 44,
                          child: days[index].date.day == 1
                              ? Text(
                                  '${days[index].date.month}/${days[index].date.day}',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: Theme.of(context).textTheme.labelSmall,
                                )
                              : const SizedBox.shrink(),
                        )
                      else
                        Text(
                          '${days[index].date.day}',
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TopBookRow extends StatelessWidget {
  const _TopBookRow({required this.rank, required this.book});

  final int rank;
  final ReadingBookStatistics book;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(child: Text('$rank')),
      title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text('@count pages'.tlParams({'count': book.pages})),
    );
  }
}
