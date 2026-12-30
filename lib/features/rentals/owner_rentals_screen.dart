import '../../shared/widgets/module_route.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/utils/api_error_message.dart';
import '../business/rental_business_tools.dart';
import 'rental_calendar_screen.dart';
import 'rental_requests.dart';
import 'rental_schedule.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../repositories/rentals_repository.dart';
import '../../shared/media/profile_photo.dart';
import 'rental_images.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/cities_repository.dart';
import '../../repositories/worker_repository.dart';
import '../../shared/models/business.dart';
import '../booking/location_pin_screen.dart';
import 'rental_listing_options.dart';
import 'rental_packages.dart';
import 'rental_package_editor.dart';
import 'rental_specifications.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_time_picker.dart';

/// Owner side of rentals: manage listed items (add/edit/toggle availability,
/// photo upload) and act on incoming reservation requests
/// (confirm → handover → returned; or reject).
class OwnerRentalsScreen extends ConsumerStatefulWidget {
  const OwnerRentalsScreen({
    super.key,
    this.businessId,
    this.initialReservationId,
    this.showRequests = false,
  });
  final String? businessId;
  final String? initialReservationId;
  final bool showRequests;

  @override
  ConsumerState<OwnerRentalsScreen> createState() => _OwnerRentalsScreenState();
}

