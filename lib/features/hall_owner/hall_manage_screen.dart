import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import 'hall_access.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'hall_calendar_screen.dart';
import '../business/service_subscription_screen.dart';
import 'hall_enquiries_inbox_screen.dart';
import 'hall_operators_screen.dart';
import 'hall_package_wizard_screen.dart';
import 'hall_photos_screen.dart';

class HallManageScreen extends HallAccessScreen {
  const HallManageScreen({
    super.key,
    required super.business,
    required this.hallId,
  });
  final String hallId;

  @override
  Widget buildVerified(Business current) =>
      _HallManage(business: current, hallId: hallId);
}

class _HallManage extends ConsumerStatefulWidget {
  const _HallManage({
    required this.business,
    required this.hallId,
  });
  final Business business;
  final String hallId;

  @override
  ConsumerState<_HallManage> createState() => _HallManageScreenState();
}

class _HallManageScreenState extends ConsumerState<_HallManage> {
  Map<String, dynamic>? _hall;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final h = await ref
          .read(hallRepositoryProvider)
          .getHall(widget.business.id, widget.hallId);
      if (!mounted) return;
      setState(() {
        _hall = h;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showGxSnack(context, '$e', type: GxSnackType.error);
    }
  }

  bool get _packageSaved => _hall?['packageSaved'] == true;

  Future<void> _openGuarded(Widget screen, {required bool needsPackage}) async {
    if (needsPackage && !_packageSaved) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Package required'),
          content: const Text(
            'First complete Price & packages and tap Save Package on Review. Calendar and operator access also depend on your service plan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    if (screen is HallPackageWizardScreen && !_packageSaved &&
        _hall?['listingActive'] != false &&
        !await allowServiceFeature(context, ref, widget.business, ServiceFeature.packages)) return;
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    _load();
  }

  Future<void> _rename() async {
    final controller=TextEditingController(
      text:_hall?['name']?.toString()??'');
    final name=await showDialog<String>(context:context,
      builder:(dialog)=>AlertDialog(
        title:const Text('Hall name'),
        content:TextField(controller:controller,maxLength:150,
          autofocus:true,
          decoration:const InputDecoration(labelText:'Space name',
            hintText:'Grand Hall, Banquet Hall, etc.')),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialog),
            child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(
            dialog,controller.text.trim()),
            child:const Text('Save')),
        ],
      ));
    controller.dispose();
    if(!mounted||name==null)return;
    if(name.isEmpty || name.length>150) {
      showGxSnack(context,'Enter a hall name (1–150 characters).',
        type:GxSnackType.error);
      return;
    }
    try {
      await ref.read(hallRepositoryProvider).patchHall(
        widget.business.id,widget.hallId,{'name':name});
      if(mounted)await _load();
    } catch(e) {
      if(mounted) {
        showGxSnack(context,'Rename failed: $e',
        type:GxSnackType.error);
      }
    }
  }

  Future<void> _archive() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Archive hall?'),
        content: const Text(
          'This removes the hall from your active list. Existing bookings are kept. You cannot archive a hall with active holds or confirmations.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Archive')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref
          .read(hallRepositoryProvider)
          .archiveHall(widget.business.id, widget.hallId);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, '$e', type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final name = (_hall?['name'] as String?) ?? 'Hall';
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              children: [
                BusinessSectionHeading(
                  icon: Icons.account_balance_outlined,
                  title: widget.business.name,
                  subtitle: name,
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: _rename,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Rename hall'),
                  ),
                ),
                _tile(
                  Icons.workspace_premium_outlined,
                  'Service plans',
                  'Package, photo and operator limits',
                  () => _openGuarded(
                    ServiceSubscriptionScreen(business: widget.business),
                    needsPackage: false,
                  ),
                ),
                _tile(
                  Icons.currency_rupee,
                  'Price & packages',
                  'Slots, pricing, cancellation policy',
                  () => _openGuarded(
                    HallPackageWizardScreen(
                      business: widget.business,
                      hallId: widget.hallId,
                    ),
                    needsPackage: false,
                  ),
                ),
                _tile(
                  Icons.calendar_month,
                  'Calendar',
                  'Availability and blocked dates',
                  () => _openGuarded(
                    ServiceCalendarGate(business: widget.business,
                        child: HallCalendarScreen(
                          business: widget.business,
                          hallId: widget.hallId,
                        )),
                    needsPackage: true,
                  ),
                ),
                _tile(
                  Icons.inbox_outlined,
                  'Booking requests',
                  'Assigned enquiries for this hall (read-only for operators)',
                  () => _openGuarded(
                    HallEnquiriesInboxScreen(
                      business: widget.business,
                      hallId: widget.hallId,
                    ),
                    needsPackage: true,
                  ),
                ),
                _tile(
                  Icons.groups_outlined,
                  'Operators',
                  'Who can manage this hall calendar',
                  () => _openGuarded(
                    HallOperatorsScreen(
                      business: widget.business,
                      hallId: widget.hallId,
                    ),
                    needsPackage: true,
                  ),
                ),
                _tile(
                  Icons.photo_library_outlined,
                  'Photos',
                  'Cover image and gallery',
                  () => _openGuarded(
                    HallPhotosScreen(
                      business: widget.business,
                      hallId: widget.hallId,
                    ),
                    needsPackage: false,
                  ),
                ),
                _tile(
                  Icons.archive_outlined,
                  'Archive hall',
                  'Remove from active list',
                  _archive,
                  danger: true,
                ),
              ],
            ),
    );
  }

  Widget _tile(
    IconData icon,
    String title,
    String sub,
    VoidCallback onTap, {
    bool danger = false,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      clipBehavior: Clip.antiAlias,
      child: Builder(builder: (context) => ListTile(
        leading: Icon(icon, color: danger ? Theme.of(context).colorScheme.error : businessAccent(context)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(sub),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      )),
    );
  }
}
