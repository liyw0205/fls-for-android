import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppAppearance extends ChangeNotifier {
  static const preferenceKey = 'app_theme_mode_v1';
  ThemeMode _mode = ThemeMode.system;
  int _revision = 0;
  bool _closed = false;

  ThemeMode get mode => _mode;

  Future<void> load() async {
    final revision = _revision;
    try {
      final preferences = await SharedPreferences.getInstance();
      final value = preferences.getString(preferenceKey);
      if (_closed || revision != _revision) return;
      _mode = switch (value) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      notifyListeners();
    } catch (_) {
      // System appearance remains available when preferences cannot be read.
    }
  }

  Future<void> select(ThemeMode mode) async {
    final revision = ++_revision;
    final preferences = await SharedPreferences.getInstance();
    if (_closed || revision != _revision) return;
    if (!await preferences.setString(preferenceKey, mode.name)) {
      throw StateError('Unable to save app appearance');
    }
    if (_closed || revision != _revision) return;
    _mode = mode;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

class AppAppearanceScope extends InheritedNotifier<AppAppearance> {
  const AppAppearanceScope({
    super.key,
    required AppAppearance appearance,
    required super.child,
  }) : super(notifier: appearance);

  static AppAppearance? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AppAppearanceScope>()
      ?.notifier;
}
