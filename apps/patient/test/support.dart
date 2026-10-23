import 'package:nkwa_patient/data/demo_portal.dart';
import 'package:nkwa_patient/features/session_view_model.dart';

/// A signed-in demo session (phone 024 412 3456). [child] selects the second
/// family member (Akosua: live queue token and a bill) instead of Ama.
Future<SessionViewModel> signedIn({bool child = false}) async {
  final s = SessionViewModel(connect: (_) => DemoPortal());
  s.submitPhone('0244123456');
  await s.submitCode('123456');
  if (child) s.select(s.state.profiles[1]);
  return s;
}
