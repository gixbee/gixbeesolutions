import 'package:flutter/material.dart';

import '../../shared/media/profile_photo.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../theme.dart';

/// The listing's public cover image, or a category icon when no cover is available.
class BusinessThumbnail extends StatelessWidget {
  const BusinessThumbnail({
    super.key,
    this.coverImageUrl,
    this.icon = Icons.storefront_outlined,
    this.size = 64,
  });

  final String? coverImageUrl;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = resolveProfileImageUrl(coverImageUrl);
    final fallback = ColoredBox(
      color: context.gx.card2,
      child: Icon(icon, size: size * 0.5, color: businessAccent(context)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox.square(
        dimension: size,
        child: url == null
            ? fallback
            : Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth:
                    (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
                excludeFromSemantics: true,
                frameBuilder: (_, child, frame, __) =>
                    frame == null ? fallback : child,
                errorBuilder: (_, __, ___) => fallback,
              ),
      ),
    );
  }
}
