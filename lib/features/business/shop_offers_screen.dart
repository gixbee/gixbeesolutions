import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/models/shop_subscription.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import 'shop_subscription_screen.dart';

part 'shop_offer_terms.dart';
part 'shop_offer_editor.dart';
part 'shop_coupon_taken.dart';
part 'shop_offer_list.dart';

enum _Section { offers, claims, enquiries, operators }

final _shopRows = FutureProvider.autoDispose
    .family<List<_Record>, (String, _Section)>((ref, key) async {
  final repo = ref.watch(businessRepositoryProvider);
  final (id, section) = key;
  // Invalidate all currently visible data on plan expiry and at midnight IST.
  await ref.watch(shopSubscriptionProvider(id).future);
  return switch (section) {
    _Section.offers => repo.myShopOffers(id),
    _Section.claims => repo.shopOfferClaims(businessId: id),
    _Section.enquiries => repo.shopEnquiries(id),
    _Section.operators => repo.shopOperatorSummary(id),
  };
});

class ShopOffersScreen extends ConsumerStatefulWidget {
  const ShopOffersScreen(
      {super.key,
      required this.business,
      this.initialTab = 0,
      this.initialHistory = false,
      this.startCreating = false,
      this.isOperator = false,
      this.canManageOffers = true});
  final Business business;
  final int initialTab;
  final bool initialHistory;
  final bool startCreating;
  final bool isOperator;
  final bool canManageOffers;

  @override
  ConsumerState<ShopOffersScreen> createState() => _ShopOffersScreenState();
}

