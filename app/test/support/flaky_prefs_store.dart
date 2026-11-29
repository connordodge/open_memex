// WI #215 (U2, L-215-2): a SharedPreferences store whose writes can throw or
// report failure, so a test drives the real settings write path (and the live
// backups controller over it) through a failing disk. Install it after the
// harness has loaded the settings: `SharedPreferences` reads the platform
// store on every write, so the swap takes effect at once and the data the
// settings loaded stays.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// What one write does.
enum PrefsWrite {
  /// Stores the value and reports success.
  saves,

  /// Stores nothing and throws.
  throws,

  /// Stores nothing and reports `false`.
  refuses,
}

class FlakyPrefsStore extends InMemorySharedPreferencesStore {
  FlakyPrefsStore._(super.data) : super.withData();

  /// Swaps the current (mock) platform store for one holding the same data.
  static Future<FlakyPrefsStore> install() async {
    final data = await SharedPreferencesStorePlatform.instance.getAll();
    final store = FlakyPrefsStore._(Map.of(data));
    SharedPreferencesStorePlatform.instance = store;
    return store;
  }

  /// What every write does, unless [decide] answers.
  PrefsWrite mode = PrefsWrite.saves;

  /// Answers one write (by its zero-based number and key) and may hold it
  /// first: the write waits for the returned future.
  FutureOr<PrefsWrite> Function(int number, String key)? decide;

  /// The key of every write, in the order it started.
  final List<String> writes = [];

  /// The stored string under [key] (no prefix), or null.
  Future<String?> stored(String key) async {
    final all = await getAll();
    final value = all['flutter.$key'];
    return value is String ? value : null;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final number = writes.length;
    writes.add(key.startsWith('flutter.') ? key.substring(8) : key);
    final answer = decide;
    final what = answer == null ? mode : await answer(number, writes.last);
    switch (what) {
      case PrefsWrite.saves:
        return super.setValue(valueType, key, value);
      case PrefsWrite.throws:
        throw StateError('the settings file cannot be written');
      case PrefsWrite.refuses:
        return false;
    }
  }
}
