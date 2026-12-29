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
  const ShopGalleryScreen({super.key, required this.business});
  final Business business;

  @override
  ConsumerState<ShopGalleryScreen> createState() => _ShopGalleryScreenState();
}

class _ShopGalleryScreenState extends ConsumerState<ShopGalleryScreen> {
  bool _busy = false;

  Future<void> _update(List<String> photos, {String? remove}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(businessRepositoryProvider);
      final result = [...photos];
      if (remove != null) {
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
        result.remove(remove);
      } else {
        final image = await ImagePicker().pickImage(
            source: ImageSource.gallery,
            maxWidth: 1800,
            maxHeight: 1800,
            imageQuality: 85);
        if (!mounted || image == null) return;
        if (!RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false)
            .hasMatch(image.name)) {
          showGxSnack(context, 'Choose a JPEG, PNG or WebP image.');
          return;
        }
        result
            .add(await repo.uploadImage(await image.readAsBytes(), image.name));
      }
      if (!mounted) return;
      await repo.saveShopGallery(widget.business.id, result);
      if (!mounted) return;
      ref.invalidate(shopSubscriptionProvider(widget.business.id));
      showGxSnack(context, 'Shop gallery updated', type: GxSnackType.success);
    } catch (error) {
      if (mounted) {
        showGxSnack(context, apiErrorMessage(error), type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = shopSubscriptionProvider(widget.business.id);
    final snapshot = ref.watch(provider);
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(title: const Text('Shop gallery')),
              body: snapshot.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(
                    child: TextButton(
                        onPressed: () => ref.invalidate(provider),
                        child: Text('${apiErrorMessage(error)}\nTry again'))),
                data: (sub) => Align(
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
                                  'Customers can see these photos in your public shop listing. Only add shop images. Keep private documents out of the gallery.'),
                              const SizedBox(height: 16),
                              if (sub.photos.isNotEmpty)
                                ShopGallery(
                                    photos: sub.photos,
                                    onRemove: _busy || snapshot.isLoading
                                        ? null
                                        : (photo) =>
                                            _update(sub.photos, remove: photo)),
                              const SizedBox(height: 16),
                              Text(
                                  '${sub.photos.length} of 20 photos · JPEG, PNG or WebP'),
                              const SizedBox(height: 10),
                              FilledButton.icon(
                                  onPressed: _busy ||
                                          snapshot.isLoading ||
                                          sub.photos.length >= 20
                                      ? null
                                      : () => _update(sub.photos),
                                  icon: const Icon(
                                      Icons.add_photo_alternate_outlined),
                                  label: const Text('Add public photo')),
                              if (_busy) const LinearProgressIndicator(),
                            ]))),
              ),
            ));
  }
}
