import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/data/demo_repositories.dart';
import 'package:nkwa_clinic/features/front_desk/front_desk_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

void main() {
  final now = DateTime(2026, 10, 23);
  FrontDeskViewModel vm() => FrontDeskViewModel(DemoPatientRepository(), DemoQueueRepository(), clock: () => now);

  test('elderly patients default to the priority lane', () async {
    final m = vm();
    await m.register(Registration(givenName: 'Yaa', familyName: 'Darko', sex: Sex.female,
        birthDate: DateTime(1950), phone: '0201112223'));
    expect(m.step, FrontDeskStep.checkIn);
    expect(m.priority, TokenPriority.vulnerable);
  });

  test('a Ghana Card match blocks registration and offers the existing record', () async {
    final m = vm();
    await m.register(Registration(givenName: 'A', familyName: 'B', sex: Sex.female,
        birthDate: DateTime(1990), phone: '0244000000', ghanaCard: 'gha1234567890'));
    expect(m.duplicates?.blocking, isTrue);
    expect(m.step, isNot(FrontDeskStep.checkIn));
  });

  test('register → check in → token', () async {
    final m = vm();
    await m.register(Registration(givenName: 'Kojo', familyName: 'Antwi', sex: Sex.male,
        birthDate: DateTime(1995, 5, 5), phone: '0551234567'));
    await m.issueToken();
    expect(m.step, FrontDeskStep.done);
    expect(m.issued?.number, startsWith('A-'));
    expect(m.issued?.patientName, 'Kojo A.');
  });
}
