import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class LabState {
  LabState({List<LabWorkItem> items = const [], this.selected, this.report,
      Map<String, String> drafts = const {}, this.failure, this.busy = false, this.loaded = false})
      : items = List.unmodifiable(items), drafts = Map.unmodifiable(drafts);

  final List<LabWorkItem> items;
  final LabWorkItem? selected;
  final LabReport? report;
  final Map<String, String> drafts;
  final Failure? failure;
  final bool busy, loaded;

  LabState copyWith({List<LabWorkItem>? items, LabWorkItem? selected, LabReport? report,
      Map<String, String>? drafts, Failure? failure, bool? busy, bool? loaded,
      bool clearSelection = false, bool clearReport = false, bool clearFailure = false}) => LabState(
        items: items ?? this.items, selected: clearSelection ? null : selected ?? this.selected,
        report: clearReport ? null : report ?? this.report, drafts: drafts ?? this.drafts,
        failure: clearFailure ? null : failure ?? this.failure, busy: busy ?? this.busy, loaded: loaded ?? this.loaded);
}

/// Lab bench: worklist → collect sample → enter results → verify (another person).
class LabViewModel extends ChangeNotifier {
  LabViewModel(this._lab);

  final LabRepository _lab;
  LabState _state = LabState();
  LabState get state => _state;
  void _emit(LabState state) { _state = state; notifyListeners(); }

  List<LabWorkItem> byStatus(String s) => state.items.where((i) => i.status == s).toList();

  Future<void> load() => refresh();

  Future<void> refresh({bool finishAction = false}) async {
    switch (await _lab.worklist()) {
      case Ok(:final value):
        _emit(state.copyWith(items: value, clearFailure: true, loaded: true, busy: finishAction ? false : null));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, loaded: true));
    }
  }

  Future<void> select(LabWorkItem i) async {
    _emit(state.copyWith(selected: i, clearReport: true, drafts: {}, clearFailure: true));
    await _reload();
  }

  void clearSelection() => _emit(state.copyWith(clearSelection: true, clearReport: true));

  Future<void> _reload() async {
    final id = state.selected?.orderId;
    if (id == null) return;
    if (await _lab.report(id) case Ok(:final value)) {
      final drafts = {...state.drafts};
      for (final l in value.lines) {
        if (l.value != null) drafts.putIfAbsent(l.analyteId, () => l.value!);
      }
      _emit(state.copyWith(report: value, drafts: drafts));
    }
  }

  void setDraft(String analyteId, String v) => _emit(state.copyWith(drafts: {...state.drafts, analyteId: v}));

  Future<String?> collect() => _act(() => _lab.collect(state.selected!.orderId),
      (value) => 'Sample collected. Label the tube $value');

  Future<String?> saveResults() => _act(() => _lab.enter(state.selected!.orderId, {
        for (final e in state.drafts.entries)
          if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
      }), (value) {
        final crit = value.where((l) => l.flag?.critical ?? false).length;
        return crit > 0 ? 'Saved. $crit CRITICAL value(s): the ordering doctor has been alerted by SMS' : 'Results saved';
      });

  Future<String?> verify() => _act(() => _lab.verify(state.selected!.orderId),
      (_) => 'Results verified and released to the doctor');

  Future<String?> _act<T>(Future<Result<T>> Function() call, String Function(T) message) async {
    _emit(state.copyWith(busy: true, clearFailure: true));
    String? outcome;
    switch (await call()) {
      case Ok(:final value):
        outcome = message(value);
      case Err(failure: final e):
        _emit(state.copyWith(failure: e));
    }
    await refresh(finishAction: true);
    if (state.selected != null) {
      _emit(state.copyWith(selected: state.items.where((i) => i.orderId == state.selected!.orderId).firstOrNull));
      await _reload();
    }
    return outcome;
  }
}
