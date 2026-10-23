import 'package:flutter/widgets.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// Composition root handed down the tree. Deliberately tiny: repositories
/// only. ViewModels are created per screen and own their own lifecycle.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.patients,
    required this.queue,
    required this.facilityName,
    required this.demo,
    required super.child,
  });

  final PatientRepository patients;
  final QueueRepository queue;
  final String facilityName;
  final bool demo;

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope old) => patients != old.patients || queue != old.queue;
}
