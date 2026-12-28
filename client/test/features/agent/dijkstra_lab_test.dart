import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/dijkstra_lab.dart';

void main() {
  test('只揭晓当前步，猜错不改变算法，回退可重新预测', () {
    final lab = DijkstraLab();
    expect(lab.frame.settled, {'A'});
    expect(lab.frame.pathTo('F'), isEmpty);
    expect(lab.frame.distance['B'], 6);
    final start = lab.frame;
    lab.predict('A');
    expect(lab.guess, isNull);
    lab.predict('B');
    expect(lab.frame, same(start));
    lab.advance();
    expect(lab.frame.correct, isFalse);
    expect(lab.frame.node, 'C');
    expect(lab.frame.before['B'], 6);
    expect(lab.frame.distance['B'], 3);
    expect(lab.frame.improved, unorderedEquals(['B', 'D', 'E']));
    expect(lab.frame.pathTo('B').join(), 'ACB');
    lab.back();
    expect(lab.frame, same(start));
    expect(lab.guess, isNull);
    lab.predict('C');
    lab.advance();
    expect(lab.frame.correct, isTrue);
    expect(lab.frame.node, 'C');
  });

  test('并列时两个猜法都正确，零权边也不会导致路径成环', () {
    for (final choice in ['B', 'C']) {
      final lab = DijkstraLab()
        ..setWeight('AB', 0)
        ..setWeight('AC', 0)
        ..setWeight('BC', 0)
        ..predict(choice)
        ..advance();
      expect(lab.frame.candidates, {'B', 'C'});
      expect(lab.frame.node, choice);
      expect(lab.frame.correct, isTrue);
      for (var i = 0; i < 5; i++) {
        lab.advance();
      }
      expect(lab.step, 6);
      expect(lab.frame.distance['F'], 6);
      expect(lab.frame.pathTo('F').join(), 'ABDF');
    }
  });

  test('换权重清空旧记录，重来保留新图，还原重新使用示例图', () {
    final lab = DijkstraLab();
    String finish() {
      final order = StringBuffer(lab.frame.node);
      while (!lab.done) {
        lab.advance();
        order.write(lab.frame.node);
      }
      return order.toString();
    }

    expect(finish(), 'ACBDEF');
    expect(lab.frame.pathTo('F').join(), 'ACBDF');
    expect(lab.frame.distance['F'], 9);
    lab.setWeight('AB', 1);
    lab.back();
    expect(lab.step, 1);
    expect(finish(), 'ABCDEF');
    expect(lab.frame.pathTo('F').join(), 'ABDF');
    expect(lab.frame.distance['F'], 7);
    lab.restart();
    expect(lab.frame.distance['B'], 1);
    lab.predict('B');
    lab.reset();
    expect(lab.guess, isNull);
    expect(lab.frame.distance['B'], 6);
    expect(() => lab.setWeight('AB', -1), throwsRangeError);
  });
}
