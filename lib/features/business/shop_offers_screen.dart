import '../../shared/widgets/business_workspace.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../theme.dart';

/// Shop owner dashboard: flash offer, normal offer, and enquire packages.
class ShopOffersScreen extends ConsumerStatefulWidget {
  const ShopOffersScreen({super.key, required this.business});

  final Business business;

  @override
  ConsumerState<ShopOffersScreen> createState() => _ShopOffersScreenState();
}

class _ShopOffersScreenState extends ConsumerState<ShopOffersScreen> {
  final _title = TextEditingController();
  final _code = TextEditingController();
  final _discount = TextEditingController();
  final _claimLimit = TextEditingController();
  String _kind = 'FLASH';
  bool _requiresClaim = false;
  String? _redeemingClaim;
  bool _saving = false;
  List<Map<String, dynamic>> _offers = const [];
  List<Map<String, dynamic>> _enquiries = const [];
  List<Map<String, dynamic>> _claims = const [];
  bool _claimsUnavailable = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _code.dispose();
    _discount.dispose();
    _claimLimit.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(businessRepositoryProvider);
    try {
      final offers = await repo.myShopOffers(widget.business.id);
      final enquiries = await repo.shopEnquiries(widget.business.id);
      if (mounted) {
        setState(() {
          _offers = offers;
          _enquiries = enquiries;
        });
      }
    } catch (_) {}
    try {
      final claims = await repo.shopOfferClaims(businessId: widget.business.id);
      if (mounted) {
        setState(() {
          _claims = claims;
          _claimsUnavailable = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _claimsUnavailable = true);
    }
  }

  Future<void> _redeem(Map<String, dynamic> claim) async {
    if (_redeemingClaim != null) return;
    final id = claim['id'] as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Redeem coupon?'),
        content: Text(
            "Compare the customer's coupon with ${claim['code']} before marking it used."),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Redeem')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _redeemingClaim = id);
    try {
      await ref
          .read(businessRepositoryProvider)
          .redeemShopOffer(widget.business.id, id);
      await _load();
    } catch (error) {
      if (!mounted) return;
      final data = error is DioException ? error.response?.data : null;
      showGxSnack(
          context,
          data is Map && data['message'] is String
              ? data['message'] as String
              : 'Could not redeem this coupon',
          type: GxSnackType.error);
      await _load();
    } finally {
      if (mounted) setState(() => _redeemingClaim = null);
    }
  }

  Future<void> _publish() async {
    if (_saving) return;
    final title = _title.text.trim();
    final code = _code.text.trim();
    final claimMode = _kind != 'PACKAGE' && _requiresClaim;
    final limitText = _claimLimit.text.trim();
    final limit = int.tryParse(limitText);
    if (title.isEmpty || (!claimMode && code.isEmpty)) {
      showGxSnack(
          context, claimMode ? 'Add a title' : 'Add a title and a code');
      return;
    }
    if (claimMode &&
        limitText.isNotEmpty &&
        (limit == null || limit < 1 || limit > 2147483647)) {
      showGxSnack(context, 'Enter a valid positive coupon limit');
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(businessRepositoryProvider).createShopOffer(
        widget.business.id,
        {
          'kind': _kind,
          'title': title,
          if (!claimMode) 'code': code,
          if (claimMode) 'claimMode': 'CLAIM',
          if (claimMode && limit != null) 'claimLimit': limit,
          'discount': _discount.text.trim(),
          if (_kind == 'FLASH')
            'endsAt': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 12))
                .toIso8601String(),
        },
      );
      _title.clear();
      _code.clear();
      _discount.clear();
      _claimLimit.clear();
      if (mounted) {
        showGxSnack(context, 'Offer saved', type: GxSnackType.success);
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      final data = e is DioException ? e.response?.data : null;
      showGxSnack(
        context,
        data is Map && data['message'] != null
            ? '${data['message']}'
            : 'Could not save the offer',
        type: GxSnackType.error,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final category = widget.business.shopCategory ?? 'Shop';
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        title: Text(widget.business.name),
        actions: [
          IconButton(
            tooltip: 'Refresh offers and claims',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('$category · ${widget.business.status}',
              style: TextStyle(color: context.gx.ink.withValues(alpha: 0.65))),
          const SizedBox(height: 8),
          const Text(
            'Flash offers expire after 12 hours. Normal offers stay up. Packages are what customers enquire about. Offers go live after the shop is verified.',
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'FLASH', label: Text('Flash')),
              ButtonSegment(value: 'NORMAL', label: Text('Normal')),
              ButtonSegment(value: 'PACKAGE', label: Text('Package')),
            ],
            selected: {_kind},
            onSelectionChanged: (value) => setState(() => _kind = value.first),
          ),
          const SizedBox(height: 12),
          GxTextField(controller: _title, label: 'Title'),
          const SizedBox(height: 8),
          if (_kind != 'PACKAGE')
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Require a coupon claim'),
              subtitle: const Text(
                  'Give each customer a unique code you can mark as used.'),
              value: _requiresClaim,
              onChanged: (value) => setState(() => _requiresClaim = value),
            ),
          if (_kind != 'PACKAGE' && _requiresClaim)
            TextField(
              controller: _claimLimit,
              keyboardType: TextInputType.number,
              decoration:
                  const InputDecoration(labelText: 'Coupon limit (optional)'),
            )
          else
            GxTextField(controller: _code, label: 'Code'),
          const SizedBox(height: 8),
          GxTextField(controller: _discount, label: 'Discount or price'),
          const SizedBox(height: 12),
          GxButton(
            label: 'Publish',
            loading: _saving,
            onTap: _publish,
            accent: GixbeeTheme.accentBlue,
          ),
          const SizedBox(height: 20),
          const Text('Your offers',
              style: TextStyle(fontWeight: FontWeight.w800)),
          if (_offers.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('No offers yet'),
            ),
          for (final offer in _offers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${offer['title']}'),
              subtitle: Text(
                  '${offer['kind']} · ${offer['claimMode'] == 'CLAIM' ? 'Coupon claims' : offer['code']}${offer['discount'] == null ? '' : ' · ${offer['discount']}'}'),
            ),
          const SizedBox(height: 12),
          const Text('Coupon claims',
              style: TextStyle(fontWeight: FontWeight.w800)),
          if (_claimsUnavailable)
            ListTile(
                title: const Text('Could not load claims'),
                onTap: _load,
                trailing: const Icon(Icons.refresh))
          else if (_claims.isEmpty)
            const ListTile(title: Text('No coupons claimed yet')),
          for (final claim in _claims)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${claim['offerTitle']}'),
              subtitle: Text(
                  "${claim['customerName'] ?? 'Customer'} · ${claim['code']}"),
              trailing: claim['status'] == 'ACTIVE'
                  ? TextButton(
                      onPressed:
                          _redeemingClaim == null ? () => _redeem(claim) : null,
                      child: const Text('Redeem'),
                    )
                  : Text(
                      claim['status'] == 'REDEEMED' ? 'Redeemed' : 'Expired'),
            ),
          const SizedBox(height: 12),
          const Text('Enquiries',
              style: TextStyle(fontWeight: FontWeight.w800)),
          if (_enquiries.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('No enquiries yet'),
            ),
          for (final enquiry in _enquiries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${enquiry['placeName']}'),
              subtitle: Text(
                  '${enquiry['package'] ?? category}\n${enquiry['message']}'),
              isThreeLine: true,
            ),
        ],
      ),
    );
  }
}
