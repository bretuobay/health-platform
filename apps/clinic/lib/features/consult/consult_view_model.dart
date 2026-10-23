import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// A drug blocked by an allergy, waiting for the clinician to cancel or override.
typedef PendingAllergy = ({CatalogItem item, int quantity, String? instructions, String message});

/// One OPD consultation: vitals, SOAP note, diagnoses, orders.
class ConsultViewModel extends ChangeNotifier {
  ConsultViewModel(this.encounterId, this._encounters, this._patients) {
    load();
  }

  final String encounterId;
  final EncounterRepository _encounters;
  final PatientRepository _patients;
  Timer? _icdDebounce, _catalogDebounce;

  EncounterSummary? summary;
  Patient? patient;
  Failure? failure;
  bool saving = false;
  String? toast; // one-shot message for the view to show, then clear

  List<VitalsFlag> lastFlags = const [];

  String icdQuery = '';
  List<Diagnosis> icdResults = const [];

  OrderKind orderKind = OrderKind.lab;
  String catalogQuery = '';
  List<CatalogItem> catalogResults = const [];

  PendingAllergy? pendingAllergy;
  bool _allergyPrompted = false;

  /// Returns the blocked order once, so the view opens exactly one dialog.
  PendingAllergy? takeAllergyPrompt() {
    if (pendingAllergy == null || _allergyPrompted) return null;
    _allergyPrompted = true;
    return pendingAllergy;
  }

  bool get loading => summary == null && failure == null;

  Future<void> load() async {
    switch (await _encounters.summary(encounterId)) {
      case Ok(:final value):
        summary = value;
        failure = null;
        if (patient == null) {
          if (await _patients.get(value.encounter.patientId) case Ok(value: final p)) patient = p;
        }
      case Err(failure: final f):
        failure = f;
    }
    notifyListeners();
    if (catalogResults.isEmpty) unawaited(_loadCatalog());
  }

  Future<bool> saveVitals(Vitals v) async {
    if (v.isEmpty) return false;
    saving = true;
    notifyListeners();
    final r = await _encounters.recordVitals(encounterId, v);
    saving = false;
    switch (r) {
      case Ok(value: final flags):
        lastFlags = flags;
        toast = flags.isEmpty ? 'Vitals saved' : 'Vitals saved with ${flags.length} alert(s)';
        await load();
        return true;
      case Err(failure: final QueuedOffline q):
        toast = q.message; // charting continues offline
        notifyListeners();
        return true;
      case Err(failure: final f):
        failure = f;
        notifyListeners();
        return false;
    }
  }

  bool get canFinish => (summary?.encounter.isOpen ?? false) && (summary?.diagnoses.isNotEmpty ?? false);

  /// Finishes the consultation; the queue token is marked done server-side.
  Future<bool> finish() async => _save(() => _encounters.close(encounterId), onOk: (_) => toast = 'Consultation finished');

  Future<bool> saveNote(Map<String, String> body) async {
    if (body.values.every((v) => v.trim().isEmpty)) return false;
    return _save(() => _encounters.addNote(encounterId, body), onOk: (_) => toast = 'Note saved');
  }

  void onIcdQuery(String q) {
    icdQuery = q;
    _icdDebounce?.cancel();
    if (q.trim().length < 2) {
      icdResults = const [];
      notifyListeners();
      return;
    }
    _icdDebounce = Timer(const Duration(milliseconds: 250), () async {
      if (await _encounters.searchIcd10(q) case Ok(:final value) when q == icdQuery) {
        icdResults = value;
        notifyListeners();
      }
    });
  }

  Future<void> addDiagnosis(Diagnosis d) async {
    final first = summary?.diagnoses.isEmpty ?? true;
    icdQuery = '';
    icdResults = const [];
    await _save(() => _encounters.addDiagnosis(encounterId, d.code, primary: first), onOk: (_) {});
  }

  void setOrderKind(OrderKind k) {
    orderKind = k;
    catalogQuery = '';
    unawaited(_loadCatalog());
  }

  void onCatalogQuery(String q) {
    catalogQuery = q;
    _catalogDebounce?.cancel();
    _catalogDebounce = Timer(const Duration(milliseconds: 200), _loadCatalog);
  }

  Future<void> _loadCatalog() async {
    final q = catalogQuery, k = orderKind;
    if (await _encounters.catalog(kind: k, q: q) case Ok(:final value) when q == catalogQuery && k == orderKind) {
      catalogResults = value;
      notifyListeners();
    }
  }

  Future<void> order(CatalogItem item, {int quantity = 1, String? instructions, String? overrideReason}) async {
    saving = true;
    notifyListeners();
    final r = await _encounters.placeOrder(encounterId, item.id,
        quantity: quantity, instructions: instructions, overrideReason: overrideReason);
    saving = false;
    switch (r) {
      case Ok(value: OrderPlaced()):
        pendingAllergy = null;
        toast = '${item.name} ordered and added to the bill';
        await load();
        return;
      case Ok(value: AllergyBlocked(:final message)):
        pendingAllergy = (item: item, quantity: quantity, instructions: instructions, message: message);
        _allergyPrompted = false;
      case Err(failure: final f):
        failure = f;
    }
    notifyListeners();
  }

  Future<void> overrideAllergy(String reason) async {
    final p = pendingAllergy;
    if (p == null || reason.trim().isEmpty) return;
    await order(p.item, quantity: p.quantity, instructions: p.instructions, overrideReason: reason);
  }

  void cancelAllergy() {
    pendingAllergy = null;
    toast = 'Order cancelled';
    notifyListeners();
  }

  String? takeToast() {
    final t = toast;
    toast = null;
    return t;
  }

  Future<bool> _save<T>(Future<Result<T>> Function() call, {required void Function(T) onOk}) async {
    saving = true;
    notifyListeners();
    final r = await call();
    saving = false;
    switch (r) {
      case Ok(:final value):
        onOk(value);
        failure = null;
        await load();
        return true;
      case Err(failure: final f):
        failure = f;
        notifyListeners();
        return false;
    }
  }

  @override
  void dispose() {
    _icdDebounce?.cancel();
    _catalogDebounce?.cancel();
    super.dispose();
  }
}
