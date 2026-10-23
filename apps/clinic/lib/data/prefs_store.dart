import 'package:nkwa_core/nkwa_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device storage for the offline outbox (localStorage on web, platform prefs on mobile).
class PrefsStore implements KeyValueStore {
  final _prefs = SharedPreferencesAsync();

  @override
  Future<String?> read(String key) => _prefs.getString(key);

  @override
  Future<void> write(String key, String value) => _prefs.setString(key, value);
}
