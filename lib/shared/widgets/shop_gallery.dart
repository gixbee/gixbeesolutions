import 'package:flutter/material.dart';

import '../media/profile_photo.dart' show resolveProfileImageUrl;

/// Only the public gallery returned by the shop API is rendered here.
class ShopGallery extends StatelessWidget {
  const ShopGallery({super.key, required this.photos, this.onRemove});

  final List<String> photos;
  final ValueChanged<String>? onRemove;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 168,
        child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photos.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, index) {
              final photo = photos[index];
              final url = resolveProfileImageUrl(photo);
              if (url == null) return const SizedBox.shrink();
              return ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                      width: 220,
                      child: Stack(fit: StackFit.expand, children: [
                        InkWell(
                            onTap: () => showDialog<void>(
                                context: context,
                                builder: (context) => Dialog.fullscreen(
                                    child: Scaffold(
                                        appBar: AppBar(
                                            leading: const CloseButton(),
                                            title: Text(
                                                'Photo ${index + 1} of ${photos.length}')),
                                        body: Center(
                                            child: InteractiveViewer(
                                                child: Image.network(url,
                                                    errorBuilder: (_, __,
                                                            ___) =>
                                                        const Text(
                                                            'Could not display this photo'))))))),
                            child: Image.network(url,
                                fit: BoxFit.cover,
                                cacheWidth: 640,
                                semanticLabel: 'View shop photo ${index + 1}',
                                errorBuilder: (_, __, ___) =>
                                    const Icon(Icons.broken_image_outlined))),
                        if (onRemove != null)
                          Positioned(
                              top: 6,
                              right: 6,
                              child: IconButton.filled(
                                  tooltip: 'Remove photo',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => onRemove!(photo))),
                      ])));
            }),
      );
}
