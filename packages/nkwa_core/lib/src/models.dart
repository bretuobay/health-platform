import 'package:meta/meta.dart';

enum Sex { female, male, other }

@immutable
class Patient {
  const Patient({
    required this.id,
    required this.mrn,
    required this.fullName,
    required this.givenName,
    required this.familyName,
    required this.sex,
    required this.birthDate,
    required this.birthDateEstimated,
    required this.phone,
    this.otherNames = '',
    this.ghanaCard,
    this.nhisNumber,
    this.pendingSync = false,
  });

  final String id, mrn, fullName, givenName, otherNames, familyName, phone;
  /// Registered offline; the server has not confirmed it yet (MRN is provisional).
  final bool pendingSync;
  final Sex sex;
  final DateTime birthDate;
  final bool birthDateEstimated;
  final String? ghanaCard, nhisNumber;

  int ageAt(DateTime now) {
    var y = now.year - birthDate.year;
    if (DateTime(now.year, birthDate.month, birthDate.day).isAfter(now)) y--;
    return y;
  }

  /// "Ama M." — safe for public queue screens.
  String get displayName => familyName.isEmpty ? givenName : '$givenName ${familyName[0]}.';

  factory Patient.fromJson(Map<String, dynamic> j) => Patient(
        id: j['id'] as String,
        mrn: j['mrn'] as String,
        fullName: j['fullName'] as String,
        givenName: j['givenName'] as String,
        otherNames: (j['otherNames'] as String?) ?? '',
        familyName: j['familyName'] as String,
        sex: Sex.values.byName(j['sex'] as String),
        birthDate: DateTime.parse(j['birthDate'] as String),
        birthDateEstimated: j['birthDateEstimated'] as bool,
        phone: j['phone'] as String,
        ghanaCard: j['ghanaCard'] as String?,
        nhisNumber: j['nhisNumber'] as String?,
      );
}

@immutable
class Registration {
  const Registration({
    required this.givenName,
    required this.familyName,
    required this.sex,
    required this.birthDate,
    required this.phone,
    this.otherNames = '',
    this.birthDateEstimated = false,
    this.ghanaCard = '',
    this.nhisNumber = '',
    this.emergencyName = '',
    this.emergencyPhone = '',
  });

  final String givenName, otherNames, familyName, phone, ghanaCard, nhisNumber, emergencyName, emergencyPhone;
  final Sex sex;
  final DateTime birthDate;
  final bool birthDateEstimated;

  Map<String, Object> toJson({bool confirmNew = false, String? id}) => {
        'id': ?id,
        'givenName': givenName,
        'otherNames': otherNames,
        'familyName': familyName,
        'sex': sex.name,
        'birthDate': birthDate.toIso8601String().substring(0, 10),
        'birthDateEstimated': birthDateEstimated,
        'phone': phone,
        'ghanaCard': ghanaCard,
        'nhisNumber': nhisNumber,
        'emergencyName': emergencyName,
        'emergencyPhone': emergencyPhone,
        'confirmNew': confirmNew,
      };
}

enum MatchStrength { definite, probable, possible }

@immutable
class DuplicateMatch {
  const DuplicateMatch(this.patient, this.score, this.strength, this.reasons);
  final Patient patient;
  final double score;
  final MatchStrength strength;
  final List<String> reasons;

  factory DuplicateMatch.fromJson(Map<String, dynamic> j) => DuplicateMatch(
        Patient.fromJson(j['patient'] as Map<String, dynamic>),
        (j['score'] as num).toDouble(),
        MatchStrength.values.byName(j['strength'] as String),
        (j['reasons'] as List).cast<String>(),
      );
}

enum TokenPriority { normal, vulnerable, emergency }

enum TokenStatus {
  waiting('waiting'),
  called('called'),
  inConsult('in_consult'),
  done('done'),
  noShow('no_show');

  const TokenStatus(this.wire);
  final String wire; // matches queue.Status in the Go API

  static TokenStatus fromWire(String s) => values.firstWhere((v) => v.wire == s);
}

@immutable
class QueueToken {
  const QueueToken({
    required this.id,
    required this.number,
    required this.patientName,
    required this.servicePoint,
    required this.priority,
    required this.status,
    this.patientId,
    this.room,
    this.position,
    this.etaMinutes,
  });

  final String id, number, patientName, servicePoint;
  final String? patientId; // staff APIs only
  final TokenPriority priority;
  final TokenStatus status;
  final String? room;
  final int? position, etaMinutes;

  factory QueueToken.fromJson(Map<String, dynamic> j) => QueueToken(
        id: j['id'] as String,
        number: j['number'] as String,
        patientName: j['patientName'] as String,
        servicePoint: j['servicePoint'] as String,
        priority: TokenPriority.values.byName(j['priority'] as String),
        status: TokenStatus.fromWire(j['status'] as String),
        patientId: j['patientId'] as String?,
        room: j['room'] as String?,
        position: j['position'] as int?,
        etaMinutes: j['etaMinutes'] as int?,
      );
}

@immutable
class QueueBoard {
  const QueueBoard(this.servicePoint, this.nowServing, this.waiting);
  final String servicePoint;
  final List<QueueToken> nowServing, waiting;

  factory QueueBoard.fromJson(Map<String, dynamic> j) => QueueBoard(
        j['servicePoint'] as String,
        [for (final t in j['nowServing'] as List) QueueToken.fromJson(t as Map<String, dynamic>)],
        [for (final t in j['waiting'] as List) QueueToken.fromJson(t as Map<String, dynamic>)],
      );
}
