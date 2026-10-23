import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/beds/bed_board_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

void main() {
  test('load subscribes once, streams immutable snapshots and dispose cancels', () async {
    final repo = _Beds();
    addTearDown(repo.events.close);
    final vm = BedBoardViewModel(repo);
    expect(repo.watches, 0);
    expect(vm.state.board, isNull);
    vm.load();
    vm.load();
    expect(repo.watches, 1);
    expect(repo.events.hasListener, isTrue);
    final changed = Completer<void>();
    void onChange() {
      vm.removeListener(onChange);
      changed.complete();
    }
    vm.addListener(onChange);
    repo.events.add(const BedBoard([], 0, 0, 0));
    await changed.future;
    final before = vm.state;
    vm.setWard('ward-1');
    expect(before.wardFilter, isNull);
    expect(vm.state.wardFilter, 'ward-1');
    vm.setWard(null);
    expect(vm.state.wardFilter, isNull);
    expect(vm.state.board, isNotNull);
    vm.dispose();
    expect(repo.events.hasListener, isFalse);
    repo.events.add(const BedBoard([], 0, 0, 0));
  });
}

class _Beds implements IpdRepository {
  final events = StreamController<BedBoard>.broadcast();
  int watches = 0;
  @override
  Stream<BedBoard> watchBoard() {
    watches++;
    return events.stream;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
