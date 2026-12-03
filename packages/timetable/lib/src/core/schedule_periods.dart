const List<String> scheduleSectionStarts = <String>[
  '08:00',
  '08:55',
  '10:00',
  '10:55',
  '13:00',
  '13:55',
  '14:50',
  '15:45',
  '16:40',
  '17:35',
  '19:30',
  '20:25',
];

const List<String> scheduleSectionEnds = <String>[
  '08:45',
  '09:40',
  '10:45',
  '11:40',
  '13:45',
  '14:40',
  '15:35',
  '16:30',
  '17:25',
  '18:20',
  '20:15',
  '21:10',
];

String scheduleTimeText(int startSection, int endSection) {
  if (startSection < 1 ||
      endSection < startSection ||
      endSection > scheduleSectionEnds.length) {
    return '第$startSection-$endSection节';
  }
  return '${scheduleSectionStarts[startSection - 1]}-'
      '${scheduleSectionEnds[endSection - 1]}';
}
