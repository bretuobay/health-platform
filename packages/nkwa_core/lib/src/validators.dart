/// Client-side mirrors of the Go domain parsers (apps/api/internal/patient/domain.go).
/// Kept deliberately identical; the server stays authoritative.
library;

final _ghanaCard = RegExp(r'^GHA-?(\d{9})-?(\d)$');

String? normalizeGhanaCard(String input) {
  final m = _ghanaCard.firstMatch(input.toUpperCase().replaceAll(' ', ''));
  return m == null ? null : 'GHA-${m[1]}-${m[2]}';
}

String? normalizeGhanaPhone(String input) {
  final d = input.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('233') && d.length == 12) return '+$d';
  if (d.startsWith('0') && d.length == 10) return '+233${d.substring(1)}';
  if (d.length == 9) return '+233$d';
  if (input.trim().startsWith('+') && d.length >= 8 && d.length <= 15) return '+$d';
  return null;
}

bool isValidNhis(String input) {
  final d = input.replaceAll(RegExp(r'\D'), '');
  return d.length >= 8 && d.length <= 10;
}

/// Mobile-money network from a Ghana number prefix. Used to pre-select the
/// MoMo provider at billing.
enum MomoNetwork { mtn, telecel, airteltigo }

MomoNetwork? momoNetworkFor(String e164) {
  if (!e164.startsWith('+233') || e164.length != 13) return null;
  return switch (e164.substring(4, 6)) {
    '24' || '25' || '53' || '54' || '55' || '59' => MomoNetwork.mtn,
    '20' || '50' => MomoNetwork.telecel,
    '26' || '27' || '56' || '57' => MomoNetwork.airteltigo,
    _ => null,
  };
}
