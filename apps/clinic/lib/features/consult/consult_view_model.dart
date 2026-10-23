import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

enum AlertKind { allergy, interaction }

/// A prescription blocked by a safety check, waiting for the clinician to
/// cancel or override with a written reason.
typedef PendingAlert = ({
  AlertKind kind,
  CatalogItem item,
  int quantity,
  String? instructions,
  String message,
  List<String> details,
  String? allergyOverride, // kept when an allergy was already overridden and an interaction follows
  String? frequency,
  int? durationDays,
});

final class ConsultState {
  ConsultState({
    this.summary,
    this.patient,
    this.failure,
    this.saving = false,
    List<VitalsFlag> lastFlags = const [],
    this.icdQuery = '',
    List<Diagnosis> icdResults = const [],
    this.orderKind = OrderKind.lab,
    this.catalogQuery = '',
    List<CatalogItem> catalogResults = const [],
    this.pendingAlert,
  }) : lastFlags = List.unmodifiable(lastFlags),
       icdResults = List.unmodifiable(icdResults),
       catalogResults = List.unmodifiable(catalogResults);

  final EncounterSummary? summary;
  final Patient? patient;
  final Failure? failure;
  final bool saving;
  final List<VitalsFlag> lastFlags;
  final String icdQuery;
  final List<Diagnosis> icdResults;
  final OrderKind orderKind;
  final String catalogQuery;
  final List<CatalogItem> catalogResults;
  final PendingAlert? pendingAlert;

  ConsultState copyWith({
    EncounterSummary? summary,
    Patient? patient,
    Failure? failure,
    bool? saving,
    List<VitalsFlag>? lastFlags,
    String? icdQuery,
    List<Diagnosis>? icdResults,
    OrderKind? orderKind,
    String? catalogQuery,
    List<CatalogItem>? catalogResults,
    PendingAlert? pendingAlert,
    bool clearSummary = false,
    bool clearPatient = false,
    bool clearFailure = false,
    bool clearPendingAlert = false,
  }) => ConsultState(
    summary: clearSummary ? null : summary ?? this.summary,
    patient: clearPatient ? null : patient ?? this.patient,
    failure: clearFailure ? null : failure ?? this.failure,
    saving: saving ?? this.saving,
    lastFlags: lastFlags ?? this.lastFlags,
    icdQuery: icdQuery ?? this.icdQuery,
    icdResults: icdResults ?? this.icdResults,
    orderKind: orderKind ?? this.orderKind,
    catalogQuery: catalogQuery ?? this.catalogQuery,
    catalogResults: catalogResults ?? this.catalogResults,
    pendingAlert: clearPendingAlert ? null : pendingAlert ?? this.pendingAlert,
  );
}

/// A saved action returns a message; a blocked prescription returns an alert
/// for the view to present. Neither is consumed during build.
typedef ConsultOutcome = ({bool ok, String? message, PendingAlert? alert});

/// One OPD consultation: vitals, SOAP note, diagnoses, orders.
class ConsultViewModel extends ChangeNotifier {
  ConsultViewModel(this.encounterId, this._encounters, this._patients, {IpdRepository? ipd}) : _ipd = ipd;

  final String encounterId;
  final EncounterRepository _encounters;
  final PatientRepository _patients;
  final IpdRepository? _ipd;
  Timer? _icdDebounce, _catalogDebounce;
  ConsultState _state = ConsultState();
  ConsultState get state => _state;
  void _emit(ConsultState state) { _state = state; notifyListeners(); }

  bool get inpatient => state.summary?.encounter.inpatient ?? false;
  bool get loading => state.summary == null && state.failure == null;
  bool get canFinish => (state.summary?.encounter.isOpen ?? false) && (state.summary?.diagnoses.isNotEmpty ?? false);

  /// Available beds, for the admit dialog.
  Future<List<(WardView, BedView)>> freeBeds() async => switch (await _ipd?.board()) {
        Ok(:final value) => [
            for (final w in value.wards)
              for (final b in w.beds.where((b) => b.status == BedStatus.available)) (w, b),
          ],
        _ => const [],
      };

