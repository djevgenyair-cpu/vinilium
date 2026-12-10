import 'package:material_ui/material_ui.dart';

import 'data/downloads.dart';
import 'data/library.dart';
import 'data/settings.dart';

/// Gives every screen access to the app's shared objects and rebuilds
/// dependents when any of them change.
class AppScope extends InheritedNotifier<Listenable> {
  AppScope({
    super.key,
    required this.settings,
    required this.downloads,
    required this.library,
    required super.child,
  }) : super(notifier: Listenable.merge([settings, downloads, library]));

  final Settings settings;
  final Downloads downloads;
  final Library library;

  static AppScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  /// Access without subscribing to rebuilds (for callbacks).
  static AppScope read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!;
}
