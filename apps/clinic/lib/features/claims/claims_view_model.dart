import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

class ClaimsViewModel extends ChangeNotifier {
  ClaimsViewModel(this._claims, {DateTime Function()? clock}) : _now = clock ?? DateTime.now {
    refresh();
  }

  final ClaimsRepository _claims;
  final DateTime Function() _now;
  List<Claim> claims = const [];
  Map<String, String> reasons = const {};
  ClaimStatus? filter;
  Claim? selected;
  Failure? failure;
  bool busy = false;
  String? toast;
  String? lastExport;

  String get period => '${_now().year}-${_now().month.toString().padLeft(2, '0')}';
  int count(ClaimStatus s) => claims.where((c) => c.status == s).length;
  List<Claim> get visible => filter == null ? claims : claims.where((c) => c.status == filter).toList();
  Pesewas get readyTotal => Pesewas(claims.where((c) => c.status == ClaimStatus.ready).fold(0, (t, c) => t + c.total.value));

  Future<void> refresh() async {
    switch (await _claims.list()) {
      case Ok(value: (final cs, final rs)):
        claims = cs;
        reasons = rs;
        failure = null;
        if (selected != null) selected = cs.where((c) => c.id == selected!.id).firstOrNull;
      case Err(failure: final f):
        failure = f;
    }
    notifyListeners();
  }

  void setFilter(ClaimStatus? s) {
    filter = s;
    notifyListeners();
  }

  void select(Claim c) {
    selected = c;
    notifyListeners();
  }

  void clearSelection() {
    selected = null;
    notifyListeners();
  }

  Future<void> revalidate() => _act(() async {
        final r = await _claims.revalidate(selected!.id);
        if (r case Ok(:final value)) toast = value.issues.isEmpty ? 'Claim is ready to submit' : '${value.issues.length} issue(s) remain';
        return r;
      });

  Future<void> export() => _act(() async {
        final r = await _claims.exportBatch(period);
        if (r case Ok(value: (final csv, final n))) {
          lastExport = csv;
          toast = '$n claim(s) exported for $period and marked submitted';
        }
        return r;
      });

  Future<void> outcome(ClaimStatus s, {String? code, String? note}) => _act(() async {
        final r = await _claims.recordOutcome(selected!.id, s, code: code, note: note);
        if (r is Ok) toast = 'Claim marked ${s.name}';
        return r;
      });

  Future<void> _act(Future<Result<Object?>> Function() f) async {
    busy = true;
    failure = null;
    notifyListeners();
    if (await f() case Err(failure: final e)) failure = e;
    busy = false;
    await refresh();
  }

  String? takeToast() {
    final t = toast;
    toast = null;
    return t;
  }
}