  /// Admits from this OPD visit. Returns the admission id to open the bedside chart.
  Future<String?> admit(String bedId, String reason) async {
    final ipd = _ipd;
    final s = state.summary;
    if (ipd == null || s == null) return null;
    _emit(state.copyWith(saving: true));
    final r = await ipd.admit(patientId: s.encounter.patientId, bedId: bedId, reason: reason, sourceEncounterId: encounterId);
    switch (r) {
      case Ok(value: (final admissionId, _)):
        if (s.diagnoses.isNotEmpty) await _encounters.close(encounterId); // the OPD visit ends here
        _emit(state.copyWith(saving: false));
        return admissionId;
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, saving: false));
        return null;
    }
  }

  Future<void> load() => _load();

  Future<void> _load({bool? saving, List<VitalsFlag>? lastFlags, bool clearPendingAlert = false}) async {
    switch (await _encounters.summary(encounterId)) {
      case Ok(:final value):
        var patient = state.patient;
        if (patient == null) {
          if (await _patients.get(value.encounter.patientId) case Ok(value: final p)) patient = p;
        }
        _emit(state.copyWith(summary: value, patient: patient, clearFailure: true,
            saving: saving, lastFlags: lastFlags, clearPendingAlert: clearPendingAlert));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, saving: saving, lastFlags: lastFlags, clearPendingAlert: clearPendingAlert));
    }
    if (state.catalogResults.isEmpty) unawaited(_loadCatalog());
  }

  Future<ConsultOutcome> saveVitals(Vitals v) async {
    if (v.isEmpty) return (ok: false, message: null, alert: null);
    _emit(state.copyWith(saving: true));
    final r = await _encounters.recordVitals(encounterId, v);
    switch (r) {
      case Ok(value: final flags):
        await _load(saving: false, lastFlags: flags);
        return (ok: true, message: flags.isEmpty ? 'Vitals saved' : 'Vitals saved with ${flags.length} alert(s)', alert: null);
      case Err(failure: final QueuedOffline q):
        _emit(state.copyWith(saving: false));
        return (ok: true, message: q.message, alert: null); // charting continues offline
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, saving: false));
        return (ok: false, message: null, alert: null);
    }
  }

  /// Finishes the consultation; the queue token is marked done server-side.
  Future<ConsultOutcome> finish() => _save(() => _encounters.close(encounterId), message: 'Consultation finished');

  Future<ConsultOutcome> saveNote(Map<String, String> body) async {
    if (body.values.every((v) => v.trim().isEmpty)) return (ok: false, message: null, alert: null);
    return _save(() => _encounters.addNote(encounterId, body), message: 'Note saved');
  }

  void onIcdQuery(String q) {
    _emit(state.copyWith(icdQuery: q));
    _icdDebounce?.cancel();
    if (q.trim().length < 2) {
      _emit(state.copyWith(icdResults: []));
      return;
    }
    _icdDebounce = Timer(const Duration(milliseconds: 250), () async {
      if (await _encounters.searchIcd10(q) case Ok(:final value) when q == state.icdQuery) {
        _emit(state.copyWith(icdResults: value));
      }
    });
  }

  Future<void> addDiagnosis(Diagnosis d) async {
    final first = state.summary?.diagnoses.isEmpty ?? true;
    _emit(state.copyWith(icdQuery: '', icdResults: []));
    await _save(() => _encounters.addDiagnosis(encounterId, d.code, primary: first));
  }

  void setOrderKind(OrderKind k) {
    _emit(state.copyWith(orderKind: k, catalogQuery: ''));
    unawaited(_loadCatalog());
  }

  void onCatalogQuery(String q) {
    _emit(state.copyWith(catalogQuery: q));
    _catalogDebounce?.cancel();
    _catalogDebounce = Timer(const Duration(milliseconds: 200), _loadCatalog);
  }

  Future<void> _loadCatalog() async {
    final q = state.catalogQuery, k = state.orderKind;
    if (await _encounters.catalog(kind: k, q: q) case Ok(:final value) when q == state.catalogQuery && k == state.orderKind) {
      _emit(state.copyWith(catalogResults: value));
    }
  }

  Future<ConsultOutcome> order(CatalogItem item,
      {int quantity = 1, String? instructions, String? overrideReason, String? interactionOverride,
      String? frequency, int? durationDays}) async {
    _emit(state.copyWith(saving: true));
    final r = await _encounters.placeOrder(encounterId, item.id, quantity: quantity, instructions: instructions,
        overrideReason: overrideReason, interactionOverride: interactionOverride,
        frequency: frequency, durationDays: durationDays);
    switch (r) {
      case Ok(value: OrderPlaced()):
        await _load(saving: false, clearPendingAlert: true);
        return (ok: true, message: '${item.name} ordered and added to the bill', alert: null);
      case Ok(value: AllergyBlocked(:final message)):
        return _block((kind: AlertKind.allergy, item: item, quantity: quantity, instructions: instructions,
            message: message, details: const [], allergyOverride: null, frequency: frequency, durationDays: durationDays));
      case Ok(value: InteractionBlocked(:final interactions)):
        return _block((kind: AlertKind.interaction, item: item, quantity: quantity, instructions: instructions,
            message: '${item.name} interacts with ${interactions.length} drug(s) already prescribed',
            details: List.unmodifiable([for (final i in interactions) '${i.withDrug} (${i.severity}): ${i.note}']),
            allergyOverride: overrideReason, frequency: frequency, durationDays: durationDays));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, saving: false));
        return (ok: false, message: null, alert: null);
    }
  }

  ConsultOutcome _block(PendingAlert alert) {
    _emit(state.copyWith(pendingAlert: alert, saving: false));
    return (ok: false, message: null, alert: alert);
  }

  Future<ConsultOutcome> overrideAlert(String reason) async {
    final p = state.pendingAlert;
    if (p == null || reason.trim().isEmpty) return (ok: false, message: null, alert: null);
    return order(p.item,
        quantity: p.quantity,
        instructions: p.instructions,
        overrideReason: p.kind == AlertKind.allergy ? reason : p.allergyOverride,
        interactionOverride: p.kind == AlertKind.interaction ? reason : null,
        frequency: p.frequency,
        durationDays: p.durationDays);
  }

  ConsultOutcome cancelAlert() {
    _emit(state.copyWith(clearPendingAlert: true));
    return (ok: false, message: 'Order cancelled', alert: null);
  }

  Future<ConsultOutcome> _save<T>(Future<Result<T>> Function() call, {String? message}) async {
    _emit(state.copyWith(saving: true));
    final r = await call();
    switch (r) {
      case Ok():
        await _load(saving: false);
        return (ok: true, message: message, alert: null);
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, saving: false));
        return (ok: false, message: null, alert: null);
    }
  }

  @override
  void dispose() {
    _icdDebounce?.cancel();
    _catalogDebounce?.cancel();
    super.dispose();
  }
}
