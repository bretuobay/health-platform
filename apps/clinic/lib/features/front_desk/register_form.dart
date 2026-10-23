import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

/// Minimum-viable registration: only what a 3-minute target allows.
/// Everything else (address, next of kin details, employer) is collected later.
class RegisterForm extends StatefulWidget {
  const RegisterForm({super.key, required this.onSubmit, required this.busy, this.initialQuery = ''});
  final void Function(Registration) onSubmit;
  final bool busy;
  final String initialQuery;

  @override
  State<RegisterForm> createState() => _RegisterFormState();
}

class _RegisterFormState extends State<RegisterForm> {
  final _form = GlobalKey<FormState>();
  late final _given = TextEditingController();
  late final _other = TextEditingController();
  late final _family = TextEditingController();
  late final _phone = TextEditingController();
  late final _card = TextEditingController();
  late final _nhis = TextEditingController();
  late final _age = TextEditingController();
  Sex? _sex;
  DateTime? _dob;
  bool _ageOnly = false; // elderly patients often know only an approximate age

  @override
  void initState() {
    super.initState();
    // Carry the search over so nothing is typed twice.
    final q = widget.initialQuery.trim();
    if (normalizeGhanaPhone(q) != null) {
      _phone.text = q;
    } else if (normalizeGhanaCard(q) != null) {
      _card.text = q;
    } else if (q.isNotEmpty) {
      final parts = q.split(RegExp(r'\s+'));
      _given.text = parts.first;
      if (parts.length > 1) _family.text = parts.last;
      if (parts.length > 2) _other.text = parts.sublist(1, parts.length - 1).join(' ');
    }
  }

  @override
  void dispose() {
    for (final c in [_given, _other, _family, _phone, _card, _nhis, _age]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _required(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final now = DateTime.now();
    final dob = _ageOnly ? DateTime(now.year - int.parse(_age.text), 7, 1) : _dob!;
    widget.onSubmit(Registration(
      givenName: _given.text, otherNames: _other.text, familyName: _family.text, sex: _sex!,
      birthDate: dob, birthDateEstimated: _ageOnly, phone: _phone.text,
      ghanaCard: _card.text, nhisNumber: _nhis.text,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 600;
    Widget pair(Widget a, Widget b) => wide
        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: a),
            const SizedBox(width: NkwaSpace.md),
            Expanded(child: b),
          ])
        : Column(children: [a, const SizedBox(height: NkwaSpace.md), b]);

    return Form(
      key: _form,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('Name'),
        pair(
          TextFormField(controller: _given, decoration: const InputDecoration(labelText: 'First name *'),
              textCapitalization: TextCapitalization.words, validator: _required),
          TextFormField(controller: _family, decoration: const InputDecoration(labelText: 'Surname *'),
              textCapitalization: TextCapitalization.words, validator: _required),
        ),
        const SizedBox(height: NkwaSpace.md),
        TextFormField(controller: _other, textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Other names', helperText: 'Include day names, e.g. Kwame, Adwoa')),
        const SizedBox(height: NkwaSpace.lg),
        const SectionHeader('Sex & age'),
        FormField<Sex>(
          validator: (_) => _sex == null ? 'Select sex' : null,
          builder: (state) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SegmentedButton<Sex>(
              emptySelectionAllowed: true,
              segments: const [
                ButtonSegment(value: Sex.female, label: Text('Female')),
                ButtonSegment(value: Sex.male, label: Text('Male')),
                ButtonSegment(value: Sex.other, label: Text('Other')),
              ],
              selected: {if (_sex != null) _sex!},
              onSelectionChanged: (s) => setState(() => _sex = s.firstOrNull),
            ),
            if (state.hasError)
              Padding(padding: const EdgeInsets.only(top: 4), child: Text(state.errorText!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.ui.danger))),
          ]),
        ),
        const SizedBox(height: NkwaSpace.md),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Patient does not know exact date of birth'),
          value: _ageOnly,
          onChanged: (v) => setState(() => _ageOnly = v),
        ),
        if (_ageOnly)
          TextFormField(
            controller: _age,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Approximate age (years) *'),
            validator: (v) {
              final a = int.tryParse(v ?? '');
              return a != null && a >= 0 && a < 130 ? null : 'Enter an age';
            },
          )
        else
          FormField<DateTime>(
            validator: (_) => _dob == null ? 'Pick date of birth' : null,
            builder: (state) => InputDecorator(
              decoration: InputDecoration(labelText: 'Date of birth *', errorText: state.errorText),
              child: InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    firstDate: DateTime(1900),
                    lastDate: DateTime.now(),
                    initialDate: _dob ?? DateTime(1990),
                    initialEntryMode: DatePickerEntryMode.input, // typing is faster than scrolling decades
                  );
                  if (picked != null) setState(() => _dob = picked);
                },
                child: Text(_dob == null ? 'DD/MM/YYYY' : MaterialLocalizations.of(context).formatCompactDate(_dob!)),
              ),
            ),
          ),
        const SizedBox(height: NkwaSpace.lg),
        const SectionHeader('Contact & identifiers'),
        TextFormField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Mobile number *', prefixText: '🇬🇭 ', helperText: 'Used for queue SMS and MoMo'),
          validator: (v) => normalizeGhanaPhone(v ?? '') == null ? 'Enter a valid number, e.g. 024 412 3456' : null,
        ),
        const SizedBox(height: NkwaSpace.md),
        pair(
          TextFormField(
            controller: _card,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Ghana Card PIN', hintText: 'GHA-123456789-0'),
            validator: (v) => (v == null || v.isEmpty || normalizeGhanaCard(v) != null) ? null : 'Format: GHA-123456789-0',
          ),
          TextFormField(
            controller: _nhis,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'NHIS number'),
            validator: (v) => (v == null || v.isEmpty || isValidNhis(v)) ? null : '8–10 digits',
          ),
        ),
        const SizedBox(height: NkwaSpace.xl),
        FilledButton.icon(
          onPressed: widget.busy ? null : _submit,
          icon: widget.busy
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.check),
          label: const Text('Register and check in'),
        ),
      ]),
    );
  }
}