class _ShopOffersScreenState extends ConsumerState<ShopOffersScreen> {
  String get _id => widget.business.id;
  bool get _cashier => widget.isOperator && !widget.canManageOffers;
  late final AppLifecycleListener _lifecycle;
  late final Timer _poll;
  final _search = TextEditingController();
  _OfferState? _filter;
  bool _busy = false;
  late bool _history = widget.initialHistory;
  late int _pageIndex;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _pageIndex = switch (widget.initialTab) {
      1 || 2 => widget.initialTab,
      3 when !widget.isOperator => 3,
      _ => _cashier ? 2 : 0,
    };
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_busy &&
          ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refresh();
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _poll.cancel();
    _search.dispose();
    super.dispose();
  }

  void _refresh() => ref.invalidate(shopSubscriptionProvider(_id));

  // Keep the bottom button tappable immediately after pausing or saving.
  void _saved(String message) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 76),
        backgroundColor: businessActionGreen,
        duration: const Duration(seconds: 2),
        content: Text(message, style: const TextStyle(color: Colors.white)),
      ));
  }

  Future<void> _run(Future<void> Function(BusinessRepository repo) update,
      String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await update(ref.read(businessRepositoryProvider));
      if (mounted) _saved(success);
    } catch (error) {
      if (mounted) {
        showGxSnack(context, apiErrorMessage(error), type: GxSnackType.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _refresh();
      }
    }
  }

  Future<void> _confirm(String action, String message,
      Future<void> Function(BusinessRepository) update, String success) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text('$action?'),
              content: SingleChildScrollView(child: Text(message)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Back')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action)),
              ],
            ));
    if (mounted && confirmed == true) await _run(update, success);
  }

  Future<void> _edit({
    bool coupon = false,
    _Record? offer,
    _Record? source,
    _Record? repeat,
    bool linked = false,
    bool fromDashboard = false,
  }) async {
    final result = await Navigator.of(context)
        .push(ModuleRoute<({bool coupon, String message})>.business(
      builder: (_) => _OfferEditor(
        business: widget.business,
        isOperator: widget.isOperator,
        coupon: coupon,
        offer: offer,
        source: source,
        repeat: repeat,
        linked: linked,
      ),
    ));
    if (!mounted) return;
    if (result == null) {
      if (fromDashboard) Navigator.maybePop(context);
      return;
    }
    _search.clear();
    setState(() {
      _filter = null;
      _pageIndex = result.coupon ? 1 : 0;
    });
    _refresh();
    _saved(result.message);
  }

  void _openComposerOnce(ShopSubscription sub) {
    if (_started || !widget.startCreating || _cashier || _pageIndex > 1) return;
    _started = true;
    if (_pageIndex == 1 && !sub.canPublishBatch) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _edit(coupon: _pageIndex == 1, fromDashboard: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final sub = ref.watch(shopSubscriptionProvider(_id));
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(
                title: Text(switch (_pageIndex) {
                  2 => _history ? 'Coupon history' : 'Redeem coupon',
                  3 => 'Enquiries',
                  _ => _cashier ? 'Daily coupons' : 'My offers',
                }),
                actions: [
                  IconButton(
                      tooltip: 'Refresh offers and claims',
                      icon: const Icon(Icons.refresh),
                      onPressed: _busy ? null : _refresh),
                ],
              ),
              body: sub.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(
                    child: TextButton(
                        onPressed: _refresh,
                        child: Text('${apiErrorMessage(error)}\nTry again'))),
                data: (snapshot) {
                  _openComposerOnce(snapshot);
                  return SafeArea(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Column(children: [
                          if (_busy || sub.isLoading)
                            const LinearProgressIndicator(),
                          if (_pageIndex < 2 && !_cashier)
                            _OfferTabs(
                                selected: _pageIndex,
                                onSelect: (i) =>
                                    setState(() => _pageIndex = i)),
                          Expanded(child: _page(_pageIndex, snapshot)),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ));
  }

  Widget _page(int index, ShopSubscription sub) =>
      Consumer(builder: (context, ref, _) {
        final section = switch (index) {
          2 => _Section.claims,
          3 => _Section.enquiries,
          _ => _Section.offers,
        };
        final provider = _shopRows((_id, section));
        return ref.watch(provider).when(
              skipLoadingOnReload: true,
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                  child: TextButton(
                      onPressed: () => ref.invalidate(provider),
                      child: Text('${apiErrorMessage(e)}\nTry again'))),
              data: (rows) => switch (index) {
                0 => _offers(rows, sub),
                1 => _daily(rows, sub),
                2 => _CouponTaken(
                    initialHistory: widget.initialHistory,
                    onHistoryChanged: (value) =>
                        setState(() => _history = value),
                    rows: rows,
                    sub: sub,
                    shop: widget.business,
                    isOperator: widget.isOperator,
                    busy: _busy,
                    onRedeem: (row) => _confirm(
                        'Mark Redeemed',
                        "Compare the customer's coupon with ${row['code']} before marking it used.",
                        (repo) => repo.redeemShopOffer(_id, row['id']),
                        'Coupon redeemed'),
                    onCancel: (row, reason) => _run(
                        (repo) => repo.cancelShopCoupon(_id, row['id'],
                            reason: reason),
                        (row['coinsCharged'] ?? 0) > 0
                            ? 'Coupon cancelled · ${row['coinsCharged']} coins refunded'
                            : 'Coupon cancelled')),
                _ => _enquiries(
                    rows,
                    sub,
                    ref.watch(_shopRows((_id, _Section.offers))).value ??
                        const []),
              },
            );
      });

  Widget _notice(ShopSubscription sub, String message) =>
      _planNotice(widget.business, sub, widget.isOperator, message);

  Widget _offers(List<_Record> rows, ShopSubscription sub) {
    final query = _search.text.trim().toLowerCase();
    final counts = <_OfferState, int>{};
    final visible = <_Record>[];
    final linked = <Object>{};
    final today = _today;
    var total = 0;
    for (final row in rows) {
      if (row['claimMode'] == 'CLAIM') {
        if (row['serviceDate'] == today &&
            row['offerId'] != null &&
            row['status'] != 'ENDED') {
          linked.add(row['offerId']);
        }
        continue;
      }
      if (row['kind'] == 'PACKAGE') continue;
      total++;
      final status = _offerState(row, today);
      counts[status] = (counts[status] ?? 0) + 1;
      if (_filter != null && status != _filter) continue;
      if (query.isNotEmpty &&
          ![row['title'], _offerSummary(row), row['terms']?['exclusion_note']]
              .whereType<String>()
              .any((text) => text.toLowerCase().contains(query))) {
        continue;
      }
      visible.add(row);
    }
    final filtered = _filter != null || query.isNotEmpty;
    return _ShopList(
      name: 'offers',
      header: [
        if (widget.business.status != 'VERIFIED')
          const Text('Offers go live after the shop is verified.'),
        if (sub.fullOffers)
          _notice(sub,
              'Live offer limit reached. Pause an offer to free a place or save a draft.'),
        _OfferFilters(
          search: _search,
          total: total,
          counts: counts,
          value: _filter,
          select: (status) => setState(() => _filter = status),
        ),
      ],
      rows: visible,
      emptyState: _OwnerEmpty(
        icon: Icons.local_offer_outlined,
        title: filtered ? 'No matching offers' : 'No walk-in offers yet',
        message: filtered
            ? 'Try another search or filter.'
            : 'Create an offer that customers can use by visiting directly.',
        reset: !filtered
            ? null
            : () {
                _search.clear();
                setState(() => _filter = null);
              },
      ),
      item: (row) =>
          _offer(row, _offerState(row, today), linked.contains(row['id']), sub),
      label: 'Create offer',
      onCreate: _busy ? null : () => _edit(),
    );
  }

  Widget _endButton(_Record row) => TextButton(
        onPressed: _busy
            ? null
            : () => _confirm(
                  'End offer',
                  'Remove ${row['title']} from the shop?',
                  (repo) => repo.endShopOffer(_id, row['id']),
                  'Offer ended',
                ),
        child: const Text('End'),
      );

  Widget _offer(
      _Record row, _OfferState state, bool linked, ShopSubscription sub) {
    final id = row['id'] as String;
    final expired = state == _OfferState.expired;
    final enabled =
        state == _OfferState.active || state == _OfferState.scheduled;
    final canResume = !sub.fullOffers ||
        (row['validFrom'] as String? ?? '').compareTo(_today) > 0;
    return _ShopCard(children: [
      _StatusRow(
        label: state.label,
        live: state == _OfferState.active,
        warning: state == _OfferState.scheduled,
        toggle: expired || state == _OfferState.draft
            ? null
            : _OwnerSwitch(
                key: ValueKey('offer-switch-$id'),
                label: "Offer active: ${row['title']}",
                value: enabled,
                onChanged: _busy || (!enabled && !canResume)
                    ? null
                    : (on) => _run(
                          (repo) =>
                              repo.updateShopOffer(_id, id, {'paused': !on}),
                          on ? 'Offer enabled' : 'Offer paused',
                        ),
              ),
      ),
      _OfferDetails(row),
      if (linked)
        const _OfferLine(Icons.confirmation_number_outlined,
            'Listed as a daily coupon today'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        if (!expired || row['canRenew'] != false)
          OutlinedButton.icon(
              onPressed: _busy ? null : () => _edit(offer: row, linked: linked),
              icon: const Icon(Icons.edit_outlined, size: 17),
              label: Text(expired
                  ? 'Renew'
                  : state == _OfferState.draft
                      ? 'Edit draft'
                      : 'Edit')),
        if (linked)
          OutlinedButton(
              onPressed: () => setState(() => _pageIndex = 1),
              child: const Text('Manage coupon'))
        else if (state == _OfferState.active && row['usableToday'] == true)
          OutlinedButton(
              onPressed: _busy
                  ? null
                  : () {
                      if (!sub.canPublishBatch) {
                        setState(() => _pageIndex = 1);
                      } else {
                        _edit(coupon: true, source: row);
                      }
                    },
              child: const Text('Use as daily coupon')),
        if (!widget.isOperator && !expired && row['canEnd'] == true)
          _endButton(row),
      ]),
    ]);
  }

  Widget _daily(List<_Record> rows, ShopSubscription sub) {
    final now = _nowIst;
    final today = _day(now);
    final yesterday = _day(now.subtract(const Duration(days: 1)));
    final batches = rows
        .where(
            (row) => row['claimMode'] == 'CLAIM' && row['serviceDate'] == today)
        .toList();
    final canCreate = !_cashier && sub.canPublishBatch;
    final repeated =
        batches.map((b) => b['repeatFromId']).whereType<String>().toSet();
    return _ShopList(
      name: 'coupons',
      header: [
        if (widget.business.status != 'VERIFIED')
          const Text('Offers go live after the shop is verified.'),
        if (sub.needsRenewal && !_cashier)
          _RenewalNotice(
              shop: widget.business, sub: sub, isOperator: widget.isOperator)
        else if (sub.fullBatches && !_cashier)
          _notice(
              sub,
              sub.current.dailyBatches == 0
                  ? 'Upgrade to create daily coupons and repeat yesterday’s setup.'
                  : 'Daily batch limit reached. Your allowance resets at midnight IST.'),
        if (!_cashier &&
            sub.current.repeatYesterday &&
            sub.yesterdayBatches.isNotEmpty) ...[
          Text('Yesterday’s coupons',
              style: Theme.of(context).textTheme.titleMedium),
          for (final item in sub.yesterdayBatches)
            _ShopCard(children: [
              Text('${item['title']}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(
                  "${item['claimLimit'] ?? item['total']} coupons published · ${_date(yesterday)}"),
              if (repeated.contains(item['id']))
                const _OfferLine(Icons.check_rounded,
                    'Repeated today. Manage the new batch below.')
              else if (canCreate)
                OutlinedButton.icon(
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed:
                        _busy ? null : () => _edit(coupon: true, repeat: item),
                    label: const Text('Repeat for today')),
            ]),
        ],
        Text('Today’s coupons', style: Theme.of(context).textTheme.titleMedium),
        Text('${_date(today)} · expires at midnight IST'),
      ],
      rows: batches,
      emptyState: const _OwnerEmpty(
          icon: Icons.confirmation_number_outlined,
          title: 'No daily coupons yet',
          message: 'Set a quantity and let customers claim today’s offer.'),
      item: (row) => _batch(row, sub),
      label: canCreate ? 'Create daily coupon' : null,
      onCreate: _busy ? null : () => _edit(coupon: true),
    );
  }

  Widget _batch(_Record row, ShopSubscription sub) {
    final paused = row['paused'] == true;
    final ended = row['status'] == 'ENDED';
    final eligible = !ended &&
        sub.current.dailyBatches > 0 &&
        row['planEligible'] != false &&
        (paused || (row['status'] == 'LIVE' && row['isActive'] != false));
    final manage = !_cashier && eligible;
    final verified = widget.business.status == 'VERIFIED';
    final badge = switch (true) {
      _ when ended => 'Closed',
      _ when !eligible => 'Unavailable on this plan',
      _ when paused => 'Claiming off',
      _ when !verified => 'Not visible yet',
      _ when row['available'] == 0 => 'Sold out',
      _ => 'Accepting claims',
    };
    return _ShopCard(children: [
      _StatusRow(
        label: badge,
        live: badge == 'Accepting claims',
        warning: badge == 'Sold out',
        toggle: !manage
            ? null
            : _OwnerSwitch(
                key: ValueKey("batch-switch-${row['id']}"),
                value: !paused,
                label: "Accept claims for ${row['title']}",
                onChanged: _busy
                    ? null
                    : (on) => _run(
                          (repo) => repo
                              .updateShopOffer(_id, row['id'], {'paused': !on}),
                          on ? 'Claiming resumed' : 'Claiming paused',
                        ),
              ),
      ),
      _OfferDetails(row, batch: true),
      _BatchStock(row,
          eligible: eligible,
          onChange: !manage || _busy ? null : () => _changeTotal(row, sub)),
      ExpansionTile(
        key: PageStorageKey('coupon-details-${row['id']}'),
        tilePadding: EdgeInsets.zero,
        dense: true,
        title: const Text('Coupon details'),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(row['terms']?['exclusion_note'] as String? ??
              'No additional conditions.'),
          const Text(
              'Turning off claiming does not cancel existing customer coupons.'),
        ],
      ),
    ]);
  }

  Future<void> _changeTotal(_Record row, ShopSubscription sub) async {
    final form = GlobalKey<FormState>();
    final maximum = sub.current.couponsPerBatch;
    String count = '${row['total']}';
    final value = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Change total'),
              content: SingleChildScrollView(
                  child: Form(
                      key: form,
                      child: TextFormField(
                        initialValue: count,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                            labelText: 'Total coupons (1–$maximum)',
                            errorMaxLines: 3),
                        validator: (value) =>
                            _countError(value, maximum, used: _used(row)),
                        onChanged: (value) => count = value,
                      ))),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Back')),
                FilledButton(
                    onPressed: () {
                      if (form.currentState!.validate()) {
                        Navigator.pop(context, int.parse(count));
                      }
                    },
                    child: const Text('Save')),
              ],
            ));
    if (!mounted || value == null || value == row['total']) return;
    await _run((repo) => repo.updateShopOffer(_id, row['id'], {'total': value}),
        'Coupon total updated');
  }

  Widget _enquiries(
          List<_Record> rows, ShopSubscription sub, List<_Record> offers) =>
      _ShopList(
        name: 'enquiries',
        rows: rows,
        empty: 'No enquiries yet.',
        header: [
          if (sub.fullOffers)
            _notice(
                sub, 'Enquiry packages also count towards your live offers.'),
          for (final row in offers)
            if (row['kind'] == 'PACKAGE' && row['status'] != 'ENDED')
              _ShopCard(children: [
                Text('Enquiry package',
                    style: Theme.of(context).textTheme.labelMedium),
                _OfferDetails(row),
                if (row['canEnd'] == true) _endButton(row),
              ]),
        ],
        item: (row) => Card(
            child: ListTile(
                title: Text('${row['placeName']}'),
                subtitle: Text(
                    "${row['package'] ?? widget.business.shopCategory ?? 'Shop'}\n${row['message']}"))),
        label: sub.fullOffers ? null : 'Create enquiry package',
        onCreate: _busy ? null : _package,
      );

  Future<void> _package() async {
    final form = GlobalKey<FormState>();
    final fields = <String, dynamic>{'kind': 'PACKAGE'};
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Enquiry package'),
                content: SingleChildScrollView(
                    child: Form(
                        key: form,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          const Text(
                              'Customers can enquire about this package. It uses one live offer slot.'),
                          for (final field in const {
                            'title': 'Title',
                            'code': 'Code',
                            'discount': 'Price or discount'
                          }.entries)
                            TextFormField(
                                decoration:
                                    InputDecoration(labelText: field.value),
                                maxLength: field.key == 'code' ? 40 : 80,
                                validator: (v) => field.key != 'discount' &&
                                        (v ?? '').trim().isEmpty
                                    ? 'Enter a ${field.value.toLowerCase()}'
                                    : null,
                                onSaved: (v) => fields[field.key] = v?.trim()),
                        ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Back')),
                  FilledButton(
                      onPressed: () {
                        if (!form.currentState!.validate()) return;
                        form.currentState!.save();
                        Navigator.pop(context, true);
                      },
                      child: const Text('Publish')),
                ]));
    if (!mounted || confirmed != true) return;
    await _run((repo) => repo.createShopOffer(_id, fields),
        'Enquiry package published');
  }
}

