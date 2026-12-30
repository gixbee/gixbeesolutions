import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/auth_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../rentals/rental_calendar_screen.dart';

// A separate endpoint keeps the full owner payload and actions out of this view.
class _OperatorRentals {
  _OperatorRentals(this._dio, String id)
      : _base = '/businesses/$id/operator-rentals';

  final Dio _dio;
  final String _base;

  Future<Map<String, dynamic>> page(_View view, int offset) async {
    final response = await _dio.get<Map<String, dynamic>>(_base,
        queryParameters: {'view': view.name, 'offset': offset});
    return response.data!;
  }

  Future<void> availability(String id, bool available) async {
    await _dio
        .patch('$_base/$id/availability', data: {'isAvailable': available});
  }
}

enum _View { items, requests }

final _rentals = Provider.autoDispose.family<_OperatorRentals, String>(
    (ref, id) => _OperatorRentals(ref.watch(dioProvider), id));

class OperatorRentalScreen extends ConsumerStatefulWidget {
  const OperatorRentalScreen({
    super.key,
    required this.businessId,
    required this.businessName,
  });

  final String businessId;
  final String businessName;

  @override
  ConsumerState<OperatorRentalScreen> createState() =>
      _OperatorRentalScreenState();
}

class _OperatorRentalScreenState extends ConsumerState<OperatorRentalScreen> {
  _View _view = _View.items;
  int _offset = 0;
  bool _saving = false;
  Future<Map<String, dynamic>>? _page;

  Future<Map<String, dynamic>> _fetch() =>
      ref.read(_rentals(widget.businessId)).page(_view, _offset);

  void _load({int? offset, _View? view}) {
    setState(() {
      _view = view ?? _view;
      _offset = offset ?? _offset;
      _page = null;
    });
  }

  @override
  void didUpdateWidget(OperatorRentalScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.businessId != widget.businessId) {
      _offset = 0;
      _page = null;
    }
  }

  Future<void> _change(String id, bool available) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(_rentals(widget.businessId)).availability(id, available);
    } catch (error) {
      if (mounted) {
        showGxSnack(context,
            apiErrorMessage(error, fallback: 'Could not change availability.'),
            type: GxSnackType.error);
      }
    } finally {
      // Re-read even on a conflict or revocation. Never retain stale stock.
      if (mounted) {
        setState(() {
          _saving = false;
          _page = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(widget.businessName),
            actions: [
                IconButton(
                  tooltip: 'Calendar & Bookings',
                  icon: const Icon(Icons.calendar_month_outlined),
                  onPressed: _saving ? null : () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => RentalCalendarScreen(businessId: widget.businessId)));
                    if(mounted) _load();
                  },
                ),
              IconButton(
                tooltip: 'Refresh rentals',
                icon: const Icon(Icons.refresh),
                onPressed: _saving ? null : _load,
              ),
            ],
          ),
          body: Column(
            children: [
              SegmentedButton<_View>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _View.items, label: Text('Items')),
                  ButtonSegment(value: _View.requests, label: Text('Requests')),
                ],
                selected: {_view},
                onSelectionChanged: _saving
                    ? null
                    : (value) => _load(view: value.single, offset: 0),
              ),
              if (_saving) const LinearProgressIndicator(),
              Expanded(
                child: FutureBuilder<Map<String, dynamic>>(
                  // Subscribe in the same frame as the request starts. An
                  // immediate access denial must reach this error builder.
                  future: _page ??= _fetch(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return GxNetworkError(
                        title: 'Rentals unavailable',
                        error: snapshot.error,
                        onRetry: _load,
                      );
                    }
                    return _results(snapshot.data!);
                  },
                ),
              ),
            ],
          ),
        ),
      );

  Widget _results(Map<String, dynamic> page) {
    final items = (page['items'] as List).cast<Map<String, dynamic>>();
    final stock = _view == _View.items;
    final hasMore = page['hasMore'] == true;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (stock)
          const BusinessSectionHeading(
            icon: Icons.inventory_2_outlined,
            title: 'Rental inventory',
            subtitle:
                'Turn an item off to hide it from new bookings. Existing bookings stay in place.',
          )
        else
          const BusinessSectionHeading(
            icon: Icons.event_note_outlined,
            title: 'Open requests and bookings',
            subtitle:
                'The owner handles confirmations, handovers and payments.',
          ),
        const SizedBox(height: 8),
        if (items.isEmpty)
          ListTile(
              title: Text(
                  stock ? 'No rental items' : 'No open requests or bookings')),
        for (final row in items)
          Card(child: stock ? _item(row) : _request(row)),
        if (_offset > 0 || hasMore)
          Wrap(alignment: WrapAlignment.spaceBetween, children: [
            if (_offset > 0)
              TextButton(
                onPressed: _saving
                    ? null
                    : () => _load(offset: page['previousOffset'] as int),
                child: const Text('Previous'),
              ),
            if (hasMore)
              TextButton(
                onPressed: _saving
                    ? null
                    : () => _load(offset: _offset + items.length),
                child: const Text('Next'),
              ),
          ]),
      ],
    );
  }

  Widget _item(Map<String, dynamic> row) {
    final available = row['isAvailable'] == true;
    return SwitchListTile(
      title: Text(row['name'] as String),
      subtitle: Text(
          'Quantity ${row['quantity']} · ${available ? 'Listed' : 'Hidden'}'),
      value: available,
      onChanged:
          _saving ? null : (value) => _change(row['id'] as String, value),
    );
  }

  Widget _request(Map<String, dynamic> row) {
    final status = switch (row['status']) {
      'PENDING' ||
      'PENDING_OWNER_CONFIRMATION' =>
        'Awaiting owner confirmation',
      'CONFIRMED' => 'Confirmed',
      'ACTIVE' => 'In use',
      'RETURN_PENDING' => 'Return pending',
      _ => 'Open',
    };
    final format = DateFormat('d MMM y, h:mm a');
    String date(String key) =>
        format.format(DateTime.parse(row[key] as String).toLocal());
    return ListTile(
      title: Text(row['name'] as String),
      subtitle: Text([
        status,
        'Quantity ${row['quantity']} · ${row['fulfillment'] == 'DELIVERY' ? 'Delivery' : 'Pickup'}',
        '${date('startTime')} – ${date('endTime')}',
      ].join('\n')),
    );
  }
}
