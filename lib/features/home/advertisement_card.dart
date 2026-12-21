import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../repositories/advertisement_repository.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';

final advertisementLauncherProvider = Provider(
    (_) => (Uri url) => launchUrl(url, mode: LaunchMode.externalApplication));

/// The carousel supplies the width. Let the decoded poster determine its height.
class OfferPoster extends StatelessWidget {
  const OfferPoster({super.key, required this.url, this.onLoaded});

  final String url;
  final VoidCallback? onLoaded;

  @override
  Widget build(BuildContext context) => Image.network(
        url,
        width: double.infinity,
        alignment: Alignment.center,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        frameBuilder: (_, image, frame, __) {
          if (frame == null) return const AspectRatio(aspectRatio: 2);
          onLoaded?.call();
          return image;
        },
        errorBuilder: (_, __, ___) => SizedBox(
          height: 88,
          child: Icon(Icons.campaign_outlined,
              size: 34, color: context.gxMutedInk),
        ),
      );
}

class AdvertisementCard extends ConsumerStatefulWidget {
  const AdvertisementCard({super.key, required this.ad, required this.events});

  final Advertisement ad;
  final AdvertisementEvents events;

  @override
  ConsumerState<AdvertisementCard> createState() => _AdvertisementCardState();
}

class _AdvertisementCardState extends ConsumerState<AdvertisementCard> {
  Listenable? _scroll;
  List<ScrollableState> _viewports = [];
  bool _current = false;
  bool _loaded = false;
  bool _queued = false;
  bool _recorded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) != false &&
        TickerMode.valuesOf(context).enabled;
    _scroll?.removeListener(_checkVisibility);
    _viewports = [
      for (final axis in Axis.values)
        if (Scrollable.maybeOf(context, axis: axis) case final viewport?)
          viewport,
    ];
    _scroll = Listenable.merge(_viewports.map((v) => v.position).toList())
      ..addListener(_checkVisibility);
    _checkVisibility();
  }

  @override
  void dispose() {
    _scroll?.removeListener(_checkVisibility);
    super.dispose();
  }

  // Both the vertical Home list and the horizontal slider preload children.
  // Count a decoded poster only after at least half its card is in view.
  void _checkVisibility() {
    if (!_loaded || !_current || _queued || _recorded) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted ||
          !_current ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final card = context.findRenderObject() as RenderBox?;
      if (card == null ||
          !card.attached ||
          !card.hasSize ||
          card.size.isEmpty) {
        return;
      }
      var visible = card.localToGlobal(Offset.zero) & card.size;
      for (final viewport in _viewports) {
        final box = viewport.context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) return;
        visible = visible.intersect(box.localToGlobal(Offset.zero) & box.size);
      }
      if (visible.isEmpty ||
          visible.width * visible.height <
              card.size.width * card.size.height / 2) {
        return;
      }
      _recorded = true;
      unawaited(widget.events.record(widget.ad));
    });
  }

  Future<void> _open() async {
    final ad = widget.ad;
    final url = ad.redirect;
    if (url == null || ad.expired) return;
    unawaited(widget.events.record(ad, click: true));
    try {
      if (await ref.read(advertisementLauncherProvider)(url)) return;
    } catch (_) {
      // The platform can reject an external launch even for a valid URL.
    }
    if (mounted) showGxSnack(context, 'Could not open this link.');
  }

  @override
  Widget build(BuildContext context) {
    final ad = widget.ad;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Material(
        color: context.gx.card,
        clipBehavior: Clip.antiAlias,
        borderOnForeground: false,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: context.gx.border),
          // Only round the caption so artwork at the top corners stays visible.
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
        ),
        child: InkWell(
          onTap: ad.redirect == null ? null : _open,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OfferPoster(
                url: ad.posterUrl,
                onLoaded: () {
                  _loaded = true;
                  _checkVisibility();
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Sponsored',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: context.gxAccentInk)),
                          Text(ad.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: context.gx.ink)),
                          if (ad.description.isNotEmpty)
                            Text(ad.description,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12, color: context.gxMutedInk)),
                        ],
                      ),
                    ),
                    if (ad.redirect != null)
                      Icon(Icons.open_in_new_rounded,
                          size: 19, color: context.gxAccentInk),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