Widget _planNotice(
        Business shop, ShopSubscription sub, bool isOperator, String message) =>
    isOperator
        ? Text(message)
        : ShopPlanNotice(
            business: shop, message: message, suggestedPlan: sub.nextPlan);

class _RenewalNotice extends StatelessWidget {
  const _RenewalNotice(
      {required this.shop, required this.sub, required this.isOperator});
  final Business shop;
  final ShopSubscription sub;
  final bool isOperator;

  @override
  Widget build(BuildContext context) => _ShopCard(children: [
        Text(
            'Your plan expires before midnight IST. ${isOperator ? 'Ask the owner to renew' : 'Renew'} so new coupons stay valid all day.'),
        if (!isOperator)
          TextButton.icon(
              onPressed: () => Navigator.of(context).push(
                  ModuleRoute<void>.business(
                      builder: (_) => ShopSubscriptionScreen(business: shop))),
              icon: const Icon(Icons.autorenew),
              label: Text('Renew ${sub.current.name}')),
      ]);
}

class _ShopList extends StatelessWidget {
  const _ShopList(
      {required this.name,
      required this.rows,
      required this.item,
      this.empty = '',
      this.header = const [],
      this.emptyState,
      this.label,
      this.onCreate});
  final String name;
  final List<_Record> rows;
  final List<Widget> header;
  final String empty;
  final Widget? emptyState;
  final Widget Function(_Record) item;
  final String? label;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
              child: ListView.builder(
                  key: PageStorageKey(name),
                  padding: const EdgeInsets.all(14),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: 1 + (rows.isEmpty ? 1 : rows.length),
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final child in header)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: child)
                          ]);
                    }
                    if (rows.isEmpty) {
                      return emptyState ??
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 32),
                              child: Text(empty, textAlign: TextAlign.center));
                    }
                    return item(rows[i - 1]);
                  })),
          if (label != null)
            Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                child: FilledButton.icon(
                    onPressed: onCreate,
                    icon: const Icon(Icons.add),
                    label: Text(label!))),
        ],
      );
}

class _ShopCard extends StatelessWidget {
  const _ShopCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final child in children)
                Padding(
                    padding: const EdgeInsets.only(bottom: 8), child: child),
            ])),
      );
}

class _Choices extends StatelessWidget {
  const _Choices(
      {super.key,
      required this.options,
      required this.value,
      required this.select});
  final Map<String, String> options;
  final String value;
  final ValueChanged<String> select;

  @override
  Widget build(BuildContext context) {
    final chips = Wrap(spacing: 6, children: [
      for (final option in options.entries)
        ChoiceChip(
            label: Text(option.value),
            selected: value == option.key,
            onSelected: (_) => select(option.key)),
    ]);
    // Keep all rows of filter chips compact so a cashier can see the first
    // claim on a narrow phone. Offer setup choices stay fully expanded.
    return options.containsKey('')
        ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: chips)
        : chips;
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => DecoratedBox(
      decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: Theme.of(context).colorScheme.primaryContainer),
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(label,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w700))));
}
