import 'package:nkwa_core/nkwa_core.dart';
import 'package:test/test.dart';

void main() {
  test('phone normalisation matches the Go domain', () {
    expect(normalizeGhanaPhone('0244 123 456'), '+233244123456');
    expect(normalizeGhanaPhone('244123456'), '+233244123456');
    expect(normalizeGhanaPhone('+44 7700 900123'), '+447700900123');
    expect(normalizeGhanaPhone('12345'), isNull);
  });

  test('ghana card normalisation', () {
    expect(normalizeGhanaCard('gha1234567890'), 'GHA-123456789-0');
    expect(normalizeGhanaCard('GHA-12345-0'), isNull);
  });

  test('momo network detection', () {
    expect(momoNetworkFor('+233244123456'), MomoNetwork.mtn);
    expect(momoNetworkFor('+233201234567'), MomoNetwork.telecel);
    expect(momoNetworkFor('+233271234567'), MomoNetwork.airteltigo);
  });

  test('patient display name is privacy-safe', () {
    final p = Patient(
      id: '1', mrn: 'NKW-2026-000001', fullName: 'Ama Serwaa Mensah', givenName: 'Ama',
      familyName: 'Mensah', sex: Sex.female, birthDate: DateTime(1988, 3, 14),
      birthDateEstimated: false, phone: '+233244123456',
    );
    expect(p.displayName, 'Ama M.');
    expect(p.ageAt(DateTime(2026, 3, 13)), 37);
    expect(p.ageAt(DateTime(2026, 3, 14)), 38);
  });
}
