import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../business/service_subscription_screen.dart';
import '../events/hall_customer_flow_screen.dart' show hallPhoto;
import 'hall_access.dart';
import 'hall_owner_ui.dart';

class HallPhotosScreen extends HallAccessScreen {
  const HallPhotosScreen({
    super.key,
    required super.business,
    required this.hallId,
  });
  final String hallId;

  @override
  Widget buildVerified(Business current) =>
      _HallPhotos(business: current, hallId: hallId);
}

class _HallPhotos extends ConsumerStatefulWidget {
  const _HallPhotos({
    required this.business,
    required this.hallId,
  });
  final Business business;
  final String hallId;

  @override
  ConsumerState<_HallPhotos> createState() => _HallPhotosScreenState();
}

class _HallPhotosScreenState extends ConsumerState<_HallPhotos> {
  List<Map<String, dynamic>> _media = [];
  String? _cover, _name;
  bool _loading = true, _busy = false, _uploading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(hallRepositoryProvider);
      final (media, hall) = await (
        repo.listMedia(widget.business.id, widget.hallId),
        repo.getHall(widget.business.id, widget.hallId),
      ).wait;
      if (!mounted) return;
      setState(() {
        _media = media;
        _cover = hall['coverImageUrl'] as String?;
        _name = hall['name'] as String?;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = e;
        });
    }
  }

  Future<void> _edit(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!await action() || !mounted) return;
      ref.invalidate(serviceSubscriptionProvider(widget.business.id));
      await _load();
    } catch (e) {
      if (!mounted) return;
      if (await handleServiceRestriction(context, ref, widget.business, e) ||
          !mounted) return;
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
          _uploading = false;
        });
    }
  }

  Future<void> _pick({bool cover = false}) => _edit(() async {
        final replacing = cover && (_cover ?? '').isNotEmpty;
        if (!await allowServiceFeature(
                context, ref, widget.business, ServiceFeature.photos,
                delta: replacing ? -1 : 0) ||
            !mounted) return false;
        final picked = await ImagePicker()
            .pickImage(source: ImageSource.gallery, maxWidth: 1600);
        if (picked == null || !mounted) return false;
        setState(() => _uploading = true);
        final business = ref.read(businessRepositoryProvider);
        final repo = ref.read(hallRepositoryProvider);
        final url =
            await business.uploadImage(await picked.readAsBytes(), picked.name);
        if (cover) {
          await repo.patchHall(
              widget.business.id, widget.hallId, {'coverImageUrl': url});
        } else {
          await repo.addMedia(widget.business.id, widget.hallId, url);
        }
        return true;
      });

  Future<void> _remove(String id) => _edit(() async {
        final remove = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete this photo?'),
            content:
                const Text('This photo will be removed from the hall gallery.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (remove != true || !mounted) return false;
        await ref
            .read(hallRepositoryProvider)
            .removeMedia(widget.business.id, widget.hallId, id);
        return true;
      });

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('Photos & gallery')),
            body: SafeArea(top: false, child: _body()),
          ));

  Widget _addPhoto(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _busy ? null : () => _pick(),
          child: Center(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_photo_alternate_outlined,
                  color: businessAccent(context), size: 27),
              const SizedBox(height: 5),
              Flexible(
                  child: Text('Add photo',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: businessAccent(context),
                          fontWeight: FontWeight.w700))),
            ],
          )),
        ),
      );

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null)
      return GxNetworkError(
        title: 'Could not load hall photos',
        error: _error!,
        onRetry: _load,
      );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if ((_name ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_name!,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        if (_uploading) const LinearProgressIndicator(),
        OwnerPanel([
          const OwnerHeading('Cover photo'),
          hallPhoto(_cover, height: 185),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _pick(cover: true),
            icon: const Icon(Icons.image_outlined),
            label: const Text('Change cover'),
          ),
        ]),
        const SizedBox(height: 14),
        OwnerPanel([
          OwnerHeading('Gallery', trailing: Text('${_media.length}')),
          if (_media.isEmpty) const Text('No gallery photos yet.'),
          GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 180,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8),
            itemCount: _media.length + 1,
            itemBuilder: (context, i) {
              if (i == _media.length) return _addPhoto(context);
              final item = _media[i];
              return Stack(fit: StackFit.expand, children: [
                hallPhoto(item['url'] as String?),
                Positioned(
                  top: 4,
                  right: 4,
                  child: IconButton.filled(
                    tooltip: 'Delete photo',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.delete_outline),
                    onPressed:
                        _busy ? null : () => _remove(item['id'] as String),
                  ),
                ),
              ]);
            },
          ),
        ]),
      ],
    );
  }
}
