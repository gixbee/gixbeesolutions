import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../repositories/business_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/shop_gallery.dart';

class ShopGalleryScreen extends ConsumerStatefulWidget {
  const ShopGalleryScreen(
      {super.key, required this.business, this.isOperator = false});
  final Business business;
  final bool isOperator;

  @override
  ConsumerState<ShopGalleryScreen> createState() => _ShopGalleryScreenState();
}

class _ShopGalleryScreenState extends ConsumerState<ShopGalleryScreen> {
  bool _busy = false;

  Future<void> _update(List<String> photos, {int? index, int? moveTo}) async {
    if (_busy || widget.isOperator) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(businessRepositoryProvider);
      final result = [...photos];
      if (index != null && moveTo != null) {
        result.insert(moveTo, result.removeAt(index));
      } else if (index != null) {
        final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                    title: const Text('Remove this public photo?'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Back')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Remove')),
                    ]));
        if (!mounted || confirmed != true) return;
        result.removeAt(index);
      } else {
        final images = await ImagePicker()
            .pickMultiImage(maxWidth: 1800, maxHeight: 1800, imageQuality: 85);
        if (!mounted || images.isEmpty) return;
        if (result.length + images.length > 20) {
          showGxSnack(
              context, 'You can add up to ${20 - result.length} more photos.');
          return;
        }
        final supported = RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false);
        if (!images.every((image) => supported.hasMatch(image.name))) {
          showGxSnack(context, 'Choose a JPEG, PNG or WebP image.');
          return;
        }
        for (final image in images) {
          if (!mounted) return;
          result.add(
              await repo.uploadImage(await image.readAsBytes(), image.name));
        }
      }
      if (!mounted) return;
      if (widget.business.type == 'RENTAL') {
        await repo.updateBusiness(widget.business.id, {
          'rentalProfile': {'photos': result},
        });
      } else {
        await repo.saveShopGallery(widget.business.id, result);
        if (!mounted) return;
        ref.invalidate(shopSubscriptionProvider(widget.business.id));
      }
      if (!mounted) return;
      ref.invalidate(myBusinessesProvider);
      showGxSnack(
          context,
          widget.business.type == 'RENTAL'
              ? 'Rental gallery updated'
              : 'Shop gallery updated',
          type: GxSnackType.success);
    } catch (error) {
      if (mounted) {
        showGxSnack(context, apiErrorMessage(error), type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _photo(
      BuildContext context, List<String> photos, int index, bool busy) {
    final cover = index == 0;
    return Card(
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Stack(children: [
            Center(
                child: SizedBox(
                    width: 220, child: ShopGallery(photos: [photos[index]]))),
            if (cover)
              const Positioned(
                  top: 8,
                  left: 8,
                  child: IgnorePointer(
                      child: Chip(
                          avatar: Icon(Icons.check_circle_outline),
                          label: Text('Cover')))),
          ]),
          if (!widget.isOperator)
            Wrap(alignment: WrapAlignment.center, children: [
              IconButton(
                  tooltip: 'Move earlier',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: busy || cover
                      ? null
                      : () => _update(photos, index: index, moveTo: index - 1)),
              IconButton(
                  tooltip: 'Move later',
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: busy || index == photos.length - 1
                      ? null
                      : () => _update(photos, index: index, moveTo: index + 1)),
              IconButton(
                  tooltip: 'Set as cover',
                  icon: Icon(cover ? Icons.star : Icons.star_outline),
                  onPressed: busy || cover
                      ? null
                      : () => _update(photos, index: index, moveTo: 0)),
              IconButton(
                  tooltip: 'Remove photo',
                  icon: Icon(Icons.delete_outline,
                      color: Theme.of(context).colorScheme.error),
                  onPressed: busy ? null : () => _update(photos, index: index)),
            ]),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final provider = shopSubscriptionProvider(widget.business.id);
    final rental = widget.business.type == 'RENTAL';
    final snapshot = rental
        ? ref.watch(myBusinessesProvider).whenData((rows) =>
            rows.firstWhere((b) => b.id == widget.business.id).rentalPhotos)
        : ref.watch(provider).whenData((sub) => sub.photos);
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(title: const Text('Photos & Gallery')),
              body: snapshot.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(
                    child: TextButton(
                        onPressed: () => rental
                            ? ref.invalidate(myBusinessesProvider)
                            : ref.invalidate(provider),
                        child: Text('${apiErrorMessage(error)}\nTry again'))),
                data: (photos) => Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              Text(widget.business.name,
                                  style:
                                      Theme.of(context).textTheme.titleLarge),
                              const SizedBox(height: 10),
                              const Text(
                                  'The first photo is your cover. Customers can see this gallery. Keep private documents out of it.'),
                              const SizedBox(height: 16),
                              if (photos.isEmpty) const Text('No photos yet.'),
                              LayoutBuilder(builder: (context, constraints) {
                                final columns = (constraints.maxWidth / 230)
                                    .floor()
                                    .clamp(1, 3);
                                return Wrap(
                                    alignment: WrapAlignment.center,
                                    children: [
                                      for (var i = 0; i < photos.length; i++)
                                        SizedBox(
                                            width:
                                                constraints.maxWidth / columns,
                                            child: _photo(context, photos, i,
                                                _busy || snapshot.isLoading)),
                                    ]);
                              }),
                              const SizedBox(height: 16),
                              Text(
                                  '${photos.length} of 20 photos · JPEG, PNG or WebP'),
                              const SizedBox(height: 10),
                              if (!widget.isOperator)
                                FilledButton.icon(
                                    onPressed: _busy ||
                                            snapshot.isLoading ||
                                            photos.length >= 20
                                        ? null
                                        : () => _update(photos),
                                    icon: const Icon(
                                        Icons.add_photo_alternate_outlined),
                                    label: const Text('Upload Photos')),
                              if (_busy) const LinearProgressIndicator(),
                            ]))),
              ),
            ));
  }
}
