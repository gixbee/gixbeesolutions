import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/models/business.dart';
import '../../shared/models/shop_subscription.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'shop_subscription_screen.dart';

enum _Section { offers, claims, enquiries, operators }

final _shopRows = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, (String, _Section)>((ref, key) async {
  final repo = ref.watch(businessRepositoryProvider);
  final (id, section) = key;
  // Keep live offers and claim states in sync at expiry and midnight too.
  await ref.watch(shopSubscriptionProvider(id).future);
  return switch (section) {
    _Section.offers => repo.myShopOffers(id),
    _Section.claims => repo.shopOfferClaims(businessId: id),
    _Section.enquiries => repo.shopEnquiries(id),
    _Section.operators => repo.shopOperatorSummary(id),
  };
});

class ShopOffersScreen extends ConsumerStatefulWidget {
  const ShopOffersScreen({super.key, required this.business});
  final Business business;

  @override
  ConsumerState<ShopOffersScreen> createState() => _ShopOffersScreenState();
}

class _ShopOffersScreenState extends ConsumerState<ShopOffersScreen> {
  String get _id => widget.business.id;
  final _title = TextEditingController();
  final _code = TextEditingController();
  final _discount = TextEditingController();
  final _claimLimit = TextEditingController();
  String _kind = 'FLASH';
  bool _coupon = false;
  String? _repeatId;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _code.dispose();
    _discount.dispose();
    _claimLimit.dispose();
    super.dispose();
  }

  void _refresh() {
    ref.invalidate(shopSubscriptionProvider(_id));
  }

  Future<void> _run(Future<void> Function(BusinessRepository repo) update,
      String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await update(ref.read(businessRepositoryProvider));
      if (mounted) showGxSnack(context, success, type: GxSnackType.success);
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

  void _reset() {
    _title.clear();
    _code.clear();
    _discount.clear();
    _claimLimit.clear();
    _repeatId = null;
  }

  void _repeat(Map<String, dynamic> row) {
    setState(() {
      _kind = row['kind'] as String;
      _repeatId = row['id'] as String;
      _title.text = row['title'] as String;
      _discount.text = '${row['discount'] ?? ''}';
      _claimLimit.text = '${row['claimLimit'] ?? ''}';
    });
  }

  void _publish(ShopSubscription sub) {
    final title = _title.text.trim();
    final code = _code.text.trim();
    final limit = int.tryParse(_claimLimit.text.trim());
    if (title.isEmpty || (!_coupon && code.isEmpty)) {
      showGxSnack(context, _coupon ? 'Add a title' : 'Add a title and a code');
      return;
    }
    if (_coupon &&
        (limit == null || limit < 1 || limit > sub.current.couponsPerBatch)) {
      showGxSnack(context,
          'Enter between 1 and ${sub.current.couponsPerBatch} coupons.');
      return;
    }
    final body = {
      'kind': _kind,
      'title': title,
      'discount': _discount.text.trim(),
      if (!_coupon) 'code': code,
      if (_coupon) 'claimMode': 'CLAIM',
      if (_coupon) 'claimLimit': limit,
      if (_coupon && _repeatId != null) 'repeatFromId': _repeatId,
      if (_kind == 'FLASH')
        'endsAt': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 12))
            .toIso8601String(),
    };
    _run((repo) async {
      await repo.createShopOffer(_id, body);
      if (mounted) _reset();
    }, _coupon ? 'Coupon batch published' : 'Offer saved');
  }

  @override
  Widget build(BuildContext context) {
    final sub = ref.watch(shopSubscriptionProvider(_id));

    return BusinessWorkspace(
        builder: (context) => DefaultTabController(
            length: 3,
            child: Scaffold(
              appBar: AppBar(
                title: Text(widget.business.name),
                actions: [
                  IconButton(
                      tooltip: 'Refresh offers and claims',
                      icon: const Icon(Icons.refresh),
                      onPressed: _busy ? null : _refresh),
                ],
                bottom: const TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: [
                      Tab(text: 'Offers'),
                      Tab(text: 'Coupon history'),
                      Tab(text: 'Enquiries'),
                    ]),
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
                            child: TabBarView(children: [
                              _section(_Section.offers, snapshot),
                              _section(_Section.claims, snapshot),
                              _section(_Section.enquiries, snapshot),
                            ])))),
              ),
            )));
  }

  Widget _notice(ShopSubscription sub, String message, {bool upgrade = true}) =>
      ShopPlanNotice(
          business: widget.business,
          message: message,
          suggestedPlan: upgrade ? sub.nextPlan : null);

  Widget _section(_Section section, ShopSubscription sub) =>
      Consumer(builder: (context, ref, _) {
        final provider = _shopRows((_id, section));
        final result = ref.watch(provider);
        final rows = result.value ?? const <Map<String, dynamic>>[];
        return ListView.builder(
            key: PageStorageKey(section),
            padding: const EdgeInsets.all(16),
            itemCount: rows.length + 2,
            itemBuilder: (context, index) {
              if (index == 0) {
                return switch (section) {
                  _Section.offers => _form(context, sub),
                  _Section.claims => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!sub.current.canManageCoupons)
                            _notice(sub,
                                'Coupon history is read-only on ${sub.current.name}. Upgrade to redeem or cancel coupons.'),
                          if (sub.current.operatorSummary)
                            ExpansionTile(
                                title: const Text('Operator-wise summary'),
                                subtitle:
                                    const Text('All-time coupon activity'),
                                leading: const Icon(Icons.groups_outlined),
                                children: [_summary()]),
                        ]),
                  _ => const SizedBox.shrink(),
                };
              }
              if (index == 1) {
                if (result.isLoading) return const LinearProgressIndicator();
                if (result.hasError)
                  return TextButton(
                      onPressed: () => ref.invalidate(provider),
                      child: const Text('Could not load records. Retry'));
                if (rows.isEmpty)
                  return ListTile(
                      title: Text(switch (section) {
                    _Section.offers => 'No offers yet',
                    _Section.claims => 'No coupons claimed yet',
                    _ => 'No enquiries yet',
                  }));
                return const SizedBox.shrink();
              }
              final row = rows[index - 2];
              return switch (section) {
                _Section.offers => _offer(row, sub.current),
                _Section.claims => _claim(row, sub.current),
                _ => Card(
                    child: ListTile(
                        title: Text('${row['placeName']}'),
                        subtitle: Text(
                            "${row['package'] ?? widget.business.shopCategory ?? 'Shop'}\n${row['message']}"))),
              };
            });
      });

  Widget _form(BuildContext context, ShopSubscription sub) {
    final plan = sub.current;
    final blocked = _coupon ? sub.fullBatches : sub.fullOffers;
    final excessive = _coupon &&
        (int.tryParse(_claimLimit.text.trim()) ?? 0) > plan.couponsPerBatch;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _notice(
          sub,
          '${plan.name} · ${sub.liveOffers} / ${plan.generalOffers ?? 'Unlimited'} live general offers\n'
          '${sub.dailyBatches} / ${plan.dailyBatches} coupon batches today',
          upgrade: false),
      const SizedBox(height: 12),
      if (widget.business.status != 'VERIFIED')
        const Text('Offers go live after the shop is verified.'),
      Text('Create an offer', style: Theme.of(context).textTheme.titleMedium),
      Wrap(spacing: 8, children: [
        for (final item in ['General offer', 'Coupon batch', 'Enquiry package'])
          ChoiceChip(
              label: Text(item),
              selected: _coupon
                  ? item == 'Coupon batch'
                  : _kind == 'PACKAGE'
                      ? item == 'Enquiry package'
                      : item == 'General offer',
              onSelected: _busy
                  ? null
                  : (selected) {
                      if (!selected) return;
                      setState(() {
                        _reset();
                        _coupon = item == 'Coupon batch';
                        _kind = item == 'Enquiry package' ? 'PACKAGE' : 'FLASH';
                      });
                    }),
      ]),
      if (blocked)
        _notice(
            sub,
            _coupon
                ? plan.dailyBatches == 0
                    ? 'Coupon batches and Repeat Yesterday’s Setup are locked on this plan.'
                    : 'Daily batch limit reached. Your allowance resets at midnight in India.'
                : 'Live offer limit reached. End a live general offer to free up a place.')
      else ...[
        if (_coupon && plan.repeatYesterday) ...[
          const SizedBox(height: 8),
          if (sub.yesterdayBatches.isEmpty)
            const Text('No coupon batches from yesterday to repeat.')
          else ...[
            const Text('Repeat Yesterday’s Setup',
                style: TextStyle(fontWeight: FontWeight.bold)),
            Wrap(spacing: 8, children: [
              for (final batch in sub.yesterdayBatches)
                ChoiceChip(
                    label: Text('${batch['title']} · ${batch['claimLimit']}'),
                    selected: _repeatId == batch['id'],
                    onSelected: _busy
                        ? null
                        : (selected) =>
                            selected ? _repeat(batch) : setState(_reset)),
            ]),
            if (_repeatId != null)
              const Text(
                  'Review or edit the details below before publishing a new batch.'),
          ],
        ],
        if (_kind != 'PACKAGE')
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Flash offer'),
              value: _kind == 'FLASH',
              subtitle: Text(_coupon
                  ? 'Coupon batches end at midnight in India, or after 12 hours for flash offers if earlier.'
                  : 'Flash offers last 12 hours. Normal offers stay live until ended.'),
              onChanged: _busy
                  ? null
                  : (on) => setState(() => _kind = on ? 'FLASH' : 'NORMAL'))
        else
          const Text(
              'Customers can enquire about this package. It uses one general offer slot.'),
        const SizedBox(height: 8),
        TextField(
            controller: _title,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Title')),
        const SizedBox(height: 10),
        if (_coupon)
          TextField(
              controller: _claimLimit,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  labelText: 'Coupons per batch (1–${plan.couponsPerBatch})'))
        else
          TextField(
              controller: _code,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Code')),
        if (excessive)
          _notice(sub,
              '${plan.name} allows up to ${plan.couponsPerBatch} coupons per batch.'),
        const SizedBox(height: 10),
        TextField(
            controller: _discount,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Discount or price')),
        const SizedBox(height: 12),
        FilledButton(
            onPressed: _busy || excessive ? null : () => _publish(sub),
            child: Text(_coupon ? 'Publish coupon batch' : 'Publish')),
      ],
      const Divider(height: 30),
      Text('Your offers', style: Theme.of(context).textTheme.titleMedium),
    ]);
  }

  Widget _offer(Map<String, dynamic> row, ShopPlan plan) {
    final claim = row['claimMode'] == 'CLAIM';
    final status = row['isActive'] == true
        ? 'Live'
        : row['canEnd'] == true
            ? 'Paused'
            : 'Ended';
    return Card(
        child: ListTile(
            title: Text('${row['title']}'),
            subtitle: Text([
              status,
              '${row['kind']}',
              if (claim)
                '${row['claimLimit'] ?? ''} coupons'
              else
                '${row['code']}',
              if (row['discount'] != null) '${row['discount']}',
            ].join(' · ')),
            trailing: row['canEnd'] == true && (!claim || plan.cancel)
                ? TextButton(
                    onPressed: _busy
                        ? null
                        : () => _confirm(
                            'End offer',
                            'Remove ${row['title']} from the shop?${claim ? ' Ending a batch does not reset today’s limit.' : ''}',
                            (repo) =>
                                repo.endShopOffer(_id, row['id'] as String),
                            'Offer ended'),
                    child: const Text('End'))
                : null));
  }

  Widget _claim(Map<String, dynamic> row, ShopPlan plan) {
    final id = row['id'] as String;
    final status = switch (row['status']) {
      'REDEEMED' => 'Redeemed',
      'CANCELLED' => 'Cancelled',
      'ACTIVE' => 'Active',
      _ => 'Expired',
    };
    final date = DateTime.tryParse('${row['claimedAt']}');
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${row['offerTitle']}',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              Text("${row['customerName'] ?? 'Customer'} · ${row['code']}"),
              Text([status, if (date != null) shopDate(date)].join(' · ')),
              if (status == 'Active' && plan.canManageCoupons)
                Wrap(spacing: 8, children: [
                  if (plan.redeem)
                    FilledButton.tonal(
                        onPressed: _busy
                            ? null
                            : () => _confirm(
                                'Redeem coupon',
                                "Compare the customer's coupon with ${row['code']} before marking it used.",
                                (repo) => repo.redeemShopOffer(_id, id),
                                'Coupon redeemed'),
                        child: const Text('Redeem')),
                  if (plan.cancel)
                    TextButton(
                        onPressed: _busy
                            ? null
                            : () => _confirm(
                                'Cancel coupon',
                                "Coupon ${row['code']} will no longer be valid. This cannot be undone.",
                                (repo) => repo.cancelShopCoupon(_id, id),
                                'Coupon cancelled'),
                        child: const Text('Cancel coupon')),
                ]),
            ])));
  }

  Widget _summary() => Consumer(builder: (context, ref, _) {
        final provider = _shopRows((_id, _Section.operators));
        return ref.watch(provider).when(
            loading: () => const LinearProgressIndicator(),
            error: (_, __) => TextButton(
                onPressed: () => ref.invalidate(provider),
                child: const Text('Retry summary')),
            data: (rows) => Column(children: [
                  if (rows.isEmpty)
                    const ListTile(title: Text('No coupon activity yet')),
                  for (final row in rows)
                    ListTile(
                        title: Text("${row['name'] ?? 'Operator'}"),
                        subtitle: Text(
                            "${row['redeemed']} redeemed · ${row['cancelled']} cancelled")),
                ]));
      });
}
