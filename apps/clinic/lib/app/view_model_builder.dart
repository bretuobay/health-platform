import 'package:flutter/widgets.dart';

/// Creates a ChangeNotifier ViewModel once, rebuilds on notify, and disposes
/// it with the screen. The whole MVVM "framework": no package needed.
class ViewModelBuilder<VM extends ChangeNotifier> extends StatefulWidget {
  const ViewModelBuilder({super.key, required this.create, required this.builder});
  final VM Function(BuildContext context) create;
  final Widget Function(BuildContext context, VM vm) builder;

  @override
  State<ViewModelBuilder<VM>> createState() => _ViewModelBuilderState<VM>();
}

class _ViewModelBuilderState<VM extends ChangeNotifier> extends State<ViewModelBuilder<VM>> {
  VM? _vm;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vm ??= widget.create(context);
  }

  @override
  void dispose() {
    _vm?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _vm!, builder: (context, _) => widget.builder(context, _vm!));
}
