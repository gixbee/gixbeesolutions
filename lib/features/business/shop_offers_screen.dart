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
      this.isOperator = false,
      this.canManageOffers = true});
  final Business business;
  final int initialTab;
  final bool isOperator;
  final bool canManageOffers;

  @override
  ConsumerState<ShopOffersScreen> createState() => _ShopOffersScreenState();
}

class _ShopOffersScreenState extends ConsumerState<ShopOffersScreen>
    with SingleTickerProviderStateMixin {
  String get _id => widget.business.id;
  bool get _cashier => widget.isOperator && !widget.canManageOffers;
  late final TabController _tabs;
  late final AppLifecycleListener _lifecycle;
  late final Timer _poll;
  String _filter = '';
  bool _busy = false;
  static const _titles = [
    'Offers',
    'Daily Coupons',
    'Coupon Taken',
    'Enquiries'
  ];
  late final List<int> _visible;

  @override
  void initState() {
    super.initState();
    _visible = [if (!_cashier) 0, 1, 2, if (!widget.isOperator) 3];
    _tabs = TabController(
      vsync: this,
      length: _visible.length,
      initialIndex: _visible.indexOf(_visible.contains(widget.initialTab)
          ? widget.initialTab
          : _cashier
              ? 2
              : 0),
    );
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
    _tabs.dispose();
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

  Future<void> _edit(
      {bool coupon = false,
      _Record? offer,
      _Record? source,
      List<_Record> options = const []}) async {
    final result =
        await Navigator.of(context).push(ModuleRoute<String>.business(
      builder: (_) => _OfferEditor(
          business: widget.business,
          isOperator: widget.isOperator,
          coupon: coupon,
          offer: offer,
          source: source,
          options: options),
    ));
    if (!mounted || result == null) return;
    setState(() => _filter = '');
    _tabs.animateTo(_visible.indexOf(coupon ? 1 : 0));
    _refresh();
    _saved(result);
  }

  @override
  Widget build(BuildContext context) {
    final sub = ref.watch(shopSubscriptionProvider(_id));
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(
                title: Text(widget.business.name),
                actions: [
                  IconButton(
                      tooltip: 'Refresh offers and claims',
                      icon: const Icon(Icons.refresh),
                      onPressed: _busy ? null : _refresh),
                ],
                bottom: TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: [for (final i in _visible) Tab(text: _titles[i])]),
              ),
              body: sub.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(
                    child: TextButton(
                        onPressed: _refresh,
                        child: Text('${apiErrorMessage(error)}\nTry again'))),
                data: (snapshot) => SafeArea(
                    child: Center(
                        child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: Column(children: [
                              if (_busy || sub.isLoading)
                                const LinearProgressIndicator(),
                              Expanded(
                                  child:
                                      TabBarView(controller: _tabs, children: [
                                for (final i in _visible) _page(i, snapshot),
                              ])),
                            ])))),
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
                _ => _enquiries(rows, sub),
              },
            );
      });

  Widget _notice(ShopSubscription sub, String message) =>
      _planNotice(widget.business, sub, widget.isOperator, message);

  List<_Record> _sources(List<_Record> rows) => rows
      .where((row) =>
          row['claimMode'] != 'CLAIM' &&
          row['kind'] != 'PACKAGE' &&
          row['usableToday'] == true)
      .toList();

  Widget _offers(List<_Record> rows, ShopSubscription sub) {
    final offers = rows
        .where((row) =>
            row['claimMode'] != 'CLAIM' &&
            (_filter.isEmpty || row['status'] == _filter))
        .toList();
    return _ShopList(
      name: 'offers',
      header: [
        Text(
            '${sub.current.name} · ${sub.liveOffers} / ${sub.current.generalOffers ?? 'Unlimited'} live offers'),
        if (widget.business.status != 'VERIFIED')
          const Text('Offers go live after the shop is verified.'),
        if (sub.fullOffers)
          _notice(sub,
              'Live offer limit reached. Pause an offer to free a place or save a draft.'),
        _Choices(options: const {
          '': 'All',
          'LIVE': 'Live',
          'PAUSED': 'Paused',
          'DRAFT': 'Draft',
          'ENDED': 'Ended'
        }, value: _filter, select: (value) => setState(() => _filter = value)),
      ],
      rows: offers,
      empty: 'No matching offers yet.',
      item: (row) => _offer(row, rows, sub),
      label: 'Create Offer',
      onCreate: _busy ? null : () => _edit(),
    );
  }

  Widget _offer(_Record row, List<_Record> rows, ShopSubscription sub) {
    final id = row['id'] as String;
    final status = row['status'];
    final live = status == 'LIVE';
    final paused = status == 'PAUSED';
    final package = row['kind'] == 'PACKAGE';
    final scheduled =
        live && (row['validFrom'] as String? ?? '').compareTo(_today) > 0;
    final ended = status == 'ENDED';
    final valid = row['usableToday'] == true;
    final code = row['code'] as String? ?? '';
    final badge = scheduled
        ? 'Scheduled'
        : switch (status) {
            'LIVE' => row['isActive'] == false ? 'Awaiting activation' : 'Live',
            'PAUSED' => 'Paused',
            'DRAFT' => 'Draft',
            _ => 'Ended',
          };
    return _ShopCard(children: [
      _OfferInfo(row: row, badge: badge),
      if (code.isNotEmpty) Text('Code · $code'),
      if (package) const Text('Enquiry package'),
      if (!ended)
        Wrap(spacing: 8, runSpacing: 6, children: [
          if (!package && (live || paused))
            OutlinedButton(
                onPressed: _busy || paused && sub.fullOffers
                    ? null
                    : () => _run(
                        (repo) =>
                            repo.updateShopOffer(_id, id, {'paused': live}),
                        live ? 'Offer paused' : 'Offer is live'),
                child: Text(live ? 'Pause' : 'Go Live')),
          if (!package)
            OutlinedButton(
                onPressed: _busy ? null : () => _edit(offer: row),
                child: const Text('Edit')),
          if (!widget.isOperator && row['canEnd'] == true)
            TextButton(
                onPressed: _busy
                    ? null
                    : () => _confirm(
                        'End offer',
                        'Remove ${row['title']} from the shop?',
                        (repo) => repo.endShopOffer(_id, id),
                        'Offer ended'),
                child: const Text('End')),
          if (!package && valid)
            FilledButton.tonal(
                onPressed: _busy
                    ? null
                    : () {
                        if (!sub.canPublishBatch) {
                          _tabs.animateTo(_visible.indexOf(1));
                        } else {
                          _edit(
                              coupon: true,
                              source: row,
                              options: _sources(rows));
                        }
                      },
                child: const Text('Use for Today’s Coupon')),
        ]),
    ]);
  }

  Widget _daily(List<_Record> rows, ShopSubscription sub) {
    final batches = rows
        .where((row) =>
            row['claimMode'] == 'CLAIM' && row['serviceDate'] == _today)
        .toList();
    return _ShopList(
      name: 'coupons',
      header: [
        BusinessSectionHeading(
            icon: Icons.confirmation_number_outlined,
            title: 'Today · ${_date(_today)}',
            subtitle:
                '${sub.dailyBatches} / ${sub.current.dailyBatches} batches. Coupons expire at midnight IST and do not carry over.'),
        if (sub.needsRenewal && !_cashier)
          _RenewalNotice(
              shop: widget.business, sub: sub, isOperator: widget.isOperator)
        else if (sub.fullBatches && !_cashier)
          _notice(
              sub,
              sub.current.dailyBatches == 0
                  ? 'Upgrade to create daily coupons and repeat yesterday’s setup.'
                  : 'Daily batch limit reached. Your allowance resets at midnight IST.'),
      ],
      rows: batches,
      empty: 'No coupons for today yet.',
      item: (row) => _batch(row, sub),
      label: !sub.canPublishBatch || _cashier ? null : 'Create Today’s Coupon',
      onCreate:
          _busy ? null : () => _edit(coupon: true, options: _sources(rows)),
    );
  }

  Widget _batch(_Record row, ShopSubscription sub) {
    final paused = row['paused'] == true;
    final ended = row['status'] == 'ENDED';
    final eligible = sub.current.dailyBatches > 0 &&
        row['planEligible'] != false &&
        (paused || (row['status'] == 'LIVE' && row['isActive'] != false));
    final badge = switch ((ended, eligible, paused, row['available'])) {
      (true, _, _, _) => 'Closed',
      (_, false, _, _) => 'Unavailable on this plan',
      (_, _, true, _) => 'Claiming paused',
      (_, _, _, 0) => 'All claimed',
      _ => 'Live',
    };
    return _ShopCard(children: [
      _OfferInfo(row: row, badge: badge, batch: true),
      Wrap(spacing: 10, runSpacing: 8, children: [
        for (final key in [
          'total',
          'available',
          'claimed',
          'redeemed',
          'cancelled'
        ])
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
                key == 'available' && (!eligible || ended)
                    ? '0'
                    : '${row[key] ?? 0}',
                style: Theme.of(context).textTheme.titleMedium),
            Text('${key[0].toUpperCase()}${key.substring(1)}',
                style: Theme.of(context).textTheme.bodySmall),
          ]),
      ]),
      if (paused && !ended && eligible)
        const Text(
            'New claims are paused. Already claimed coupons remain valid until expiry.'),
      if (!_cashier && !ended && eligible)
        Wrap(spacing: 8, children: [
          OutlinedButton(
              onPressed: _busy ? null : () => _changeTotal(row, sub),
              child: const Text('Change total')),
          OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(
                      (repo) => repo
                          .updateShopOffer(_id, row['id'], {'paused': !paused}),
                      paused ? 'Claiming resumed' : 'Claiming paused'),
              child: Text(paused ? 'Resume claiming' : 'Pause claiming')),
        ]),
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

  Widget _enquiries(List<_Record> rows, ShopSubscription sub) => _ShopList(
        name: 'enquiries',
        rows: rows,
        empty: 'No enquiries yet.',
        header: [
          if (sub.fullOffers)
            _notice(
                sub, 'Enquiry packages also count towards your live offers.'),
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
      required this.empty,
      required this.item,
      this.header = const [],
      this.label,
      this.onCreate});
  final String name;
  final List<_Record> rows;
  final List<Widget> header;
  final String empty;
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
                      return Padding(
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
      {required this.options, required this.value, required this.select});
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

