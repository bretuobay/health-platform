import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/data/demo_repositories.dart';
import 'package:nkwa_clinic/features/front_desk/front_desk_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

void main() {
  final now = DateTime(2026, 10, 23);
  FrontDeskViewModel vm() => FrontDeskViewModel(DemoPatientRepository(), DemoQueueRepository(), clock: () => now);

  test('state snapshots survive selection, back and reset', () async {
    final m = vm();
    addTearDown(m.dispose);
    final initial = m.state;
    m.startRegistration();
    expect(initial.step, FrontDeskStep.find);
    expect(m.state.step, FrontDeskStep.register);
    await m.register(Registration(givenName: 'Kojo', familyName: 'Antwi', sex: Sex.male,
        birthDate: DateTime(1995, 5, 5), phone: '0551234567'));
    final selected = m.state;
    m.setServicePoint('ANC');
    m.setPriority(TokenPriority.normal);
    expect(selected.servicePoint, 'OPD-GEN');
    expect(() => m.state.results.clear(), throwsUnsupportedError);
    await m.issueToken();
    expect(m.state.issued!.servicePoint, 'ANC');
    m.reset();
    expect(m.state.step, FrontDeskStep.find);
    expect(m.state.selected, isNull);
    expect(m.state.issued, isNull);
    expect(m.state.pendingRegistration, isNull);
    expect(selected.selected, isNotNull);
    m.startRegistration();
    m.back();
    expect(m.state.step, FrontDeskStep.find);
  });

  test('elderly patients default to the priority lane', () async {
    final m = vm();
    await m.register(Registration(givenName: 'Yaa', familyName: 'Darko', sex: Sex.female,
        birthDate: DateTime(1950), phone: '0201112223'));
    expect(m.state.step, FrontDeskStep.checkIn);
    expect(m.state.priority, TokenPriority.vulnerable);
  });

  test('a Ghana Card match blocks registration and offers the existing record', () async {
    final m = vm();
    await m.register(Registration(givenName: 'A', familyName: 'B', sex: Sex.female,
        birthDate: DateTime(1990), phone: '0244000000', ghanaCard: 'gha1234567890'));
    expect(m.state.duplicates?.blocking, isTrue);
    expect(m.state.step, isNot(FrontDeskStep.checkIn));
  });

  test('register → check in → token', () async {
    final m = vm();
    await m.register(Registration(givenName: 'Kojo', familyName: 'Antwi', sex: Sex.male,
        birthDate: DateTime(1995, 5, 5), phone: '0551234567'));
    await m.issueToken();
    expect(m.state.step, FrontDeskStep.done);
    expect(m.state.issued?.number, startsWith('A-'));
    expect(m.state.issued?.patientName, 'Kojo A.');
  });
}
