import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../theme.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import 'hall_access.dart';
import '../business/service_subscription_screen.dart';
import '../../repositories/business_repository.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_text_field.dart';
import 'hall_policy.dart';
import 'hall_slot_options.dart';

part 'hall_package_slot.dart';

const _eventOptions = [
  'wedding',
  'reception',
  'engagement',
  'birthday',
  'baptism',
  'anniversary',
  'corporate',
  'conference',
  'religious',
];

const _facilitiesIndoor = [
  'AC',
  'Generator / Power Backup',
  'Chairs & Tables',
  'Stage',
  'Sound System',
  'Restrooms',
];

const _facilitiesOutdoor = [
  'Generator / Power Backup',
  'Chairs & Tables',
  'Stage',
  'Sound System',
  'Restrooms',
  'Parking',
];

enum HallPackageSection { events, venue, pricing, policies }

class HallPackageWizardScreen extends HallAccessScreen {
  const HallPackageWizardScreen({
    super.key,
    required super.business,
    required this.hallId,
    this.section,
  });
  final String hallId;
  final HallPackageSection? section;

  @override
  Widget buildVerified(Business current) => BusinessWorkspace(
        builder: (_) => _HallPackageWizard(
            business: current, hallId: hallId, section: section),
      );
}

class _HallPackageWizard extends ConsumerStatefulWidget {
  const _HallPackageWizard({
    required this.business,
    required this.hallId,
    required this.section,
  });
  final HallPackageSection? section;
  final Business business;
  final String hallId;

  @override
  ConsumerState<_HallPackageWizard> createState() =>
      _HallPackageWizardScreenState();
}

class _HallPackageWizardScreenState extends ConsumerState<_HallPackageWizard> {
  int _step = 1;
  bool _saving = false;
  bool _ready = false;
  bool _editing = false;
  String? _loadError;
  int _hydrateGen = 0;
  List<_TierEditors> _cancelFields = [];
  List<_TierEditors> _rescheduleFields = [];

  final _nameCtrl = TextEditingController();
  String _spaceType = 'indoor';
  final Set<String> _events = {..._eventOptions};
  final Set<String> _facilities = {..._facilitiesIndoor};
  String _caterIn = 'yes';
  String _caterOut = 'yes';
  String _decorHall = 'no';
  String _decorOut = 'yes';
  final _seatCtrl = TextEditingController(text: '500');
  final _dineCtrl = TextEditingController(text: '400');
  final _roomsCtrl = TextEditingController(text: '0');

  final _slots = [
    _Slot('morning', 'Morning', '09:00', '14:00', 55000, 75000),
    _Slot('evening', 'Evening', '16:00', '22:00', 55000, 75000),
    _Slot('fullday', 'Full day', '09:00', '21:00', 75000, 90000),
  ];
  final _extra = TextEditingController();
  final _extraAc = TextEditingController();
  // Shared parking belongs to the venue, never to a package revision.
  late final _venue =
      ref.read(hallRepositoryProvider).getVenue(widget.business.id);
  String? _expanded;
  bool _rescheduling = false;
  Map<String, dynamic> _saved = {};
  String _savedName = '', _savedSpace = '';
  ({String name, String space, Map<String, dynamic> package})? _beforeEdit;
  bool get _quick => _editing && widget.section != null;
  bool get _focused => _quick || _beforeEdit != null;

  String _advanceType = 'fixed';
  final _advanceFixed = TextEditingController(text: '20000');
  final _advancePct = TextEditingController(text: '30');
  final _fullDue = TextEditingController(text: '7');
  final _cancelNote = TextEditingController();
  final _rescheduleNote = TextEditingController();
  String _deductionBasis = 'ADVANCE';
  List<HallPolicyTier> _cancel = defaultPolicyTiers();
  List<HallPolicyTier> _reschedule = defaultPolicyTiers();

  final _bookMonths = TextEditingController(text: '6');
  final _minNotice = TextEditingController(text: '3');
  String _savedMonths = '6', _savedNotice = '3';

  bool get _offersAc => _spaceType != 'outdoor' && _facilities.contains('AC');

  @override
  void initState() {
    super.initState();
    _cancelFields = [for (final tier in _cancel) _TierEditors(tier)];
    _rescheduleFields = [for (final tier in _reschedule) _TierEditors(tier)];
    ref.listenManual(serviceSubscriptionProvider(widget.business.id),
        (previous, next) {
      if (mounted &&
          previous?.value?.current.onlineCalendar == true &&
          next.value?.current.onlineCalendar == false) {
        setState(() {
          _bookMonths.text = _savedMonths;
          _minNotice.text = _savedNotice;
        });
      }
    });
    _hydrate();
  }