class _OfferInfo extends StatelessWidget {
  const _OfferInfo({required this.row, this.badge, this.batch = false});
  final _Record row;
  final String? badge;
  final bool batch;

  @override
  Widget build(BuildContext context) {
    final type = _Reward.parse(row['scenarioType']);
    final summary = _offerSummary(row);
    final note = row['terms']?['exclusion_note'] as String? ?? '';
    final end = DateTime.tryParse('${row['endsAt']}')?.toUtc().add(_ist);
    final validity = batch
        ? 'Valid until ${end == null || end.hour == 0 && end.minute == 0 ? 'midnight' : DateFormat('h:mm a').format(end)} IST'
        : row['kind'] == 'FLASH' && end != null
            ? 'Flash · ${DateFormat('d MMM, h:mm a').format(end)} IST'
            : _validity(row['validFrom'], row['validUntil']);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 4, children: [
        if (type != null) _Badge(type.short),
        if (badge != null) _Badge(badge!),
      ]),
      const SizedBox(height: 8),
      Text('${row['title']}', style: Theme.of(context).textTheme.titleMedium),
      if (summary.isNotEmpty && summary != row['title'])
        Text(summary,
            style: TextStyle(
                fontWeight: FontWeight.w700, color: businessAccent(context))),
      if (note.isNotEmpty) Text(note),
      const SizedBox(height: 6),
      Text(validity, style: Theme.of(context).textTheme.bodySmall),
    ]);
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