class _OwnerRentalsScreenState extends ConsumerState<OwnerRentalsScreen> {
  int _tab = 2;
  List<RentalRow> _items = [], _reservations = [];
  Business? _business;
  List<Business> _verified = const [];
  bool _loading = true;
  String? _error, _itemScope, _focusId;
  String _initialStage = 'All';
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _focusId = widget.initialReservationId;
    if (widget.showRequests || _focusId != null) _tab = 1;
    _load();
  }

  Future<void> _load() async {
    final request = ++_generation;
    try {
      final repo = ref.read(rentalsRepositoryProvider);
      final businessId = widget.businessId;
      final data = await Future.wait([
        repo.getMyItems(businessId: businessId),
        repo.ownerReservations(businessId: businessId),
        if (businessId != null) repo.offlineBookings(businessId),
      ]);
      if (!mounted || request != _generation) return;
      final rows = [...data[1], if (data.length > 2) ...data[2]]
        ..sort((a, b) => ('${b['createdAt']}').compareTo('${a['createdAt']}'));
      setState(() {
        _items = data.first;
        _reservations = rows;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || request != _generation) return;
      setState(() {
        _loading = false;
        _error = apiErrorMessage(e,
            fallback: 'Could not load rentals. Please try again.');
      });
    }
  }

  void _showItemRequests(String? itemId,
          {String? focusId, String stage = 'All'}) =>
      setState(() {
        _tab = 1;
        _itemScope = itemId;
        _focusId = focusId;
        _initialStage = stage;
      });

  Future<void> _openCalendar([String? itemId]) async {
    final businessId = widget.businessId ??
        _items.where((i) => i['id'] == itemId).firstOrNull?['businessId'];
    if (businessId == null) {
      showGxSnack(
          context, 'Open a verified rental business to view its calendar.');
      return;
    }
    final target = await Navigator.of(context).push<String>(
        ModuleRoute<String>.business(
            builder: (_) => RentalCalendarScreen(
                businessId: businessId, initialItemId: itemId)));
    if (!mounted) return;
    if (target != null) _showItemRequests(null, focusId: target);
    await _load();
  }

  // ── Add / edit item sheet ──────────────────────────────────────────────────

  Future<void> _openItemSheet({Map<String, dynamic>? existing}) async {
    List<Business> businesses;
    try {
      businesses =
          (await ref.read(businessRepositoryProvider).getMyBusinesses())
              .where((b) => b.type == 'RENTAL' && b.status == 'VERIFIED')
              .toList();
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Unable to load your rental businesses');
      }
      return;
    }
    if (!mounted) return;
    if (businesses.isEmpty && existing == null) {
      showGxSnack(context,
          'Add and verify a rental business in My Businesses before listing inventory');
      return;
    }
    String? businessId =
        existing?['businessId'] as String? ?? widget.businessId;
    if (businessId == null && businesses.length == 1) {
      businessId = businesses.first.id;
    }
    final quantityCtrl =
        TextEditingController(text: '${existing?['quantity'] ?? 1}');
    final pickupCtrl = TextEditingController(
        text: existing?['pickupAddress'] ??
            businesses.where((b) => b.id == businessId).firstOrNull?.address ??
            '');
    final loc = ref.read(selectedLocationProvider);
    var pickupEdited = false;
    var pickupLat = (existing?['pickupLat'] as num?)?.toDouble();
    var pickupLng = (existing?['pickupLng'] as num?)?.toDouble();
    final deliveryCtrl =
        TextEditingController(text: '${existing?['deliveryFee'] ?? 0}');
    final depositCtrl =
        TextEditingController(text: '${existing?['depositPerUnit'] ?? 0}');
    final advanceCtrl =
        TextEditingController(text: '${existing?['advanceAmount'] ?? 0}');
    final minimumCtrl =
        TextEditingController(text: '${existing?['minHoursToRent'] ?? 1}');
    final instructionsCtrl =
        TextEditingController(text: '${existing?['pickupInstructions'] ?? ''}');
    final lateCtrl =
        TextEditingController(text: '${existing?['lateFeePerHour'] ?? 0}');
    bool deliveryAvailable = existing?['deliveryAvailable'] == true;
    final existingPercent =
        num.tryParse('${existing?['advancePercent'] ?? 0}') ?? 0;
    var advanceIsPercent = existingPercent > 0;
    if (advanceIsPercent) {
      advanceCtrl.text = existingPercent == existingPercent.roundToDouble()
          ? '${existingPercent.round()}'
          : '$existingPercent';
    }
    var category = '${existing?['category'] ?? 'OTHER'}';
    var condition = '${existing?['condition'] ?? 'GOOD'}';
    var cancelPolicy = '${existing?['cancellationPolicy'] ?? 'FLEXIBLE'}';
    var weekdays = parseWeekdays(existing?['availableWeekdays']);
    DateTime? availableFrom = parseYmd(existing?['availableFrom']);
    DateTime? availableUntil = parseYmd(existing?['availableUntil']);
    int? slotStart = int.tryParse('${existing?['slotStartMinute'] ?? ''}');
    int? slotEnd = int.tryParse('${existing?['slotEndMinute'] ?? ''}');
    final nameCtrl = TextEditingController(text: existing?['name'] ?? '');
    final hourlyCtrl = TextEditingController(
        text: existing == null ? '' : '${existing['hourlyRate'] ?? ''}');
    final dailyCtrl = TextEditingController(
        text: existing?['dailyRate'] == null
            ? ''
            : '${existing?['dailyRate'] ?? ''}');
    final descCtrl =
        TextEditingController(text: existing?['description'] ?? '');
    final specifications = rentalSpecifications(existing?['specifications']);
    var photos = rentalImageUrls(existing);
    var uploading = false;
    var saving = false;
    var step = 1;
    var listed = existing?['isAvailable'] == true;
    var draft = RentalPackageDraft(existing);
    String? feedback;
    String? track() =>
        businesses.where((b) => b.id == businessId).firstOrNull?.rentalTrack;
    RentalPackages preview() => RentalPackages.fromItem({
          'rentalTerms': draft.terms,
          'bufferMinutes': int.tryParse(draft.buffer) ?? 0,
          'hourlyRate': hourlyCtrl.text,
          if (dailyCtrl.text.trim().isNotEmpty) 'dailyRate': dailyCtrl.text,
        });

    await showGxSheet<void>(
      context,
      title: existing == null ? 'List an item' : 'Edit item',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        InputDecoration dec(String hint) => InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: ctx.gx.ink.withValues(alpha: 0.3)),
              filled: true,
              fillColor: ctx.gx.card2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: ctx.gx.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: ctx.gx.border),
              ),
            );

        const fieldPad = EdgeInsets.fromLTRB(20, 20, 20, 96);

        Future<void> editSpecification([int? index]) async {
          final spec = await editRentalSpecification(
            ctx,
            existing: index == null ? null : specifications[index],
            usedLabels: [
              for (var i = 0; i < specifications.length; i++)
                if (i != index) specifications[i].label,
            ],
          );
          if (spec == null || !ctx.mounted) return;
          setSheet(() {
            if (index == null) {
              specifications.add(spec);
            } else {
              specifications[index] = spec;
            }
          });
        }

        Future<void> pickImages() async {
          if (photos.length >= kMaxRentalPhotos) {
            showGxSnack(ctx, 'You can add up to $kMaxRentalPhotos photos');
            return;
          }
          try {
            final picked = await ImagePicker().pickMultiImage(
              maxWidth: kPhotoMaxEdge.toDouble(),
              maxHeight: kPhotoMaxEdge.toDouble(),
              imageQuality: 90,
              limit: kMaxRentalPhotos - photos.length,
            );
            if (picked.isEmpty || !ctx.mounted) return;
            setSheet(() => uploading = true);
            final next = [...photos];
            for (final file in picked) {
              if (next.length >= kMaxRentalPhotos) break;
              final bytes = encodeWhatsAppPhotoJpeg(await file.readAsBytes());
              next.add(await ref
                  .read(rentalsRepositoryProvider)
                  .uploadImage(bytes, 'rental.jpg'));
            }
            if (!ctx.mounted) return;
            setSheet(() {
              photos = next;
              uploading = false;
            });
          } catch (e) {
            if (!ctx.mounted) return;
            setSheet(() => uploading = false);
            if (ctx.mounted) {
              showGxSnack(ctx, 'Upload failed: $e', type: GxSnackType.error);
            }
          }
        }

        Future<void> save() async {
          if (saving || uploading) return;
          final name = nameCtrl.text.trim();
          final packages = preview();
          final hourly = draft.legacy
              ? double.tryParse(hourlyCtrl.text.trim())
              : packages.rates['hourly'] ?? packages.rates.values.first;
          final quantity = int.tryParse(quantityCtrl.text);
          final minimum = int.tryParse(minimumCtrl.text);
          final delivery =
              deliveryAvailable ? double.tryParse(deliveryCtrl.text) : 0.0;
          final deposit = double.tryParse(depositCtrl.text);
          final advance = double.tryParse(advanceCtrl.text);
          final lateFee = double.tryParse(lateCtrl.text);
          if ((slotStart == null) != (slotEnd == null) ||
              (slotStart != null &&
                  slotEnd != null &&
                  slotEnd! <= slotStart!)) {
            showGxSnack(ctx,
                'Set both pickup hours, with end after start — or choose any time of day',
                type: GxSnackType.error);
            return;
          }
          if (name.isEmpty ||
              hourly == null ||
              !hourly.isFinite ||
              hourly <= 0 ||
              businessId == null ||
              pickupCtrl.text.trim().isEmpty ||
              quantity == null ||
              quantity < 1 ||
              quantity > 100000 ||
              minimum == null ||
              minimum < 1 ||
              minimum > 8784 ||
              delivery == null ||
              !delivery.isFinite ||
              delivery < 0 ||
              deposit == null ||
              !deposit.isFinite ||
              deposit < 0 ||
              advance == null ||
              !advance.isFinite ||
              advance < 0 ||
              lateFee == null ||
              !lateFee.isFinite ||
              lateFee < 0 ||
              (advanceIsPercent && advance > 100) ||
              weekdays.isEmpty) {
            showGxSnack(ctx,
                'Choose a business and enter valid rates, quantity and pickup details',
                type: GxSnackType.error);
            return;
          }
          setSheet(() => saving = true);
          final daily =
              draft.legacy ? double.tryParse(dailyCtrl.text.trim()) : null;
          final pickupAddress = pickupCtrl.text.trim();
          try {
            if (pickupLat == null || pickupLng == null) {
              setSheet(() => saving = false);
              showGxSnack(ctx, 'Pin the exact pickup location on the map',
                  type: GxSnackType.error);
              return;
            }
            final repo = ref.read(rentalsRepositoryProvider);
            if (existing == null) {
              await repo.createItem(
                name: name,
                hourlyRate: hourly,
                rentalTerms: draft.terms,
                bufferMinutes: int.parse(draft.buffer),
                isAvailable: listed,
                dailyRate: daily,
                description: descCtrl.text.trim(),
                specifications: rentalSpecificationsJson(specifications),
                imageUrl: photos.isEmpty ? null : photos.first,
                imageUrls: photos,
                businessId: businessId!,
                quantity: quantity,
                minHoursToRent: minimum,
                pickupAddress: pickupAddress,
                pickupLat: pickupLat,
                pickupLng: pickupLng,
                deliveryAvailable: deliveryAvailable,
                deliveryFee: delivery,
                depositPerUnit: deposit,
                advanceAmount: advanceIsPercent ? 0 : advance,
                advancePercent: advanceIsPercent ? advance : 0,
                pickupInstructions: instructionsCtrl.text.trim(),
                lateFeePerHour: lateFee,
                condition: condition,
                category: category,
                cancellationPolicy: cancelPolicy,
                availableFrom: ymd(availableFrom),
                availableUntil: ymd(availableUntil),
                availableWeekdays: weekdays,
                slotStartMinute: slotStart,
                slotEndMinute: slotEnd,
              );
            } else {
              await repo.updateItem(existing['id'].toString(), {
                'name': name,
                'hourlyRate': hourly,
                'rentalTerms': draft.terms,
                'bufferMinutes': int.parse(draft.buffer),
                'isAvailable': listed,
                'dailyRate': daily,
                'businessId': businessId,
                'quantity': quantity,
                'minHoursToRent': minimum,
                'pickupAddress': pickupAddress,
                if (pickupLat != null) 'pickupLat': pickupLat,
                if (pickupLng != null) 'pickupLng': pickupLng,
                'deliveryAvailable': deliveryAvailable,
                'deliveryFee': delivery,
                'depositPerUnit': deposit,
                'advanceAmount': advanceIsPercent ? 0 : advance,
                'advancePercent': advanceIsPercent ? advance : 0,
                'pickupInstructions': instructionsCtrl.text.trim(),
                'lateFeePerHour': lateFee,
                'condition': condition,
                'category': category,
                'cancellationPolicy': cancelPolicy,
                'availableFrom': ymd(availableFrom),
                'availableUntil': ymd(availableUntil),
                'availableWeekdays': weekdays,
                'slotStartMinute': slotStart,
                'slotEndMinute': slotEnd,
                'description': descCtrl.text.trim(),
                'specifications': rentalSpecificationsJson(specifications),
                'imageUrl': photos.isEmpty ? null : photos.first,
                'imageUrls': photos,
              });
            }
            if (ctx.mounted) Navigator.pop(ctx);
            if (mounted) _load();
          } catch (e) {
            if (ctx.mounted) setSheet(() => saving = false);
            if (ctx.mounted) {
              showGxSnack(ctx, 'Could not save: $e', type: GxSnackType.error);
            }
          }
        }

        Future<void> advance() async {
          FocusScope.of(ctx).unfocus();
          if (step == 4) {
            await save();
            return;
          }
          var error = draft.validate(step);
          final units = int.tryParse(quantityCtrl.text) ?? 0;
          bool invalid(String raw) {
            final value = double.tryParse(raw);
            return value == null ||
                !value.isFinite ||
                value < 0 ||
                value > 99999999;
          }

          if (step == 1) {
            if (businessId == null) error = 'Choose your rental business.';
            if (nameCtrl.text.trim().length < 2) {
              error ??= 'Enter an item name.';
            }
            if (units < 1 || units > 100000) {
              error ??= 'Enter 1 to 100,000 units.';
            }
          }
          if (step == 2) {
            final min = int.tryParse(minimumCtrl.text) ?? 0;
            if (min < 1 || min > 8784) {
              error ??= 'Enter the minimum rental period in hours.';
            }
            if (invalid(lateCtrl.text)) error ??= 'Enter a valid late fee.';
            if (draft.legacy &&
                (invalid(hourlyCtrl.text) ||
                    double.parse(hourlyCtrl.text) == 0 ||
                    (dailyCtrl.text.isNotEmpty &&
                        (invalid(dailyCtrl.text) ||
                            double.parse(dailyCtrl.text) == 0)))) {
              error ??= 'Enter positive rates.';
            }
          }
          if (step == 3) {
            if (invalid(depositCtrl.text) ||
                invalid(advanceCtrl.text) ||
                (advanceIsPercent && double.parse(advanceCtrl.text) > 100) ||
                (deliveryAvailable && invalid(deliveryCtrl.text))) {
              error = 'Check the deposit, advance and delivery fee.';
            }
            if (pickupCtrl.text.trim().isEmpty ||
                pickupLat == null ||
                pickupLng == null) {
              error ??= 'Enter the pickup address and pin the location.';
            }
            if (weekdays.isEmpty ||
                (availableUntil != null &&
                    availableFrom != null &&
                    availableUntil!.isBefore(availableFrom!)) ||
                (slotStart == null) != (slotEnd == null) ||
                (slotStart != null && slotEnd! <= slotStart!)) {
              error ??= 'Check your available days and pickup hours.';
            }
          }
          setSheet(() {
            feedback = error;
            if (error == null) step++;
          });
        }

        Widget packageFields() => RentalPackageFields(
            key: ValueKey(draft.values['template']),
            draft: draft,
            step: step,
            refresh: () => setSheet(() {}));

        return LayoutBuilder(builder: (_, constraints) {
          final mq = MediaQuery.of(ctx);
          final available = mq.size.height - mq.viewInsets.bottom;
          final maxH = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : available * 0.72;
          return SizedBox(
            height: maxH,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    'Step $step of 4 · ${[
                      'Item details',
                      'Rates & billing',
                      'Terms & availability',
                      'Preview'
                    ][step - 1]}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                    value: step / 4, color: businessActionGreen),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    key: ValueKey(step),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (step == 1) ...[
                          if (existing?['businessId'] == null) ...[
                            DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue:
                                    businesses.any((b) => b.id == businessId)
                                        ? businessId
                                        : null,
                                decoration: dec('Rental business'),
                                items: businesses
                                    .map((b) => DropdownMenuItem(
                                        value: b.id, child: Text(b.name)))
                                    .toList(),
                                onChanged: saving
                                    ? null
                                    : (value) => setSheet(() {
                                          if (value != businessId &&
                                              existing == null) {
                                            draft = RentalPackageDraft(null);
                                            nameCtrl.clear();
                                          }
                                          businessId = value;
                                          pickupEdited = false;
                                          pickupLat = pickupLng = null;
                                          pickupCtrl.text = businesses
                                                  .where((b) => b.id == value)
                                                  .firstOrNull
                                                  ?.address ??
                                              '';
                                        })),
                            const SizedBox(height: 8),
                          ],
                          if (!draft.legacy) ...[
                            OutlinedButton.icon(
                              icon: const Icon(Icons.search),
                              label: Text(draft.values['template'] ??
                                  (track() == 'vehicle'
                                      ? 'Choose vehicle model'
                                      : 'Choose catalogue template')),
                              onPressed: businessId == null
                                  ? null
                                  : () async {
                                      final t = await chooseRentalTemplate(ctx,
                                          track: track());
                                      if (t == null ||
                                          !ctx.mounted ||
                                          draft.values['template'] == t.name) {
                                        return;
                                      }
                                      setSheet(() {
                                        draft.pick(t);
                                        nameCtrl.text = t.name;
                                        feedback = null;
                                        category = switch (t.group) {
                                          'power_generators' ||
                                          'pumps_washers' =>
                                            'TOOLS',
                                          'construction_tools' => t.name
                                                  .toLowerCase()
                                                  .contains('drill')
                                              ? 'DRILL'
                                              : 'TOOLS',
                                          'event_furniture_pandal' =>
                                            'FURNITURE',
                                          'sound_mike_lighting' => 'PARTY',
                                          'cooling_utilities' => 'ELECTRONICS',
                                          _ => 'VEHICLE'
                                        };
                                      });
                                    },
                            ),
                            if (draft.values['template'] != null)
                              packageFields(),
                          ],
                          TextField(
                              controller: nameCtrl,
                              scrollPadding: fieldPad,
                              style: TextStyle(color: ctx.gx.ink, fontSize: 14),
                              decoration:
                                  dec('Item name — e.g. Bosch drill machine')),
                          const SizedBox(height: 10),
                          Text('Category',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ctx.gx.ink.withValues(alpha: 0.55))),
                          const SizedBox(height: 6),
                          DropdownButtonFormField<String>(
                            key: ValueKey(category),
                            isExpanded: true,
                            initialValue:
                                kRentalCategories.any((c) => c.$1 == category)
                                    ? category
                                    : 'OTHER',
                            decoration: dec('Category'),
                            items: kRentalCategories
                                .map((c) => DropdownMenuItem(
                                    value: c.$1, child: Text(c.$2)))
                                .toList(),
                            onChanged: saving || draft.vehicle
                                ? null
                                : (v) =>
                                    setSheet(() => category = v ?? 'OTHER'),
                          ),
                          const SizedBox(height: 10),
                          Text('Item condition',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ctx.gx.ink.withValues(alpha: 0.55))),
                          const SizedBox(height: 6),
                          Wrap(spacing: 8, children: [
                            for (final c in kRentalConditions)
                              ChoiceChip(
                                label: Text(c.$2),
                                selected: condition == c.$1,
                                onSelected: saving
                                    ? null
                                    : (_) => setSheet(() => condition = c.$1),
                              ),
                          ]),
                          const SizedBox(height: 8),
                          TextField(
                              controller: quantityCtrl,
                              keyboardType: TextInputType.number,
                              scrollPadding: fieldPad,
                              decoration: dec('Units in stock')
                                  .copyWith(labelText: 'Units in stock')),
                          const SizedBox(height: 8),
                          TextField(
                              controller: descCtrl,
                              maxLines: 2,
                              scrollPadding: fieldPad,
                              style: TextStyle(color: ctx.gx.ink, fontSize: 14),
                              decoration: dec('Description (optional)')),
                          const SizedBox(height: 12),
                          const Text('Specifications',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                          for (var i = 0; i < specifications.length; i++)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(specifications[i].label),
                              subtitle: Text(specifications[i].value),
                              onTap: saving ? null : () => editSpecification(i),
                              trailing: IconButton(
                                tooltip: 'Remove ${specifications[i].label}',
                                icon: const Icon(Icons.close),
                                onPressed: saving
                                    ? null
                                    : () => setSheet(
                                        () => specifications.removeAt(i)),
                              ),
                            ),
                          if (specifications.length < maxRentalSpecifications)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed:
                                    saving ? null : () => editSpecification(),
                                icon: const Icon(Icons.add),
                                label: const Text('Add specification'),
                              ),
                            ),
                        ] else if (step == 2) ...[
                          if (draft.legacy) ...[
                            Row(children: [
                              Expanded(
                                child: TextField(
                                    controller: hourlyCtrl,
                                    keyboardType: TextInputType.number,
                                    scrollPadding: fieldPad,
                                    style: TextStyle(
                                        color: ctx.gx.ink, fontSize: 14),
                                    decoration: dec('₹ / hour')),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                    controller: dailyCtrl,
                                    keyboardType: TextInputType.number,
                                    scrollPadding: fieldPad,
                                    style: TextStyle(
                                        color: ctx.gx.ink, fontSize: 14),
                                    decoration: dec('₹ / day (optional)')),
                              ),
                            ]),
                          ] else
                            packageFields(),
                          if (!draft.vehicle) ...[
                            const SizedBox(height: 8),
                            TextField(
                                controller: minimumCtrl,
                                keyboardType: TextInputType.number,
                                scrollPadding: fieldPad,
                                decoration: dec('Minimum rental hours')
                                    .copyWith(
                                        labelText:
                                            'Minimum rental duration (hours)')),
                          ],
                          const SizedBox(height: 12),
                          Text('Late fee / extra-hour charge ₹',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ctx.gx.ink.withValues(alpha: 0.55))),
                          const SizedBox(height: 6),
                          TextField(
                              controller: lateCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              scrollPadding: fieldPad,
                              decoration:
                                  dec('₹ per extra hour after booked time')),
                          const SizedBox(height: 8),
                        ] else if (step == 3) ...[
                          if (!draft.legacy) packageFields(),
                          const SizedBox(height: 12),
                          Text('Refundable deposit ₹',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ctx.gx.ink.withValues(alpha: 0.55))),
                          const SizedBox(height: 6),
                          TextField(
                              controller: depositCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              scrollPadding: fieldPad,
                              decoration: dec('Returned after a good return')),
                          const SizedBox(height: 12),
                          Row(children: [
                            Expanded(
                                child: Text('Booking advance',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: ctx.gx.ink
                                            .withValues(alpha: 0.55)))),
                            ChoiceChip(
                                label: const Text('₹'),
                                selected: !advanceIsPercent,
                                onSelected: saving
                                    ? null
                                    : (_) => setSheet(
                                        () => advanceIsPercent = false)),
                            const SizedBox(width: 6),
                            ChoiceChip(
                                label: const Text('%'),
                                selected: advanceIsPercent,
                                onSelected: saving
                                    ? null
                                    : (_) => setSheet(
                                        () => advanceIsPercent = true)),
                          ]),
                          const SizedBox(height: 6),
                          TextField(
                            controller: advanceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            scrollPadding: fieldPad,
                            decoration: dec(advanceIsPercent
                                ? 'Booking advance %  (0 = 20%)'
                                : 'Booking advance ₹  (0 = 20%)'),
                          ),
                          SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Offer delivery'),
                              value: deliveryAvailable,
                              onChanged: (value) =>
                                  setSheet(() => deliveryAvailable = value)),
                          if (deliveryAvailable) ...[
                            Text('Delivery charge ₹',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: ctx.gx.ink.withValues(alpha: 0.55))),
                            const SizedBox(height: 6),
                            TextField(
                                controller: deliveryCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                scrollPadding: fieldPad,
                                decoration:
                                    dec('Delivery charge ₹ per reservation')),
                            const SizedBox(height: 8),
                          ],
                          Text('Cancellation policy',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ctx.gx.ink.withValues(alpha: 0.55))),
                          const SizedBox(height: 6),
                          DropdownButtonFormField<String>(
                            initialValue: kRentalCancelPolicies
                                    .any((p) => p.$1 == cancelPolicy)
                                ? cancelPolicy
                                : 'FLEXIBLE',
                            decoration: dec('Cancellation policy'),
                            items: kRentalCancelPolicies
                                .map((p) => DropdownMenuItem(
                                    value: p.$1, child: Text(p.$2)))
                                .toList(),
                            onChanged: saving
                                ? null
                                : (v) => setSheet(
                                    () => cancelPolicy = v ?? 'FLEXIBLE'),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(rentalCancelPolicyCopy(cancelPolicy).$2,
                                style: TextStyle(
                                    fontSize: 12,
                                    height: 1.35,
                                    color: ctx.gx.ink.withValues(alpha: 0.5))),
                          ),
                          const SizedBox(height: 12),
                          Text('Rental availability',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ctx.gx.ink.withValues(alpha: 0.55))),
                          const SizedBox(height: 6),
                          Row(children: [
                            Expanded(
                                child: _dateTap(
                                    ctx,
                                    availableFrom == null
                                        ? 'Available from'
                                        : ymd(availableFrom)!, () async {
                              final picked = await showGxCalendar(ctx,
                                  title: 'Available from',
                                  initialDate: availableFrom,
                                  firstDate: DateTime.now()
                                      .subtract(const Duration(days: 1)),
                                  lastDate: DateTime.now()
                                      .add(const Duration(days: 366)),
                                  accent: businessActionGreen);
                              if (picked != null) {
                                setSheet(() => availableFrom = picked);
                              }
                            })),
                            const SizedBox(width: 8),
                            Expanded(
                                child: _dateTap(
                                    ctx,
                                    availableUntil == null
                                        ? 'Available until'
                                        : ymd(availableUntil)!, () async {
                              final picked = await showGxCalendar(ctx,
                                  title: 'Available until',
                                  initialDate: availableUntil ?? availableFrom,
                                  firstDate: availableFrom ??
                                      DateTime.now()
                                          .subtract(const Duration(days: 1)),
                                  lastDate: DateTime.now()
                                      .add(const Duration(days: 366)),
                                  accent: businessActionGreen);
                              if (picked != null) {
                                setSheet(() => availableUntil = picked);
                              }
                            })),
                          ]),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: saving
                                  ? null
                                  : () => setSheet(() {
                                        availableFrom = null;
                                        availableUntil = null;
                                      }),
                              child: const Text('Clear dates (always)'),
                            ),
                          ),
                          Wrap(spacing: 6, runSpacing: 4, children: [
                            for (final d in kRentalWeekdays)
                              FilterChip(
                                label: Text(d.$2),
                                selected: weekdays.contains(d.$1),
                                onSelected: saving
                                    ? null
                                    : (on) => setSheet(() {
                                          weekdays = [...weekdays];
                                          if (on) {
                                            if (!weekdays.contains(d.$1)) {
                                              weekdays.add(d.$1);
                                            }
                                          } else {
                                            weekdays.remove(d.$1);
                                          }
                                          weekdays.sort();
                                        }),
                              ),
                          ]),
                          const SizedBox(height: 8),
                          Row(children: [
                            Expanded(
                                child: _dateTap(
                                    ctx,
                                    slotStart == null
                                        ? 'Hours from'
                                        : rentalMinutesLabel(slotStart),
                                    () async {
                              final t = await showGxTimePicker(ctx,
                                  title: 'Available from',
                                  initialTime: slotStart == null
                                      ? const TimeOfDay(hour: 9, minute: 0)
                                      : TimeOfDay(
                                          hour: slotStart! ~/ 60,
                                          minute: slotStart! % 60),
                                  accent: businessActionGreen);
                              if (t != null) {
                                setSheet(() => slotStart =
                                    minutesFromHourMinute(t.hour, t.minute));
                              }
                            })),
                            const SizedBox(width: 8),
                            Expanded(
                                child: _dateTap(
                                    ctx,
                                    slotEnd == null
                                        ? 'Hours until'
                                        : rentalMinutesLabel(slotEnd),
                                    () async {
                              final t = await showGxTimePicker(ctx,
                                  title: 'Available until',
                                  initialTime: slotEnd == null
                                      ? const TimeOfDay(hour: 18, minute: 0)
                                      : TimeOfDay(
                                          hour: slotEnd! ~/ 60,
                                          minute: slotEnd! % 60),
                                  accent: businessActionGreen);
                              if (t != null) {
                                setSheet(() => slotEnd =
                                    minutesFromHourMinute(t.hour, t.minute));
                              }
                            })),
                          ]),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: saving
                                  ? null
                                  : () => setSheet(() {
                                        slotStart = null;
                                        slotEnd = null;
                                      }),
                              child: const Text('Any time of day'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                              controller: pickupCtrl,
                              enabled: !saving,
                              maxLines: 2,
                              onChanged: (_) => setSheet(() {
                                    pickupEdited = true;
                                    pickupLat = null;
                                    pickupLng = null;
                                  }),
                              scrollPadding: fieldPad,
                              decoration: dec('Pickup address')),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: saving
                                ? null
                                : () async {
                                    final city = ref.read(currentCityProvider);
                                    final result =
                                        await Navigator.push<PinnedLocation>(
                                      ctx,
                                      ModuleRoute.business(
                                        builder: (_) => LocationPinScreen(
                                          initialLat: pickupLat ??
                                              loc?.lat ??
                                              city?.lat ??
                                              LocationPinScreen.overviewLat,
                                          initialLng: pickupLng ??
                                              loc?.lng ??
                                              city?.lng ??
                                              LocationPinScreen.overviewLng,
                                          initialAddress:
                                              pickupCtrl.text.trim().isEmpty
                                                  ? null
                                                  : pickupCtrl.text.trim(),
                                        ),
                                      ),
                                    );
                                    if (result == null || !ctx.mounted) return;
                                    setSheet(() {
                                      pickupLat = result.lat;
                                      pickupLng = result.lng;
                                      if ((!pickupEdited ||
                                              pickupCtrl.text.trim().isEmpty) &&
                                          result.address.trim().isNotEmpty) {
                                        pickupCtrl.text = result.address.trim();
                                        pickupEdited = false;
                                      }
                                    });
                                  },
                            icon: Icon(
                              pickupLat == null
                                  ? Icons.add_location_alt_outlined
                                  : Icons.edit_location_alt_outlined,
                              size: 18,
                            ),
                            label: Text(pickupLat == null
                                ? 'Pin exact pickup location'
                                : 'Pickup pinned · tap to change'),
                          ),
                          const SizedBox(height: 8),
                          Text('Pickup instructions (optional)',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ctx.gx.ink.withValues(alpha: 0.55))),
                          const SizedBox(height: 6),
                          TextField(
                              controller: instructionsCtrl,
                              maxLines: 2,
                              maxLength: 280,
                              scrollPadding: fieldPad,
                              decoration: dec(
                                  'Call before pickup, floor / building note')),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 76,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                for (var i = 0; i < photos.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Stack(
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          child: Image.network(
                                            resolveProfileImageUrl(photos[i]) ??
                                                photos[i],
                                            width: 76,
                                            height: 76,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) =>
                                                Container(
                                              width: 76,
                                              height: 76,
                                              color: ctx.gx.card2,
                                              child: Icon(Icons.image_outlined,
                                                  color: ctx.gx.ink
                                                      .withValues(alpha: 0.35)),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          top: 2,
                                          right: 2,
                                          child: GestureDetector(
                                            onTap: uploading
                                                ? null
                                                : () => setSheet(
                                                    () => photos.removeAt(i)),
                                            child: const CircleAvatar(
                                              radius: 11,
                                              backgroundColor: Colors.black54,
                                              child: Icon(Icons.close,
                                                  size: 14,
                                                  color: Colors.white),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (photos.length < kMaxRentalPhotos)
                                  GxPressable(
                                    onTap: uploading ? null : pickImages,
                                    child: Container(
                                      width: 76,
                                      height: 76,
                                      decoration: BoxDecoration(
                                        color: ctx.gx.card2,
                                        borderRadius: BorderRadius.circular(12),
                                        border:
                                            Border.all(color: ctx.gx.border),
                                      ),
                                      child: uploading
                                          ? const Center(
                                              child: SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2)))
                                          : Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Icon(
                                                    Icons
                                                        .add_photo_alternate_outlined,
                                                    color: ctx.gx.ink
                                                        .withValues(
                                                            alpha: 0.55)),
                                                const SizedBox(height: 4),
                                                Text(
                                                  photos.isEmpty
                                                      ? 'Add photos'
                                                      : 'Add',
                                                  style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: ctx.gx.ink
                                                          .withValues(
                                                              alpha: 0.55)),
                                                ),
                                              ],
                                            ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Up to $kMaxRentalPhotos photos. First photo is the cover.',
                            style: TextStyle(
                                fontSize: 11.5,
                                color: ctx.gx.ink.withValues(alpha: 0.45)),
                          ),
                        ] else ...[
                          if (photos.isNotEmpty)
                            Image.network(
                                resolveProfileImageUrl(photos.first) ??
                                    photos.first,
                                height: 140,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const Icon(Icons.photo_outlined)),
                          Text(nameCtrl.text.trim(),
                              style: Theme.of(ctx).textTheme.titleLarge),
                          if (draft.values['variant'] != null)
                            Text(draft.values['variant']!),
                          Text(
                              '${quantityCtrl.text} units · ${rentalConditionLabel(condition)}'),
                          Text(preview().summary,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: businessActionGreen)),
                          Text(preview().billing),
                          const Divider(),
                          Text('Pickup · ${pickupCtrl.text}'),
                          Text('Deposit ₹${depositCtrl.text} per unit'),
                          if (deliveryAvailable)
                            Text('Delivery ₹${deliveryCtrl.text} per booking'),
                          Text(rentalCancelPolicyCopy(cancelPolicy).$2),
                          if (!draft.legacy)
                            RentalQuotePreview(
                                package: preview(),
                                stock: int.parse(quantityCtrl.text),
                                deposit: double.parse(depositCtrl.text),
                                minimum: int.parse(minimumCtrl.text)),
                          SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Visible to customers'),
                              subtitle: const Text(
                                  'You can change availability from your inventory.'),
                              value: listed,
                              onChanged: saving
                                  ? null
                                  : (v) => setSheet(() => listed = v)),
                        ],
                      ],
                    ),
                  ),
                ),
                if (feedback != null)
                  Text(feedback!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                const SizedBox(height: 10),
                Row(children: [
                  if (step > 1)
                    TextButton(
                        onPressed: saving || uploading
                            ? null
                            : () => setSheet(() {
                                  step--;
                                  feedback = null;
                                }),
                        child: const Text('Back')),
                  Expanded(
                      child: GxButton(
                    label: saving
                        ? 'Saving…'
                        : step == 4
                            ? 'Save item'
                            : 'Continue',
                    onTap: saving || uploading ? null : advance,
                  )),
                ]),
              ],
            ),
          );
        });
      }),
    );

    nameCtrl.dispose();
    hourlyCtrl.dispose();
    dailyCtrl.dispose();
    descCtrl.dispose();
    quantityCtrl.dispose();
    pickupCtrl.dispose();
    deliveryCtrl.dispose();
    depositCtrl.dispose();
    advanceCtrl.dispose();
    minimumCtrl.dispose();
    instructionsCtrl.dispose();
    lateCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final businesses = ref.watch(myBusinessesProvider);
    _verified = businesses.asData?.value
            .where((b) => b.type == 'RENTAL' && b.status == 'VERIFIED')
            .toList() ??
        const [];
    if (widget.businessId != null) {
      _business = businesses.asData?.value
          .where((b) => b.id == widget.businessId)
          .firstOrNull;
      if (businesses.hasValue && !businesses.isLoading && _business == null) {
        return Scaffold(
            appBar: AppBar(title: const Text('Rental business')),
            body: const Center(
                child: Text('This business is no longer available.')));
      }
    }
    return BusinessWorkspace(builder: _buildWorkspace);
  }

  Widget _buildWorkspace(BuildContext context) {
    final vehicle = _business?.rentalTrack == 'vehicle';
    final itemsLabel = vehicle ? 'Vehicles' : 'Items';
    final canGoBack =
        _tab == 2 || widget.showRequests || widget.initialReservationId != null;
    return PopScope(
      canPop: canGoBack,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !canGoBack) setState(() => _tab = 2);
      },
      child: Scaffold(
        backgroundColor: context.gx.bg,
        appBar: AppBar(
          leading: canGoBack
              ? null
              : BackButton(onPressed: () => setState(() => _tab = 2)),
          title: Text(switch (_tab) {
            0 => itemsLabel,
            1 => 'Item Requests',
            _ => 'Rental business'
          }),
          actions: [
            IconButton(
                tooltip: 'Refresh rentals',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh))
          ],
        ),
        body: SafeArea(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_error!),
                                  TextButton(
                                      onPressed: _load,
                                      child: const Text('Try again'))
                                ])))
                    : Column(children: [
                        Expanded(
                            child: RefreshIndicator(
                                onRefresh: _load,
                                child: switch (_tab) {
                                  0 => _itemsList(),
                                  1 => RentalRequests(
                                      key: ValueKey((
                                        _itemScope,
                                        _focusId,
                                        _initialStage
                                      )),
                                      rows: _reservations,
                                      items: _items,
                                      businessId: widget.businessId,
                                      initialItemId: _itemScope,
                                      initialRequestId: _focusId,
                                      initialStage: _initialStage,
                                      onChanged: _load),
                                  _ => _dashboard(itemsLabel, vehicle),
                                })),
                        if (_tab == 0)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                              child: GxButton(
                                  label: vehicle ? 'Add vehicle' : 'Add item',
                                  icon: Icons.add_rounded,
                                  onTap: () => _openItemSheet())),
                      ])),
      ),
    );
  }

  Widget _dashboard(String itemsLabel, bool vehicle) {
    final business = _business;
    final pending =
        _reservations.where((r) => rentalStage(r) == 'Pending').length;
    final active = _items.where((i) => i['isAvailable'] == true).length;
    final dispatched =
        _reservations.where((r) => rentalStage(r) == 'Dispatched').length;
    void openItems() => setState(() => _tab = 0);
    Widget shortcut(int value, String label, VoidCallback open) => Expanded(
            child: TextButton(
          style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 3)),
          onPressed: open,
          child: Column(children: [
            Text('$value',
                style:
                    const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12)),
          ]),
        ));
    Widget tile(IconData icon, String label, String hint, VoidCallback open) =>
        Card(
            margin: const EdgeInsets.only(bottom: 10),
            color: context.gx.card,
            child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                leading: CircleAvatar(
                    backgroundColor: const Color(0xffe2f6e9),
                    child: Icon(icon, color: const Color(0xff106934))),
                title: Text(label,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(hint),
                trailing: const Icon(Icons.chevron_right),
                onTap: open));
    return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Container(
              padding: const EdgeInsets.all(18),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: const LinearGradient(
                      colors: [Color(0xff105632), Color(0xff1c794e)])),
              child: DefaultTextStyle(
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            vehicle
                                ? 'VEHICLE RENTALS'
                                : business?.rentalTrack == 'equipment'
                                    ? 'EQUIPMENT RENTALS'
                                    : 'RENTAL SERVICES',
                            style: const TextStyle(
                                fontSize: 11,
                                letterSpacing: 1.2,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        Text(business?.name ?? 'Manage rentals',
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 22)),
                        if (business?.address?.isNotEmpty == true)
                          Text(business!.address!),
                        const Divider(color: Colors.white30, height: 22),
                        Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              shortcut(active, 'Available', openItems),
                              shortcut(
                                  pending,
                                  'Pending Requests',
                                  () => _showItemRequests(null,
                                      stage: 'Pending')),
                              shortcut(
                                  dispatched,
                                  'Active Out',
                                  () => _showItemRequests(null,
                                      stage: 'Dispatched')),
                            ]),
                        if (business != null &&
                            business.rentalAreaIds.isNotEmpty)
                          Text(
                              'Service areas · ${business.rentalAreaIds.length}'),
                      ]))),
          if (widget.businessId == null)
            for (final b in _verified)
              tile(Icons.storefront_outlined, b.name,
                  'Rental dashboard & calendar', () async {
                await Navigator.of(context).push(ModuleRoute.business(
                    builder: (_) => OwnerRentalsScreen(businessId: b.id)));
                if (mounted) await _load();
              }),
          tile(
              vehicle
                  ? Icons.directions_car_outlined
                  : Icons.inventory_2_outlined,
              itemsLabel,
              '$active available · ${_items.length} listed',
              openItems),
          if (widget.businessId != null)
            tile(
                Icons.calendar_month_outlined,
                'Calendar & Bookings',
                'Availability, offline bookings and buffer time',
                _openCalendar),
          tile(
              Icons.inbox_outlined,
              'Item Requests',
              '$pending pending · ${_reservations.length} total',
              () => _showItemRequests(null)),
          if (business != null) RentalBusinessTools(business: business),
        ]);
  }

  Widget _dateTap(BuildContext ctx, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: ctx.gx.card2,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ctx.gx.border),
        ),
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: ctx.gx.ink)),
      ),
    );
  }

  Widget _itemsList() {
    if (_items.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 80),
        Center(
          child: Text('No items yet — list your first one below',
              style: TextStyle(
                  fontSize: 13.5,
                  color: context.gx.ink.withValues(alpha: 0.5))),
        ),
      ]);
    }
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      itemCount: _items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final item = _items[i];
        final available = item['isAvailable'] == true;
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.gx.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.gx.border, width: 1.5),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                  child: Text('${item['name'] ?? ''}',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800))),
              Text(available ? 'Live' : 'Hidden'),
              Switch(
                value: available,
                activeThumbColor: businessActionGreen,
                onChanged: (v) async {
                  try {
                    await ref
                        .read(rentalsRepositoryProvider)
                        .updateItem(item['id'].toString(), {'isAvailable': v});
                    if (mounted) _load();
                  } catch (e) {
                    if (context.mounted) {
                      showGxSnack(context, 'Could not change availability: $e',
                          type: GxSnackType.error);
                    }
                  }
                },
              ),
            ]),
            if (item['rentalTerms']?['variant'] != null)
              Text('${item['rentalTerms']['variant']}'),
            Text(
                '${rentalCategoryLabel('${item['category']}')} · ${rentalConditionLabel('${item['condition']}')} · ${item['quantity'] ?? 1} units'),
            Text(RentalPackages.fromItem(item).summary,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: businessActionGreen)),
            Wrap(spacing: 6, children: [
              TextButton.icon(
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  onPressed: () => _openItemSheet(existing: item),
                  label: const Text('Edit')),
              TextButton.icon(
                  icon: const Icon(Icons.calendar_month_outlined, size: 16),
                  onPressed: () => _openCalendar(item['id'].toString()),
                  label: const Text('Calendar')),
              TextButton.icon(
                  icon: const Icon(Icons.inbox_outlined, size: 16),
                  onPressed: () => _showItemRequests(item['id'].toString()),
                  label: const Text('Requests')),
            ]),
          ]),
        );
      },
    );
  }
}
