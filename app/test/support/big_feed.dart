// A feed of many items, for the tests of large feeds (D43).

/// A feed of [count] items; item `i` is published `i` days after 2020 (so the
/// feed is oldest first).
String feedOf(int count, {String title = 'Big show'}) {
  final items = StringBuffer();
  for (var i = 0; i < count; i++) {
    final day = (i % 28 + 1).toString().padLeft(2, '0');
    final month = (i ~/ 28 % 12 + 1).toString().padLeft(2, '0');
    final year = 2000 + i ~/ 336;
    items.write(
      '<item><title>Ep $i</title><guid>g$i</guid>'
      '<enclosure url="https://cdn.example.com/$i.mp3" type="audio/mpeg"/>'
      '<pubDate>${_date(year, int.parse(month), int.parse(day))}</pubDate>'
      '</item>',
    );
  }
  return '<?xml version="1.0"?><rss version="2.0"><channel>'
      '<title>$title</title>$items</channel></rss>';
}

String _date(int y, int m, int d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '01 ${months[m - 1]} $y 00:00:00 +0000'.replaceFirst(
    '01',
    d.toString().padLeft(2, '0'),
  );
}
