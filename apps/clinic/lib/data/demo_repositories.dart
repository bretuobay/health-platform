import 'dart:async';

import 'package:nkwa_core/nkwa_core.dart';

/// In-memory repositories so the app runs end to end with no backend
/// (`flutter run` without API_URL). Mirrors the server rules closely enough
/// for UX work: duplicate detection, priority ordering, ETA estimates.
class DemoPatientRepository implements PatientRepository {
  final _patients = <Patient>[
    _p('1', 'Ama', 'Serwaa', 'Mensah', Sex.female, DateTime(1988, 3, 14), '+233244123456', 'GHA-123456789-0', '12345678'),
    _p('2', 'Kwabena', '', 'Owusu', Sex.male, DateTime(1954, 1, 1), '+233201234567', null, '87654321', est: true),
    _p('3', 'Akosua', 'Dede', 'Boateng', Sex.female, DateTime(2022, 7, 2), '+233244123456', null, null),
    _p('4', 'Yaw', '', 'Asante', Sex.male, DateTime(1979, 11, 30), '+233271112223', 'GHA-987654321-4', null),
  ];
  var _seq = 4;

  static Patient _p(String id, String g, String o, String f, Sex s, DateTime dob, String phone, String? card,
          String? nhis, {bool est = false}) =>
      Patient(
        id: id, mrn: 'NKW-2026-${id.padLeft(6, '0')}', fullName: [g, o, f].where((x) => x.isNotEmpty).join(' '),
        givenName: g, otherNames: o, familyName: f, sex: s, birthDate: dob, birthDateEstimated: est,
        phone: phone, ghanaCard: card, nhisNumber: nhis,
      );

  @override
  Future<Result<List<Patient>>> search(String query) async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final q = query.toLowerCase().trim();
    final phone = normalizeGhanaPhone(query);
    final card = normalizeGhanaCard(query);
    return Ok(_patients
        .where((p) =>
            p.fullName.toLowerCase().contains(q) ||
            p.mrn.toLowerCase() == q ||
            p.phone == phone ||
            p.ghanaCard == card ||
            p.nhisNumber == q)
        .toList());
  }

  Patient? byId(String id) => _patients.where((p) => p.id == id).firstOrNull;

  @override
  Future<Result<Patient>> get(String id) async {
    final p = byId(id);
    return p == null ? const Err(ValidationFailure('Patient not found')) : Ok(p);
  }

  @override
  Future<Result<RegisterOutcome>> register(Registration r, {bool confirmNew = false}) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final matches = <DuplicateMatch>[];
    for (final p in _patients) {
      if (r.ghanaCard.isNotEmpty && normalizeGhanaCard(r.ghanaCard) == p.ghanaCard) {
        matches.add(DuplicateMatch(p, 1, MatchStrength.definite, const ['same Ghana Card']));
      } else if (r.nhisNumber.isNotEmpty && r.nhisNumber == p.nhisNumber) {
        matches.add(DuplicateMatch(p, .97, MatchStrength.definite, const ['same NHIS number']));
      } else if (!confirmNew &&
          p.givenName.toLowerCase() == r.givenName.toLowerCase().trim() &&
          p.familyName.toLowerCase() == r.familyName.toLowerCase().trim() &&
          (p.birthDate.year - r.birthDate.year).abs() <= 2) {
        matches.add(DuplicateMatch(p, .88, MatchStrength.probable, const ['similar name and close birth year']));
      }
    }
    if (matches.isNotEmpty) return Ok(PossibleDuplicates(matches));
    final id = '${++_seq}';
    final p = _p(id, r.givenName.trim(), r.otherNames.trim(), r.familyName.trim(), r.sex, r.birthDate,
        normalizeGhanaPhone(r.phone)!, normalizeGhanaCard(r.ghanaCard), r.nhisNumber.isEmpty ? null : r.nhisNumber,
        est: r.birthDateEstimated);
    _patients.add(p);
    return Ok(Registered(p));
  }
}

class DemoQueueRepository implements QueueRepository {
  DemoQueueRepository() {
    final seed = [('Kofi A.', TokenPriority.normal), ('Efua M.', TokenPriority.normal),
      ('Nana K.', TokenPriority.vulnerable), ('Abena O.', TokenPriority.normal), ('Kwesi B.', TokenPriority.normal)];
    for (final (name, prio) in seed) {
      _add(name, 'OPD-GEN', prio);
    }
    _tokens[0] = _copy(_tokens[0], status: TokenStatus.inConsult, room: 'Room 2');
  }

  static const _medianConsultMinutes = 11;
  final _tokens = <QueueToken>[];
  final _issued = <String, DateTime>{};
  final _changes = StreamController<void>.broadcast();
  var _seq = 0;

  QueueToken _add(String name, String sp, TokenPriority prio, {String? patientId}) {
    _seq++;
    final t = QueueToken(id: 't$_seq', number: 'A-${'$_seq'.padLeft(3, '0')}', patientName: name,
        servicePoint: sp, priority: prio, status: TokenStatus.waiting, patientId: patientId ?? '${(_seq % 4) + 1}');
    _tokens.add(t);
    _issued[t.id] = DateTime.now();
    return t;
  }

  QueueToken _copy(QueueToken t, {TokenStatus? status, String? room}) => QueueToken(
      id: t.id, number: t.number, patientName: t.patientName, servicePoint: t.servicePoint,
      priority: t.priority, status: status ?? t.status, room: room ?? t.room, patientId: t.patientId);

  @override
  Future<Result<QueueToken>> issue({required Patient patient, required String servicePoint,
      TokenPriority priority = TokenPriority.normal}) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final t = _add(patient.displayName, servicePoint, priority, patientId: patient.id);
    _changes.add(null);
    return Ok(_board(servicePoint).waiting.firstWhere((w) => w.id == t.id));
  }

  @override
  Future<Result<QueueToken>> transition(String tokenId, TokenStatus next, {String? room}) async {
    final i = _tokens.indexWhere((t) => t.id == tokenId);
    if (i < 0) return const Err(ValidationFailure('Token not found'));
    _tokens[i] = _copy(_tokens[i], status: next, room: room);
    _changes.add(null);
    return Ok(_tokens[i]);
  }

  @override
  Stream<QueueBoard> watchBoard(String servicePoint) async* {
    yield _board(servicePoint);
    yield* _changes.stream.map((_) => _board(servicePoint));
  }

  QueueBoard _board(String sp) {
    final active = _tokens.where((t) => t.servicePoint == sp);
    final serving = active.where((t) => t.status == TokenStatus.called || t.status == TokenStatus.inConsult).toList();
    final waiting = active.where((t) => t.status == TokenStatus.waiting).toList()
      ..sort((a, b) {
        final p = b.priority.index - a.priority.index;
        return p != 0 ? p : _issued[a.id]!.compareTo(_issued[b.id]!);
      });
    final clinicians = serving.isEmpty ? 1 : serving.length;
    return QueueBoard(sp, serving, [
      for (var i = 0; i < waiting.length; i++)
        QueueToken(
          id: waiting[i].id, number: waiting[i].number, patientName: waiting[i].patientName, servicePoint: sp,
          priority: waiting[i].priority, status: waiting[i].status, position: i + 1, patientId: waiting[i].patientId,
          etaMinutes: (i ~/ clinicians + 1) * _medianConsultMinutes,
        ),
    ]);
  }
}
