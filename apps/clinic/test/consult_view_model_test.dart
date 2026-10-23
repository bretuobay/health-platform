import 'dart:async';

import 'package:nkwa_clinic/data/demo_clinic.dart';
import 'package:nkwa_clinic/data/demo_repositories.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/consult/consult_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

void main() {
  test('explicit load, vitals, notes, safety outcomes, override and finish', () async {
    final w = World();
    final enc = (await w.clinic.open(patientId: '1') as Ok<Encounter>).value;
    final vm = ConsultViewModel(enc.id, w.clinic, w.patients);
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.summary, isNull);
    expect(initial.catalogResults, isEmpty);
    await vm.load();
    expect(initial.summary, isNull);
    expect(vm.state.patient!.id, '1');
    final vitals = await vm.saveVitals(const Vitals(systolic: 185, diastolic: 110));
    expect(vitals.ok, isTrue);
    expect(vitals.message, 'Vitals saved with 1 alert(s)');
    expect(() => vm.state.lastFlags.clear(), throwsUnsupportedError);
    expect((await vm.saveNote({'subjective': 'Fever'})).message, 'Note saved');
    final items = (await w.clinic.catalog() as Ok<List<CatalogItem>>).value;
    CatalogItem item(String code) => items.firstWhere((i) => i.code == code);
    final allergy = await vm.order(item('DRG-AMX'), quantity: 15);
    expect(allergy.ok, isFalse);
    expect(allergy.alert!.kind, AlertKind.allergy);
    expect(vm.state.pendingAlert, allergy.alert);
    expect((await vm.overrideAlert('Reviewed clinical indication')).ok, isTrue);
    expect(vm.state.pendingAlert, isNull);
    await vm.order(item('DRG-AML'));
    final interaction = await vm.order(item('DRG-IBU'));
    expect(interaction.alert!.kind, AlertKind.interaction);
    expect(() => interaction.alert!.details.clear(), throwsUnsupportedError);
    expect(vm.cancelAlert().message, 'Order cancelled');
    expect(vm.state.pendingAlert, isNull);
    final before = vm.state;
    await vm.addDiagnosis(const Diagnosis('B50.9', 'Malaria'));
    expect(vm.canFinish, isTrue);
    expect(before.summary!.diagnoses, isEmpty);
    expect((await vm.finish()).message, 'Consultation finished');
    expect(vm.state.summary!.encounter.isOpen, isFalse);
    expect(vm.state.saving, isFalse);
  });

  test('saving stays busy until the refreshed consultation is published', () async {
    final patients = DemoPatientRepository();
    final clinic = _SlowSummary(patients);
    final enc = (await clinic.open(patientId: '1') as Ok<Encounter>).value;
    final vm = ConsultViewModel(enc.id, clinic, patients);
    addTearDown(vm.dispose);
    await vm.load();
    clinic.pending = Completer<Result<EncounterSummary>>();
    final save = vm.saveNote({'subjective': 'Fever'});
    await clinic.refreshStarted.future;
    expect(vm.state.saving, isTrue);
    await clinic.finishRefresh(enc.id);
    expect((await save).ok, isTrue);
    expect(vm.state.saving, isFalse);
  });

  test('offline vitals return the queued message as a successful outcome', () async {
    final vm = ConsultViewModel('offline-enc', _OfflineEncounters(), World().patients);
    addTearDown(vm.dispose);
    final result = await vm.saveVitals(const Vitals(pulse: 80));
    expect(result.ok, isTrue);
    expect(result.message, const QueuedOffline().message);
    expect(vm.state.failure, isNull);
    expect(vm.state.saving, isFalse);
  });

  test('load failures remain screen state', () async {
    final vm = ConsultViewModel('missing', World().clinic, World().patients);
    addTearDown(vm.dispose);
    await vm.load();
    expect(vm.state.failure, isA<ValidationFailure>());
    expect(vm.loading, isFalse);
  });
}

class _OfflineEncounters implements EncounterRepository {
  @override
  Future<Result<List<VitalsFlag>>> recordVitals(String id, Vitals v) async => const Err(QueuedOffline());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
class _SlowSummary extends DemoClinic {
  _SlowSummary(super.patients);
  Completer<Result<EncounterSummary>>? pending;
  final refreshStarted = Completer<void>();
  @override
  Future<Result<EncounterSummary>> summary(String id) {
    if (pending == null) return super.summary(id);
    refreshStarted.complete();
    return pending!.future;
  }
  Future<void> finishRefresh(String id) async => pending!.complete(await super.summary(id));
}