  Future<void> _hydrate() async {
    final gen = ++_hydrateGen;
    if (mounted && _loadError != null) {
      setState(() {
        _ready = false;
        _loadError = null;
      });
    }
    try {
      final hall = await ref
          .read(hallRepositoryProvider)
          .getHall(widget.business.id, widget.hallId);
      if (!mounted || gen != _hydrateGen) return;
      _nameCtrl.text = _savedName = (hall['name'] as String?) ?? '';
      _spaceType = _savedSpace = (hall['spaceType'] as String?) ?? 'indoor';
      final pkg = hall['package'];
      _editing =
          hall['packageSaved'] == true || hall['packageRevisionId'] != null;
      if (_editing && pkg is! Map) {
        throw const FormatException('Missing package data');
      }
      if (pkg is Map) {
        _saved = Map<String, dynamic>.from(pkg);
        _applyPackage(_saved);
      } else if (_spaceType == 'outdoor') {
        _facilities
          ..clear()
          ..addAll(_facilitiesOutdoor);
      }
      _savedMonths = _bookMonths.text;
      _savedNotice = _minNotice.text;
      setState(() {
        _ready = true;
        if (_quick) _step = widget.section!.index + 1;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted || gen != _hydrateGen) return;
      setState(() {
        _ready = false;
        _loadError = '$e';
      });
    }
  }

  void _applyPackage(Map<String, dynamic> m) {
    final ev = m['events'];
    if (ev is List) {
      _events
        ..clear()
        ..addAll(ev.map((e) => e.toString()));
    }
    final fac = m['facilities'];
    if (fac is List) {
      _facilities
        ..clear()
        ..addAll(fac.map((e) => e.toString()));
    }
    final catering = m['catering'];
    if (catering is Map) {
      _caterIn = _yesNoOr(catering['inHouse'], _caterIn);
      _caterOut = _yesNoOr(catering['outside'], _caterOut);
      _decorHall = _yesNoOr(catering['decorHall'], _decorHall);
      _decorOut = _yesNoOr(catering['decorOutside'], _decorOut);
    }
    final capacity = m['capacity'];
    if (capacity is Map) {
      _setNum(_seatCtrl, capacity['seat']);
      _setNum(_dineCtrl, capacity['dine']);
      _setNum(_roomsCtrl, capacity['rooms']);
    }
    final prices = m['prices'] as Map?;
    _setOptionalNum(_extra, prices?['extraNoAc']);
    _setOptionalNum(_extraAc, prices?['extraAc']);
    final offers = m['slotOffers'];
    if (offers is List) {
      for (final slot in _slots) {
        final raw = offers
            .whereType<Map>()
            .where((o) => o['id'] == slot.id)
            .firstOrNull;
        slot.enabled = raw != null && raw['enabled'] != false;
        if (raw != null) slot.load(Map<String, dynamic>.from(raw));
      }
    }
    final payment = m['payment'];
    if (payment is Map) {
      final type = payment['advanceType']?.toString();
      if (type == 'fixed' || type == 'percent') _advanceType = type!;
      _setOptionalNum(_advanceFixed, payment['advanceFixed']);
      _setOptionalNum(_advancePct, payment['advancePct']);
      _setNum(_fullDue, payment['fullDueDays']);
    }
    _cancelNote.text = m['cancelPolicyNote']?.toString() ?? '';
    _rescheduleNote.text = m['reschedulePolicyNote']?.toString() ?? '';
    final basis = m['deductionBasis']?.toString();
    if (basis == 'ADVANCE' || basis == 'TOTAL_QUOTE') _deductionBasis = basis!;
    _setNum(_bookMonths, m['bookWindowMonths']);
    _setNum(_minNotice, m['minNoticeDays']);
    final cr = m['cancelRules'];
    if (cr is List && cr.isNotEmpty) {
      _cancel = [
        for (final e in cr)
          if (e is Map) HallPolicyTier.fromJson(Map<String, dynamic>.from(e)),
      ];
      _swapFields(_cancelFields, _cancel);
    }
    final rr = m['rescheduleRules'];
    if (rr is List && rr.isNotEmpty) {
      _reschedule = [
        for (final e in rr)
          if (e is Map) HallPolicyTier.fromJson(Map<String, dynamic>.from(e)),
      ];
      _swapFields(_rescheduleFields, _reschedule);
    }
  }

  void _swapFields(List<_TierEditors> current, List<HallPolicyTier> tiers) {
    for (final field in current) {
      field.dispose();
    }
    current
      ..clear()
      ..addAll([for (final tier in tiers) _TierEditors(tier)]);
  }

  void _setOptionalNum(TextEditingController controller, dynamic value) {
    if (value == null) {
      controller.text = '';
      return;
    }
    _setNum(controller, value);
  }

  void _setNum(TextEditingController controller, dynamic value) {
    if (value == null) return;
    if (value is num && value == value.roundToDouble()) {
      controller.text = '${value.toInt()}';
      return;
    }
    controller.text = '$value';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _seatCtrl.dispose();
    _dineCtrl.dispose();
    _roomsCtrl.dispose();
    _extra.dispose();
    _extraAc.dispose();
    for (final slot in _slots) {
      slot.dispose();
    }
    for (final field in _cancelFields) {
      field.dispose();
    }
    for (final field in _rescheduleFields) {
      field.dispose();
    }
    _advanceFixed.dispose();
    _advancePct.dispose();
    _fullDue.dispose();
    _cancelNote.dispose();
    _rescheduleNote.dispose();
    _bookMonths.dispose();
    _minNotice.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildPackage() {
    final prices =
        Map<String, dynamic>.from(_saved['prices'] as Map? ?? const {});
    for (final entry
        in {'extraNoAc': _extra, if (_offersAc) 'extraAc': _extraAc}.entries) {
      final amount = int.tryParse(entry.value.text.trim());
      if (amount == null) {
        prices.remove(entry.key);
      } else {
        prices[entry.key] = amount;
      }
    }
    return {
      ..._saved,
      if (prices.isNotEmpty || _saved.containsKey('prices')) 'prices': prices,
      'events': _events.toList(),
      'facilities': _facilities.toList(),
      'catering': {
        'inHouse': _caterIn,
        'outside': _caterOut,
        'decorHall': _decorHall,
        'decorOutside': _decorOut,
      },
      'capacity': {
        'seat': int.parse(_seatCtrl.text.trim()),
        'dine': int.parse(_dineCtrl.text.trim()),
        'rooms': int.parse(_roomsCtrl.text.trim()),
      },
      'slotOffers': [for (final slot in _slots) slot.data(_offersAc)],
      'payment': {
        'advanceType': _advanceType,
        'advanceFixed': _advanceType == 'fixed'
            ? int.parse(_advanceFixed.text.trim())
            : _storedWhole(_advanceFixed.text, min: 0, max: 100000000),
        'advancePct': _advanceType == 'percent'
            ? int.parse(_advancePct.text.trim())
            : _storedWhole(_advancePct.text, min: 0, max: 100),
        'fullDueDays': int.parse(_fullDue.text.trim()),
      },
      'deductionBasis': _deductionBasis,
      'cancelRules': _cancel.map((e) => e.toJson()).toList(),
      'rescheduleRules': _reschedule.map((e) => e.toJson()).toList(),
      'cancelPolicyNote': _cancelNote.text.trim(),
      'reschedulePolicyNote': _rescheduleNote.text.trim(),
      'bookWindowMonths': int.parse(_bookMonths.text.trim()),
      'minNoticeDays': int.parse(_minNotice.text.trim()),
    };
  }

  String? _validateStep(int step) {
    if (step == 1 && _events.isEmpty) {
      return 'Select at least one event type';
    }
    if (step == 2) {
      if (_nameCtrl.text.trim().isEmpty) return 'Enter a space name';
      final seat =
          _whole(_seatCtrl.text, 'Seating capacity', min: 0, max: 100000);
      if (seat != null) return seat;
      final dine =
          _whole(_dineCtrl.text, 'Dining capacity', min: 0, max: 100000);
      if (dine != null) return dine;
      final rooms = _whole(_roomsCtrl.text, 'Private / changing rooms',
          min: 0, max: 10000);
      if (rooms != null) return rooms;
      if (_quick &&
          _savedSpace != 'outdoor' &&
          !_offersAc &&
          _slots.any((s) => s.enabled && s.offerAc)) {
        return 'Turn off With AC in Pricing & packages before removing the AC amenity.';
      }
    }
    if (step == 3) {
      if (!_slots.any((slot) => slot.enabled)) {
        return 'Enable at least one slot';
      }
      for (final id in [..._slots.map((s) => s.id), 'extra']) {
        final problem = _priceError(id);
        if (problem != null) {
          if (_step == 3) setState(() => _expanded = id);
          return problem;
        }
      }
    }
    if (step == 4) {
      final advance = _advanceType == 'percent'
          ? _whole(_advancePct.text, 'Advance percent', min: 0, max: 100)
          : _whole(
              _advanceFixed.text,
              'Advance amount',
              min: 0,
              max: 100000000,
            );
      if (advance != null) return advance;
      final due = _whole(_fullDue.text, 'Full payment due', min: 0, max: 3650);
      if (due != null) return due;
      final window = _whole(_bookMonths.text, 'Book window', min: 1, max: 36);
      if (window != null) return window;
      final notice =
          _whole(_minNotice.text, 'Minimum notice', min: 0, max: 365);
      if (notice != null) return notice;
      final policies = _readPolicies();
      if (policies != null) return policies;
      return validatePolicyTiers(_cancel, 'cancelRules') ??
          validatePolicyTiers(_reschedule, 'rescheduleRules');
    }
    return null;
  }

  String? _priceError(String id) {
    if (id == 'extra') {
      for (final ctrl in [_extra, if (_offersAc) _extraAc]) {
        if (ctrl.text.trim().isNotEmpty) {
          final issue =
              _whole(ctrl.text, 'Extra charge', min: 0, max: 100000000);
          if (issue != null) return issue;
        }
      }
      return null;
    }
    return _slots.firstWhere((slot) => slot.id == id).error(_offersAc);
  }

  String? _readPolicies() {
    String? invalid(List<_TierEditors> fields, String name) {
      for (final field in fields) {
        if (int.tryParse(field.min.text.trim()) == null) {
          return '$name min days must be a whole number';
        }
        final maxText = field.max.text.trim();
        if (maxText.isNotEmpty && int.tryParse(maxText) == null) {
          return '$name max days must be a whole number, or blank for no upper limit';
        }
        if (int.tryParse(field.pct.text.trim()) == null) {
          return '$name deduction percent must be a whole number';
        }
      }
      return null;
    }

    final cancel = invalid(_cancelFields, 'Cancellation');
    if (cancel != null) return cancel;
    final reschedule = invalid(_rescheduleFields, 'Reschedule');
    if (reschedule != null) return reschedule;
    _cancel = [for (final field in _cancelFields) field.read()];
    _reschedule = [for (final field in _rescheduleFields) field.read()];
    return null;
  }

  void _go(int step) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = step;
      _expanded = null;
      _rescheduling = false;
    });
  }

  void _edit(int step) {
    _beforeEdit =
        (name: _nameCtrl.text, space: _spaceType, package: _buildPackage());
    _go(step);
  }

  Future<void> _back() async {
    if (_saving) return;
    if (_focused) {
      final discard = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: const Text('Discard changes?'),
                content: Text(_quick
                    ? 'Your saved package will stay unchanged.'
                    : 'Return to review without changes to this section?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Keep editing')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Discard')),
                ],
              ));
      if (!mounted || discard != true) return;
      if (_beforeEdit case final draft?) {
        _nameCtrl.text = draft.name;
        _spaceType = draft.space;
        _applyPackage(draft.package);
        _beforeEdit = null;
        _go(5);
        return;
      }
    } else if (_step > 1) {
      _go(_step - 1);
      return;
    }
    Navigator.pop(context);
  }

  Future<void> _next() async {
    if (_saving || !_ready) return;
    final problem = _validateStep(_step);
    if (problem != null) {
      showGxSnack(context, problem, type: GxSnackType.error);
      return;
    }
    if (_step == 2 && !_offersAc) {
      for (final slot in _slots) {
        slot.offerNoAc = true;
      }
    }
    if (_beforeEdit != null) {
      _beforeEdit = null;
      _go(5);
    } else if (_quick || _step == 5) {
      await _save();
    } else {
      _go(_step + 1);
    }
  }

  // The endpoint versions the entire package. A focused edit must leave all
  // unrelated values untouched, including fields from earlier app versions.
  Map<String, dynamic> _payload() {
    final draft = _buildPackage();
    if (!_quick) return draft;
    final keys = switch (widget.section!) {
      HallPackageSection.events => const ['events'],
      HallPackageSection.venue => const ['facilities', 'capacity', 'catering'],
      HallPackageSection.pricing => const ['slotOffers', 'prices'],
      HallPackageSection.policies => const [
          'payment',
          'deductionBasis',
          'cancelRules',
          'rescheduleRules',
          'cancelPolicyNote',
          'reschedulePolicyNote',
          'bookWindowMonths',
          'minNoticeDays'
        ],
    };
    return {
      ...draft,
      ..._saved,
      for (final key in keys)
        if (draft.containsKey(key)) key: draft[key]
    };
  }

  Future<void> _save() async {
    for (final step in [1, 2, 3, 4]) {
      final problem = _validateStep(step);
      if (problem != null) {
        showGxSnack(context, problem, type: GxSnackType.error);
        return;
      }
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      final repo = ref.read(hallRepositoryProvider);
      final name = _nameCtrl.text.trim();
      final package = _payload();
      if (name != _savedName || _spaceType != _savedSpace) {
        await repo.patchHall(widget.business.id, widget.hallId,
            {'name': name, 'spaceType': _spaceType});
        if (!mounted) return;
        _savedName = name;
        _savedSpace = _spaceType;
      }
      await repo.savePackage(widget.business.id, widget.hallId, package);
      if (!mounted) return;
      ref.invalidate(serviceSubscriptionProvider(widget.business.id));
      showGxSnack(context, _editing ? 'Changes saved' : 'Hall setup complete');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      if (await handleServiceRestriction(context, ref, widget.business, e) ||
          !mounted) {
        return;
      }
      showGxSnack(context, '$e', type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = [
      'Event types',
      _quick ? 'Edit hall profile & amenities' : 'Hall details',
      'Pricing & packages',
      'Payment & policies',
      'Review & save'
    ][_step - 1];
    final action = _saving
        ? 'Saving…'
        : _quick
            ? 'Save changes'
            : _beforeEdit != null
                ? 'Done · review'
                : switch (_step) {
                    5 => _editing ? 'Update package' : 'Save hall package',
                    4 => 'Continue to review',
                    _ => 'Continue'
                  };
    return PopScope(
      canPop: !_focused && _step == 1 && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(title,
              maxLines: 2,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          toolbarHeight: 68,
          leading: BackButton(onPressed: _saving ? null : _back),
        ),
        body: _loadError != null
            ? _loadFailed()
            : !_ready
                ? const Center(child: CircularProgressIndicator())
                : AbsorbPointer(
                    absorbing: _saving,
                    child: ListView(
                      key: ValueKey(_step),
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      children: [
                        if (!_focused) ...[
                          Row(children: [
                            Text('Step $_step of 5',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(width: 10),
                            Expanded(
                                child: Text(
                                    [
                                      'Event selection',
                                      'Venue profile',
                                      'Slot pricing',
                                      'Payment terms',
                                      'Final review'
                                    ][_step - 1],
                                    textAlign: TextAlign.end)),
                          ]),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                              value: _step / 5,
                              borderRadius: BorderRadius.circular(6),
                              minHeight: 6),
                          const SizedBox(height: 18),
                        ] else
                          Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(_nameCtrl.text,
                                  style:
                                      Theme.of(context).textTheme.titleMedium)),
                        switch (_step) {
                          1 => _step1(),
                          2 => _step2(),
                          3 => _step3(),
                          4 => _step4(),
                          _ => _step5()
                        },
                      ],
                    )),
        bottomNavigationBar: !_ready
            ? null
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: GxButton(label: action, onTap: _saving ? null : _next),
                )),
      ),
    );
  }

  Widget _loadFailed() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'The saved package could not be loaded. Saving now would replace it with defaults.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(_loadError!, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          GxButton(label: 'Try again', onTap: _hydrate),
        ],
      ),
    );
  }

  String _eventLabel(String id) => switch (id) {
        'corporate' => 'Corporate event',
        'religious' => 'Religious function',
        _ => id.isEmpty ? id : '${id[0].toUpperCase()}${id.substring(1)}',
      };

  Widget _step1() => _panel('Which events do you host?', [
        const Text('Choose all that apply. Select at least one event type.'),
        const SizedBox(height: 12),
        for (final id in {..._eventOptions, ..._events})
          Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 8),
              color:
                  _events.contains(id) ? context.gx.accentSoft : context.gx.bg,
              child: CheckboxListTile(
                secondary: Icon(
                    switch (id) {
                      'wedding' => Icons.favorite_outline,
                      'reception' => Icons.local_dining,
                      'engagement' => Icons.diamond_outlined,
                      'birthday' => Icons.cake_outlined,
                      'baptism' => Icons.church_outlined,
                      'anniversary' => Icons.celebration_outlined,
                      'corporate' => Icons.business_outlined,
                      'conference' => Icons.mic_none,
                      _ => Icons.event_outlined,
                    },
                    color: businessAccent(context)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                title: Text(_eventLabel(id),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                value: _events.contains(id),
                onChanged: (value) => setState(() {
                  if (value == true) {
                    _events.add(id);
                  } else {
                    _events.remove(id);
                  }
                }),
              )),
      ]);

  Widget _choices(Map<String, String> labels, String selected,
          ValueChanged<String> choose) =>
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final e in labels.entries)
          ChoiceChip(
              label: Text(e.value),
              selected: e.key == selected,
              onSelected: (_) => choose(e.key)),
      ]);

  Widget _number(String label, TextEditingController ctrl) => GxTextField(
        controller: ctrl,
        label: label,
        keyboardType: TextInputType.number,
        blur: false,
      );

  Widget _step2() {
    final options =
        _spaceType == 'outdoor' ? _facilitiesOutdoor : _facilitiesIndoor;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _panel(
          'Hall profile',
          [
            Text(widget.business.name,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            if (widget.business.address case final String address)
              Text(address),
            const SizedBox(height: 12),
            GxTextField(
                controller: _nameCtrl, label: 'Space name', blur: false),
            const SizedBox(height: 12),
            _choices(
                const {'indoor': 'Indoor', 'outdoor': 'Outdoor'},
                _spaceType,
                (v) => setState(() {
                      if (_spaceType == v) return;
                      _spaceType = v;
                      if (v == 'outdoor') {
                        _facilities.remove('AC');
                      } else {
                        _facilities.remove('Parking');
                      }
                    })),
          ],
          icon: Icons.account_balance_outlined),
      _panel(
          'Capacity',
          [
            Row(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _number('Seating capacity', _seatCtrl)),
                  Expanded(child: _number('Dining capacity', _dineCtrl)),
                ]),
            const SizedBox(height: 10),
            _number('Private / changing rooms', _roomsCtrl),
          ],
          icon: Icons.groups_outlined),
      _panel(
          'Amenities & facilities',
          [
            Wrap(spacing: 6, runSpacing: 5, children: [
              for (final item in {...options, ..._facilities})
                FilterChip(
                    label: Text(item),
                    selected: _facilities.contains(item),
                    onSelected: (v) => setState(() {
                          if (v) {
                            _facilities.add(item);
                          } else {
                            _facilities.remove(item);
                          }
                        })),
            ]),
          ],
          icon: Icons.checklist),
      _panel(
          'Catering & decoration',
          [
            const Text('Separate services are outside the hall rent.'),
            _service('In-house catering', _caterIn, (v) => _caterIn = v),
            _service(
                'Outside catering allowed', _caterOut, (v) => _caterOut = v),
            _service('Decoration by hall', _decorHall, (v) => _decorHall = v),
            _service(
                'Outside decoration allowed', _decorOut, (v) => _decorOut = v),
          ],
          icon: Icons.restaurant_outlined),
    ]);
  }

  Widget _service(String name, String value, ValueChanged<String> onChange) =>
      SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(name),
          value: value == 'yes',
          onChanged: (v) => setState(() => onChange(v ? 'yes' : 'no')));

  Widget _panel(String title, List<Widget> children,
      {IconData? icon, Widget? trailing}) {
    final colors = context.gx;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 0,
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.border),
      ),
      child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              if (icon != null) ...[
                Icon(icon, size: 22, color: businessAccent(context)),
                const SizedBox(width: 10),
              ],
              Expanded(
                  child: Text(title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700, color: colors.ink))),
              if (trailing != null) trailing,
            ]),
            if (children.isNotEmpty) ...[
              const SizedBox(height: 16),
              ...children,
            ],
          ])),
    );
  }

  Widget _labelValue(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              flex: 5,
              child: Text(label,
                  style: TextStyle(
                      color: context.gx.ink.withValues(alpha: 0.65)))),
          const SizedBox(width: 12),
          Expanded(
              flex: 6,
              child: Text(value,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: context.gx.ink))),
        ]),
      );

  String _money(String raw) {
    final value = num.tryParse(raw.trim());
    return value == null
        ? '—'
        : NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0)
            .format(value);
  }

  Widget _step3() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_offersAc
            ? 'Set booking times, rent, discounts and AC usage. Prices include GST.'
            : 'Set booking times and one GST-inclusive price per slot.'),
        const SizedBox(height: 12),
        for (final slot in _slots) _slotCard(slot),
        _panel(
            'Extra hours',
            [
              const Text('Optional hourly rate beyond the booked slot.'),
              if (_expanded == 'extra') ...[
                const SizedBox(height: 12),
                _number(
                    _offersAc ? 'Without AC (₹/hr)' : 'Extra hour (₹)', _extra),
                if (_offersAc) _number('With AC (₹/hr)', _extraAc),
                const Text(
                    'Enter 0 for no charge. Leave blank to agree with the customer.'),
                _done(),
              ] else ...[
                _extraSummary(),
                _editPrice('extra', 'Edit extra charges'),
              ],
            ],
            icon: Icons.more_time),
      ]);

  Widget _extraSummary() => Column(children: [
        _labelValue(_offersAc ? 'Without AC / hour' : 'Per extra hour',
            _extra.text.trim().isEmpty ? 'On request' : _money(_extra.text)),
        if (_offersAc)
          _labelValue(
              'With AC / hour',
              _extraAc.text.trim().isEmpty
                  ? 'On request'
                  : _money(_extraAc.text)),
      ]);

  void _expand(String? id) {
    final issue = _expanded == null ? null : _priceError(_expanded!);
    if (issue != null) {
      showGxSnack(context, issue, type: GxSnackType.error);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _expanded = id);
  }

  Widget _done() => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: FilledButton(
          onPressed: () => _expand(null), child: const Text('Done')));

  Widget _editPrice(String id, String label) => OutlinedButton.icon(
      onPressed: () => _expand(id),
      iconAlignment: IconAlignment.end,
      icon: const Icon(Icons.chevron_right),
      label: Text(label));

  Widget _slotCard(_Slot slot) {
    final expanded = _expanded == slot.id;
    return _panel(
        slot.label,
        [
          if (!slot.enabled)
            const Text('Off · This slot is hidden from customers.')
          else if (!expanded) ...[
            _slotSummary(slot),
            const SizedBox(height: 10),
            _editPrice(slot.id, 'Edit ${slot.label}'),
          ] else ...[
            const Text('Booking time',
                style: TextStyle(fontWeight: FontWeight.bold)),
            _timeRow(slot.opens, slot.closes),
            Text(slot.duration > 0
                ? 'Booking duration · ${_timeSpan(slot.duration)} · IST'
                : 'Choose an end time after the start.'),
            _priceEditor(slot, false),
            if (_offersAc) _priceEditor(slot, true),
            _done(),
          ],
        ],
        icon: switch (slot.id) {
          'morning' => Icons.wb_sunny_outlined,
          'evening' => Icons.nightlight_outlined,
          _ => Icons.calendar_today_outlined
        },
        trailing: Switch.adaptive(
            value: slot.enabled,
            onChanged: (v) {
              setState(() {
                slot.enabled = v;
                if (!v && expanded) _expanded = null;
                if (v && _expanded == null) _expanded = slot.id;
                if (!_offersAc) slot.offerNoAc = true;
              });
            }));
  }

  Widget _slotSummary(_Slot slot) {
    final choices = [
      if (slot.offerNoAc) false,
      if (_offersAc && slot.offerAc) true
    ];
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(
              '${slot.opens.text} – ${slot.closes.text} IST · ${_timeSpan(slot.duration)}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          if (choices.isEmpty) const Text('Choose at least one price option.'),
          Row(
              spacing: 8,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final ac in choices) Expanded(child: _priceCell(slot, ac)),
              ]),
          if (_offersAc && slot.offerAc)
            Text(slot.acSummary,
                style: TextStyle(color: businessAccent(context), fontSize: 13)),
        ]);
  }

  Widget _priceCell(_Slot slot, bool ac) {
    final total = slot.customerPrice(ac);
    final discount = ac ? slot.discountAc : slot.discountNoAc;
    return Container(
      decoration: BoxDecoration(
          color: context.gx.accentSoft,
          borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.all(10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            ac
                ? 'With AC'
                : _offersAc
                    ? 'Without AC'
                    : 'Slot rent',
            style: const TextStyle(fontSize: 13)),
        Text(total == null ? 'Set price' : _money('$total'),
            style: TextStyle(
                fontWeight: FontWeight.bold,
                color: businessAccent(context),
                fontSize: 17)),
        if (discount) ...[
          Text(_money((ac ? slot.priceAc : slot.price).text),
              style: const TextStyle(
                  fontSize: 12, decoration: TextDecoration.lineThrough)),
          Text('${(ac ? slot.pctAc : slot.pct).text}% off',
              style: const TextStyle(fontSize: 12)),
        ],
      ]),
    );
  }

  Widget _timeRow(TextEditingController start, TextEditingController end,
      {_Slot? ac}) {
    Widget clock(String label, TextEditingController ctrl) => Expanded(
        child: Builder(
            builder: (context) => OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          vertical: 10, horizontal: 4)),
                  onPressed: () async {
                    final mins = HallSlotOptions.minutes(ctrl.text) ?? 0;
                    final value = await showTimePicker(
                        context: context,
                        helpText: label,
                        initialTime:
                            TimeOfDay(hour: mins ~/ 60, minute: mins % 60));
                    if (!mounted || value == null) return;
                    setState(() {
                      ctrl.text =
                          '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
                      ac?.calculateHours();
                    });
                  },
                  child: Column(children: [
                    Text(label),
                    Text(ctrl.text,
                        style: const TextStyle(fontWeight: FontWeight.bold))
                  ]),
                )));
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(spacing: 8, children: [
          clock(ac == null ? 'From' : 'AC starts', start),
          clock(ac == null ? 'To' : 'AC ends', end),
        ]));
  }

  Widget _priceEditor(_Slot slot, bool ac) {
    final price = ac ? slot.priceAc : slot.price;
    final discount = ac ? slot.pctAc : slot.pct;
    final offered = ac ? slot.offerAc : slot.offerNoAc;
    final discounted = ac ? slot.discountAc : slot.discountNoAc;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      elevation: 0,
      color: context.gx.bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (_offersAc)
                  SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(ac ? 'With AC' : 'Without AC',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      value: offered,
                      onChanged: (v) => setState(() {
                            if (ac) {
                              slot.offerAc = v;
                            } else {
                              slot.offerNoAc = v;
                            }
                          }))
                else
                  const Text('Slot rent'),
                if (offered) ...[
                  _number('Rent (₹, GST incl.)', price),
                  SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Offer a discount'),
                      value: discounted,
                      onChanged: (v) => setState(() {
                            if (ac) {
                              slot.discountAc = v;
                            } else {
                              slot.discountNoAc = v;
                            }
                          })),
                  if (discounted) _number('Discount (%)', discount),
                  ListenableBuilder(
                      listenable: Listenable.merge([price, discount]),
                      builder: (context, _) {
                        final total = slot.customerPrice(ac);
                        return _labelValue('Customer pays',
                            total == null ? '—' : _money('$total'));
                      }),
                  if (ac) ...[
                    const Divider(),
                    const Text('AC usage included in price',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    for (final entry in const {
                      'full': 'Entire booking',
                      'flexible': 'Limited hours · Flexible',
                      'fixed': 'Limited hours · Fixed schedule',
                    }.entries)
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(entry.value),
                          leading: Icon(entry.key == slot.mode
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off),
                          selected: entry.key == slot.mode,
                          onTap: () =>
                              setState(() => slot.chooseMode(entry.key))),
                    if (slot.mode == 'fixed')
                      _timeRow(slot.from, slot.to, ac: slot)
                    else if (slot.mode == 'flexible') ...[
                      GxTextField(
                          controller: slot.hours,
                          label: 'AC hours included',
                          blur: false,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true)),
                      const Text('Agree on AC timing with the customer.'),
                    ],
                    ListenableBuilder(
                        listenable: slot.hours,
                        builder: (_, __) => Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Customer will see',
                                      style: TextStyle(fontSize: 12)),
                                  Text(slot.acSummary,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600)),
                                ])),
                  ],
                ],
              ])),
    );
  }

  Widget _step4() {
    final paid = ref.watch(serviceSubscriptionProvider(widget.business.id));
    final fields = _rescheduling ? _rescheduleFields : _cancelFields;
    final full = _deductionBasis == 'TOTAL_QUOTE';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _panel(
          'Advance payment',
          [
            const Text(
                'How much does the customer pay you directly to reserve the hall?'),
            _choices(const {'fixed': 'Fixed amount', 'percent': 'Percentage'},
                _advanceType, (v) => setState(() => _advanceType = v)),
            const SizedBox(height: 10),
            if (_advanceType == 'fixed')
              _number('Advance amount (₹)', _advanceFixed)
            else
              _number('Percentage of hall rent', _advancePct),
            const SizedBox(height: 10),
            _number('Balance due (days before event)', _fullDue),
            const Text('Enter 0 if due on the event day.'),
            const SizedBox(height: 14),
            _example(),
          ],
          icon: Icons.payments_outlined),
      _panel(
          'Cancellation & rescheduling',
          [
            const Text('Deduct a percentage of the selected amount.'),
            _choices(
                const {'ADVANCE': 'Advance paid', 'TOTAL_QUOTE': 'Total quote'},
                _deductionBasis,
                (v) => setState(() => _deductionBasis = v)),
            const Divider(height: 24),
            _choices(
                const {'cancel': 'Cancellation', 'move': 'Rescheduling'},
                _rescheduling ? 'move' : 'cancel',
                (v) => setState(() => _rescheduling = v == 'move')),
            const SizedBox(height: 10),
            Text(
                '${_rescheduling ? 'Rescheduling' : 'Cancellation'} deductions apply to the ${full ? 'total quote' : 'advance paid'}.'),
            const SizedBox(height: 6),
            const Text(
                'Enter consecutive days before the event. Leave the last maximum blank.',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            const Row(spacing: 6, children: [
              Expanded(child: Text('Min days')),
              Expanded(child: Text('Max days')),
              Expanded(child: Text('Deduct %')),
              SizedBox(width: 44),
            ]),
            for (final (i, field) in fields.indexed)
              Padding(
                  key: ObjectKey(field),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(spacing: 6, children: [
                    for (final (label, ctrl) in [
                      ('Minimum days', field.min),
                      ('Maximum days', field.max),
                      ('Deduction percent', field.pct)
                    ])
                      Expanded(
                          child: Semantics(
                              label: '$label, rule ${i + 1}',
                              child: TextField(
                                controller: ctrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 12),
                                    border: OutlineInputBorder()),
                              ))),
                    SizedBox(
                        width: 44,
                        child: IconButton(
                            tooltip: 'Remove rule ${i + 1}',
                            onPressed: fields.length < 2
                                ? null
                                : () => _removeRule(fields, i),
                            icon: const Icon(Icons.close))),
                  ])),
            OutlinedButton.icon(
                onPressed: () => _addRule(fields),
                icon: const Icon(Icons.add),
                label: const Text('Add a rule')),
            const SizedBox(height: 12),
            GxTextField(
                key: ValueKey(_rescheduling),
                controller: _rescheduling ? _rescheduleNote : _cancelNote,
                label: 'Extra instructions (optional)',
                hint: _rescheduling
                    ? 'New date subject to availability'
                    : 'Refunds processed within 7 working days',
                keyboardType: TextInputType.multiline,
                maxLines: 3,
                blur: false),
          ],
          icon: Icons.event_repeat_outlined),
      _panel(
          'Booking window',
          [
            paid.when(
              loading: () => const LinearProgressIndicator(),
              error: (_, __) => TextButton(
                  onPressed: () => ref.invalidate(
                      serviceSubscriptionProvider(widget.business.id)),
                  child: const Text('Could not load calendar access. Retry')),
              data: (sub) => sub.current.onlineCalendar
                  ? Column(spacing: 10, children: [
                      _number('Book window (months)', _bookMonths),
                      _number('Min notice (days)', _minNotice)
                    ])
                  : ServicePlanNotice(
                      business: widget.business,
                      subscription: sub,
                      feature: ServiceFeature.onlineCalendar),
            ),
          ],
          icon: Icons.calendar_month_outlined),
    ]);
  }

  void _addRule(List<_TierEditors> fields) {
    final last = fields.last;
    final upper = int.tryParse(last.max.text.trim()) ??
        int.tryParse(last.min.text.trim());
    if (upper == null) {
      showGxSnack(context, 'Complete the last rule before adding another one.',
          type: GxSnackType.error);
      return;
    }
    setState(() {
      last.max.text = '$upper';
      fields.add(_TierEditors(HallPolicyTier(
          minDaysBeforeEvent: upper + 1,
          maxDaysBeforeEvent: null,
          deductionPercent: 0)));
    });
  }

  void _removeRule(List<_TierEditors> fields, int index) {
    setState(() {
      final removed = fields.removeAt(index);
      if (index == 0) {
        fields.first.min.text = '0';
      } else {
        fields[index - 1].max.text = removed.max.text;
      }
      removed.dispose();
    });
  }

  Widget _example() {
    final slot = _slots.where((s) => s.enabled).firstOrNull;
    if (slot == null) return const SizedBox.shrink();
    final total = slot.customerPrice(!slot.offerNoAc);
    if (total == null) return const SizedBox.shrink();
    final pct = _advanceType == 'percent';
    final ctrl = pct ? _advancePct : _advanceFixed;
    return ListenableBuilder(
        listenable: Listenable.merge([ctrl, _fullDue]),
        builder: (context, _) {
          final input =
              _storedWhole(ctrl.text, min: 0, max: pct ? 100 : 100000000);
          final days = _storedWhole(_fullDue.text, min: 0, max: 3650);
          if (input == null || days == null) {
            return const Text(
                'Enter valid payment terms to preview the advance.');
          }
          final advance =
              pct ? (total * input + 50) ~/ 100 : input.clamp(0, total);
          return Container(
              decoration: BoxDecoration(
                  color: context.gx.accentSoft,
                  borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.all(12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Payment example',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    Text('${slot.label} · ${_money('$total')} hall rent'),
                    _labelValue('Advance to reserve', _money('$advance')),
                    _labelValue(
                        'Remaining balance', _money('${total - advance}')),
                    Text(days == 0
                        ? 'Balance due on the event day.'
                        : 'Balance due $days ${days == 1 ? 'day' : 'days'} before the event.'),
                    if (!pct && input > total)
                      const Text('The advance is capped at the hall rent.'),
                  ]));
        });
  }

  Widget _reviewSection(String title, int step, List<Widget> children) =>
      _panel(title, children,
          trailing: TextButton(
              key: ValueKey('hall-edit-$step'),
              onPressed: () => _edit(step),
              child: const Text('Edit')));

  Widget _policyTable(String title, List<_TierEditors> fields, String note) =>
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('${fields.length} rules'),
        children: [
          _labelValue('Notice', 'Deduction'),
          for (final field in fields)
            _labelValue(_dayRange(field), '${field.pct.text.trim()}%'),
          if (note.trim().isNotEmpty) Text(note.trim()),
        ],
      );
  String _dayRange(_TierEditors field) {
    final min = field.min.text.trim();
    final max = field.max.text.trim();
    if (min == '0' && max == '0') return 'Event day';
    if (max.isEmpty) return '$min+ days';
    if (min == max) return '$min day${min == '1' ? '' : 's'}';
    return '$min–$max days';
  }

  Widget _tags(Iterable<String> labels) =>
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final label in labels)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
                color: context.gx.accentSoft,
                borderRadius: BorderRadius.circular(16)),
            child: Text(label,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          )
      ]);

  Widget _step5() {
    final enabled = _slots.where((s) => s.enabled);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _panel(
          _nameCtrl.text.trim(),
          [
            Text(
                '${widget.business.name} · ${_spaceType == 'outdoor' ? 'Outdoor' : 'Indoor'}'),
            const Text('Review your details. Edit any section before saving.'),
          ],
          icon: Icons.check_circle_outline),
      _reviewSection('Event types', 1, [
        Text('${_events.length} selected'),
        const SizedBox(height: 8),
        _tags(_events.map(_eventLabel)),
      ]),
      _reviewSection('Hall details', 2, [
        Row(spacing: 6, children: [
          for (final (title, ctrl) in [
            ('Seating', _seatCtrl),
            ('Dining', _dineCtrl),
            ('Rooms', _roomsCtrl)
          ])
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(title, style: const TextStyle(fontSize: 13)),
                  Text(ctrl.text.trim(),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 18)),
                ])),
        ]),
        const SizedBox(height: 12),
        FutureBuilder<Map<String, dynamic>>(
          future: _venue,
          builder: (context, snapshot) {
            final parking = snapshot.data?['commonParking'];
            if (parking is! Map) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                  'Shared parking · ${parking['car'] ?? 0} cars · ${parking['bike'] ?? 0} bikes'),
            );
          },
        ),
        _tags(_facilities),
        ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Catering & decoration'),
            children: [
              const Text('Separate services are outside the hall rent.'),
              _labelValue('In-house catering',
                  _caterIn == 'yes' ? 'Available' : 'Unavailable'),
              _labelValue('Outside catering',
                  _caterOut == 'yes' ? 'Allowed' : 'Unavailable'),
              _labelValue('Decoration by hall',
                  _decorHall == 'yes' ? 'Available' : 'Unavailable'),
              _labelValue('Outside decoration',
                  _decorOut == 'yes' ? 'Allowed' : 'Unavailable'),
            ]),
      ]),
      _reviewSection('Pricing & packages', 3, [
        Text(
            'GST included · ${enabled.length} enabled ${enabled.length == 1 ? 'slot' : 'slots'}'),
        for (final slot in enabled) ...[
          const Divider(height: 24),
          Text(slot.label, style: const TextStyle(fontWeight: FontWeight.bold)),
          _slotSummary(slot),
        ],
        const Divider(height: 24),
        const Text('Extra hours',
            style: TextStyle(fontWeight: FontWeight.bold)),
        _extraSummary(),
      ]),
      _reviewSection('Payment & policies', 4, [
        _labelValue(
            'Advance payment',
            _advanceType == 'percent'
                ? '${_advancePct.text}% of hall rent'
                : _money(_advanceFixed.text)),
        _labelValue(
            'Balance due',
            _fullDue.text.trim() == '0'
                ? 'On the event day'
                : '${_fullDue.text} days before event'),
        _labelValue('Booking window', '${_bookMonths.text} months ahead'),
        _labelValue('Minimum notice', '${_minNotice.text} days'),
        _labelValue('Deduct from',
            _deductionBasis == 'TOTAL_QUOTE' ? 'Total quote' : 'Advance paid'),
        _policyTable('Cancellation', _cancelFields, _cancelNote.text),
        _policyTable('Rescheduling', _rescheduleFields, _rescheduleNote.text),
      ]),
    ]);
  }
}

