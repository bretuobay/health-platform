import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// Lab bench: worklist → collect sample → enter results → verify (another person).
class LabViewModel extends ChangeNotifier {
  LabViewModel(this._lab) {
    refresh();
  }

  final LabRepository _lab;
  List<LabWorkItem> items = const [];
  LabWorkItem? selected;
  LabReport? report;
  final drafts = <String, String>{}; // analyteId → typed value
  Failure? failure;
  bool busy = false;
  String? toast;

  List<LabWorkItem> byStatus(String s) => items.where((i) => i.status == s).toList();

  Future<void> refresh() async {
    switch (await _lab.worklist()) {
      case Ok(:final value):
        items = value;
        failure = null;
      case Err(failure: final f):
        failure = f;
    }
    notifyListeners();
  }

  Future<void> select(LabWorkItem i) async {
    selected = i;
    report = null;
    drafts.clear();
    failure = null;
    notifyListeners();
    await _reload();
  }

  void clearSelection() {
    selected = null;
    report = null;
    notifyListeners();
  }

  Future<void> _reload() async {
    final id = selected?.orderId;
    if (id == null) return;
    if (await _lab.report(id) case Ok(:final value)) {
      report = value;
      for (final l in value.lines) {
        if (l.value != null) drafts.putIfAbsent(l.analyteId, () => l.value!);
      }
    }
    notifyListeners();
  }

  void setDraft(String analyteId, String v) {
    drafts[analyteId] = v;
    notifyListeners();
  }

  Future<void> collect() => _act(() async {
        final r = await _lab.collect(selected!.orderId);
        if (r case Ok(:final value)) toast = 'Sample collected. Label the tube $value';
        return r;
      });

  Future<void> saveResults() => _act(() async {
        final r = await _lab.enter(selected!.orderId, {
          for (final e in drafts.entries)
            if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
        });
        if (r case Ok(:final value)) {
          final crit = value.where((l) => l.flag?.critical ?? false).length;
          toast = crit > 0 ? 'Saved. $crit CRITICAL value(s): the ordering doctor has been alerted by SMS' : 'Results saved';
        }
        return r;
      });

  Future<void> verify() => _act(() async {
        final r = await _lab.verify(selected!.orderId);
        if (r is Ok) toast = 'Results verified and released to the doctor';
        return r;
      });

  Future<void> _act(Future<Result<Object?>> Function() f) async {
    busy = true;
    failure = null;
    notifyListeners();
    if (await f() case Err(failure: final e)) failure = e;
    busy = false;
    await refresh();
    if (selected != null) {
      selected = items.where((i) => i.orderId == selected!.orderId).firstOrNull ?? selected;
      await _reload();
    }
  }

  String? takeToast() {
    final t = toast;
    toast = null;
    return t;
  }
}
