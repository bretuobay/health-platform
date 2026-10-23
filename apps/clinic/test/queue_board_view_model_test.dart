import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/queue/queue_board_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

void main() {
  test('load, service-point resubscribe and cancellation have explicit ownership', () async {
    final repo = _Queue();
    addTearDown(() async { for (final c in repo.events.values) { await c.close(); } });
    final vm = QueueBoardViewModel(repo);
    expect(repo.watches, 0);
    expect(vm.loading, isTrue);
    vm.load();
    vm.load();
    expect(repo.watches, 1);
    Future<void> board(String sp) async {
      final changed = Completer<void>();
      void onChange() {
        vm.removeListener(onChange);
        changed.complete();
      }
      vm.addListener(onChange);
      repo.events[sp]!.add(QueueBoard(sp, const [], const []));
      await changed.future;
    }
    await board('OPD-GEN');
    expect(vm.loading, isFalse);
    final previous = vm.state;
    vm.selectServicePoint('ANC');
    expect(previous.servicePoint, 'OPD-GEN');
    expect(previous.board, isNotNull);
    expect(vm.state.board, isNull);
    expect(repo.events['OPD-GEN']!.hasListener, isFalse);
    expect(repo.watches, 2);
    vm.selectServicePoint('ANC');
    expect(repo.watches, 2);
    await board('ANC');
    expect(vm.state.board!.servicePoint, 'ANC');
    expect(await vm.callNext('Room 1'), isA<Err<QueueToken>>());
    vm.dispose();
    expect(repo.events['ANC']!.hasListener, isFalse);
  });
}

class _Queue implements QueueRepository {
  final events = <String, StreamController<QueueBoard>>{};
  int watches = 0;
  @override
  Stream<QueueBoard> watchBoard(String servicePoint) {
    watches++;
    return (events[servicePoint] ??= StreamController<QueueBoard>.broadcast()).stream;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