class _TierEditors {
  _TierEditors(HallPolicyTier tier)
      : min = TextEditingController(text: '${tier.minDaysBeforeEvent}'),
        max = TextEditingController(
            text: tier.maxDaysBeforeEvent?.toString() ?? ''),
        pct = TextEditingController(text: '${tier.deductionPercent}');

  final TextEditingController min;
  final TextEditingController max;
  final TextEditingController pct;

  HallPolicyTier read() {
    final maxText = max.text.trim();
    return HallPolicyTier(
      minDaysBeforeEvent: int.parse(min.text.trim()),
      maxDaysBeforeEvent: maxText.isEmpty ? null : int.parse(maxText),
      deductionPercent: int.parse(pct.text.trim()),
    );
  }

  void dispose() {
    min.dispose();
    max.dispose();
    pct.dispose();
  }
}

String _yesNoOr(dynamic value, String fallback) {
  final text = value?.toString();
  if (text == 'yes' || text == 'no') return text!;
  return fallback;
}

int? _storedWhole(String raw, {required int min, required int max}) {
  final value = int.tryParse(raw.trim());
  if (value == null || value < min || value > max) return null;
  return value;
}

String? _whole(String raw, String label, {required int min, required int max}) {
  final text = raw.trim();
  if (text.isEmpty) return '$label is required';
  final value = int.tryParse(text);
  if (value == null) return '$label must be a whole number';
  if (value < min || value > max) return '$label must be between $min and $max';
  return null;
}

String? _clock(String raw, String label) {
  if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(raw.trim())) {
    return '$label must be HH:MM';
  }
  return null;
}

int _minutes(String raw) {
  final parts = raw.trim().split(':');
  return int.parse(parts[0]) * 60 + int.parse(parts[1]);
}
