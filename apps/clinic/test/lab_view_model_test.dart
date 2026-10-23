import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/lab/lab_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

void main() {
  test('explicit load, immutable snapshots and lab action outcomes', () async {
    final (w, _, _) = await seeded();
    final vm = LabViewModel(w.ops);
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.loaded, isFalse);
    expect(initial.items, isEmpty);
    final states = <LabState>[];
    vm.addListener(() => states.add(vm.state));
    await vm.load();
    expect(vm.state.loaded, isTrue);
    expect(vm.state.items, hasLength(2));
    expect(initial.items, isEmpty);
    expect(() => vm.state.items.clear(), throwsUnsupportedError);
    await vm.select(vm.state.items.firstWhere((i) => i.test == 'Full blood count'));
    expect(vm.state.report!.status, 'ordered');
    expect(await vm.collect(), startsWith('Sample collected. Label the tube L'));
    final id = vm.state.report!.lines.first.analyteId;
    final beforeDraft = vm.state;
    vm.setDraft(id, '5.8');
    expect(beforeDraft.drafts, isEmpty);
    expect(vm.state.drafts[id], '5.8');
    expect(() => vm.state.drafts[id] = '8', throwsUnsupportedError);
    for (final line in vm.state.report!.lines.skip(1)) {
      vm.setDraft(line.analyteId, '10');
    }
    expect(await vm.saveResults(), contains('CRITICAL'));
    expect(states.any((s) => s.busy), isTrue);
    expect(vm.state.busy, isFalse);
    expect(await vm.verify(), contains('verified'));
    expect(vm.state.report!.verified, isTrue);
    vm.clearSelection();
    expect(vm.state.selected, isNull);
    expect(vm.state.report, isNull);
  });

  test('an action stays busy until its refreshed worklist is published', () async {
    final (w, _, _) = await seeded();
    final repo = _SlowLab(w.ops);
    final vm = LabViewModel(repo);
    addTearDown(vm.dispose);
    await vm.load();
    await vm.select(vm.state.items.first);
    repo.pending = Completer<Result<List<LabWorkItem>>>();
    final collect = vm.collect();
    await repo.refreshStarted.future;
    expect(vm.state.busy, isTrue);
    repo.pending!.complete(await w.ops.worklist());
    expect(await collect, startsWith('Sample collected.'));
    expect(vm.state.busy, isFalse);
  });

  test('load failure is exposed without widgets', () async {
    final vm = LabViewModel(_UnavailableLab());
    addTearDown(vm.dispose);
    await vm.load();
    expect(vm.state.loaded, isTrue);
    expect(vm.state.failure, isA<NetworkFailure>());
  });
}

class _UnavailableLab implements LabRepository {
  @override
  Future<Result<List<LabWorkItem>>> worklist() async => const Err(NetworkFailure());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
class _SlowLab implements LabRepository {
  _SlowLab(this.delegate);
  final LabRepository delegate;
  Completer<Result<List<LabWorkItem>>>? pending;
  final refreshStarted = Completer<void>();
  @override
  Future<Result<List<LabWorkItem>>> worklist() {
    if (pending == null) return delegate.worklist();
    refreshStarted.complete();
    return pending!.future;
  }
  @override
  Future<Result<LabReport>> report(String id) => delegate.report(id);
  @override
  Future<Result<String>> collect(String id, {String specimen = 'blood'}) => delegate.collect(id, specimen: specimen);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
