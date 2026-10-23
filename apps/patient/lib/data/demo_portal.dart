import 'package:nkwa_core/nkwa_core.dart';

/// In-memory portal so the patient app runs with no backend. One phone, two
/// family profiles (mother + child), mirroring how families share a phone.
class DemoPortal implements PortalRepository, PrivacyRepository {
  final _paid = <String>{};
  final _consents = <(String, ConsentPurpose), bool>{};

  @override
  PrivacyRepository get privacy => this;

  @override
  Future<Result<List<ConsentState>>> consents(String id) async => Ok([
        for (final p in ConsentPurpose.values)
          ConsentState(p, _consents[(id, p)] ?? true, _consents.containsKey((id, p)) ? 'patient_app' : 'default',
              recordedAt: _consents.containsKey((id, p)) ? DateTime.now() : null),
      ]);

  @override
  Future<Result<void>> setConsent(String id, ConsentPurpose p, bool granted) async {
    _consents[(id, p)] = granted;
    return const Ok(null);
  }

  @override
  Future<Result<List<AccessEntry>>> accessLog(String id) async => Ok([
        AccessEntry(DateTime.now().subtract(const Duration(hours: 3)), 'Kojo Lab Scientist', 'lab', 'Worked on your lab test', 'Asafo Hospital (Main)', false),
        AccessEntry(DateTime.now().subtract(const Duration(hours: 4)), 'Dr. Kwame Mensah', 'doctor', 'Viewed your visit record', 'Asafo Hospital (Main)', false),
        AccessEntry(DateTime.now().subtract(const Duration(hours: 4, minutes: 20)), 'Abena Front Desk', 'front_desk', 'Viewed your details', 'Asafo Hospital (Main)', false),
      ]);
  var _queuePolls = 0;

  static final _profiles = [
    Profile('p1', 'NKW-2026-000001', 'Ama Mensah', 'female', DateTime(1988, 3, 14), true),
    Profile('p3', 'NKW-2026-000003', 'Akosua Boateng', 'female', DateTime(2022, 7, 2), false),
  ];

  @override
  Future<Result<List<Profile>>> profiles() async => Ok(_profiles);

  @override
  Future<Result<QueueStatus>> queue(String id) async {
    if (id != 'p3') return const Ok(QueueStatus(active: false));
    // The queue moves as the app polls, so the demo feels live.
    final pos = (3 - _queuePolls++).clamp(0, 3);
    return Ok(pos == 0
        ? const QueueStatus(active: true, number: 'A-007', servicePoint: 'PAEDS', status: 'called', room: 'Room 2', nowServing: 'A-007')
        : QueueStatus(active: true, number: 'A-007', servicePoint: 'PAEDS', status: 'waiting', position: pos,
            etaMinutes: pos * 11, nowServing: 'A-00${7 - pos}'));
  }

  @override
  Future<Result<List<LabResultView>>> results(String id) async => Ok(id == 'p1'
      ? [
          LabResultView('r1', 'Full blood count', DateTime.now().subtract(const Duration(hours: 3)), const [
            ResultLineView('Haemoglobin', '10.9', 'low', unit: 'g/dL', refRange: '12–17.5'),
            ResultLineView('White cell count', '7.2', 'normal', unit: '×10⁹/L', refRange: '4–11'),
            ResultLineView('Platelets', '210', 'normal', unit: '×10⁹/L', refRange: '150–400'),
          ]),
          LabResultView('r2', 'Malaria RDT', DateTime.now().subtract(const Duration(days: 12)), const [
            ResultLineView('Malaria antigen (RDT)', 'negative', 'normal'),
          ]),
        ]
      : const []);

  @override
  Future<Result<List<MedicineView>>> medicines(String id) async => Ok(id == 'p1'
      ? [
          MedicineView('Ferrous sulphate 200mg', 30, 'to collect', DateTime.now(), instructions: '1 tab', frequency: 'od'),
          MedicineView('Paracetamol 500mg', 18, 'dispensed', DateTime.now().subtract(const Duration(days: 12)),
              instructions: '2 tabs tds x 3 days'),
        ]
      : [MedicineView('Paracetamol syrup 120mg/5ml', 1, 'to collect', DateTime.now(), instructions: '5 ml tds x 3 days')]);

  @override
  Future<Result<List<BillView>>> bills(String id) async => Ok([
        if (id == 'p3')
          BillView('e9', DateTime.now(), const [
            ('GP consultation', Pesewas(8000), Payer.cash),
            ('Malaria RDT', Pesewas(2500), Payer.cash),
            ('Paracetamol syrup', Pesewas(1500), Payer.cash),
          ], Pesewas(_paid.contains('e9') ? 0 : 12000), const Pesewas(0)),
        if (id == 'p1')
          BillView('e1', DateTime.now().subtract(const Duration(hours: 3)), const [
            ('GP consultation', Pesewas(4500), Payer.nhis),
            ('Full blood count', Pesewas(3000), Payer.nhis),
          ], const Pesewas(0), const Pesewas(7500)),
      ]);

  @override
  Future<Result<(String, String)>> pay(String id, String enc, Pesewas amount, {required String phone, required String network}) async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    _paid.add(enc);
    return const Ok(('succeeded', 'Payment approved'));
  }
}
