import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import '../../shared/widgets/access_guard.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/matching_repository.dart';
import '../../shared/models/job_post.dart' show CandidateApplicationStatus;
import '../../repositories/events_repository.dart' show eventDate, eventMoney, eventError;
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../messages/job_chat_screen.dart';
import 'hiring_flow.dart';
import 'job_contact_consent.dart';

/// The employer workflow still needs the full progress route.
class HiringProgressScreen extends StatelessWidget {
  const HiringProgressScreen({super.key, required this.interestId});
  final String interestId;

  @override
  Widget build(BuildContext context) =>
      _HiringDetails(interestId: interestId, inSheet: false);
}

/// The candidate stays on Applications. Only an explicit card tap opens
/// secondary actions such as interview responses, résumé and withdrawal.
Future<void> showHiringApplicationDetails(BuildContext context, String id) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .85,
        child: AccessGuard(
          scope: 'find_job',
          child: _HiringDetails(interestId: id, inSheet: true),
        ),
      ),
    );

class _HiringDetails extends ConsumerStatefulWidget {
  const _HiringDetails({required this.interestId, required this.inSheet});
  final String interestId;
  final bool inSheet;

  @override
  ConsumerState<_HiringDetails> createState() => _HiringDetailsState();
}

class _HiringDetailsState extends ConsumerState<_HiringDetails> {
  Map<String, dynamic>? _data;
  String? _error;
  String? _deniedScope;
  bool _busy = false;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final data = await ref.read(matchingRepositoryProvider).applicationProgress(widget.interestId);
      if (mounted) setState(() { _data = data; _error = null; _deniedScope = null; });
    } catch (e) {
      if (!mounted) return;
      final body = e is DioException ? e.response?.data : null;
      setState(() {
        _error = eventError(e);
        if (body is Map && body['code'] == 'ACCESS_RESTRICTED') {
          _deniedScope = body['scope']?.toString();
        }
      });
    }
  }

  Future<void> _send(String action, Map<String, dynamic> input) async {
    if (_busy || _data == null) return;
    if (action == 'request-contact') {
      final application = _data!;
      final confirmed = await confirmJobContactRequest(
        context,
        candidateName: application['candidateName']?.toString(),
        stillAvailable: () => identical(application, _data) && _deniedScope == null &&
            ref.read(userAccessProvider).allows('hire_service'),
      );
      if (!mounted || !confirmed || _busy) return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(matchingRepositoryProvider).updateApplication(widget.interestId, action,
        {...input, 'revision': _data!['revision']});
      await _load();
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
      await _load();
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _confirm(String action, String title, String text) async {
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(title), content: SingleChildScrollView(child: Text(text)),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Go back')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm'))],
    ));
    if (confirmed == true && mounted) await _send(action, {});
  }

  Future<void> _form(String action) async {
    final result = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(
      builder: (_) => AccessGuard(
          scope: _data!['isEmployer'] == true ? 'hire_service' : 'find_job',
          child: _ApplicationForm(action: action, initial: Map<String, dynamic>.from(_data!['progress'] as Map)))));
    if (result != null && mounted) await _send(action, result);
  }

  Widget _button(String label, VoidCallback? action) => Padding(padding: const EdgeInsets.only(top: 12),
    child: GxButton(label: label, onTap: _busy ? null : action, filled: false));

  Future<void> _openChat() async {
    final chatId = _data?['jobChatId']?.toString();
    if (chatId == null || chatId.isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => JobChatScreen(jobChatId: chatId),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final scope = _deniedScope ?? (data == null ? null :
        data['isEmployer'] == true ? 'hire_service' : 'find_job');
    if (scope != null) {
      ref.listen(userAccessProvider.select((s) => s.allows(scope)), (_, allowed) {
        if (allowed) _load();
      });
      if (!ref.watch(userAccessProvider.select((s) => s.allows(scope)))) {
        return RestrictedAccessScreen(scope: scope);
      }
    }
    final p = data?['progress'] as Map? ?? {};
    final employer = data?['isEmployer'] == true;
    final summary = widget.inSheet && !employer;
    final response = '${data?['response'] ?? 'PENDING'}';
    final decision = '${data?['decision'] ?? 'PENDING'}';
    final pipeline = hiringPipelineLabel(
      response: response,
      decision: decision,
      progress: Map<String, dynamic>.from(p),
    ).replaceAll('_', ' ');
    final canChat = data?['canChat'] == true &&
        hiringCanChat(response: response, decision: decision);
    final contactUnlocked = canChat && data?['contactShared'] == true;
    final contactRequested = canChat && data?['contactRequested'] == true;
    // Older servers cannot confirm that a selected candidate is still
    // within the collection window.
    final canRequestContact = employer && canChat && !contactUnlocked &&
        !contactRequested && (data?['canRequestContact'] ??
            (decision == 'PENDING' || decision == 'SHORTLISTED')) == true;
    final stage = '${p['stage'] ?? decision}';
    final editable = decision == 'SHORTLISTED';
    final history = (p['history'] as List? ?? []).reversed;
    final phone = employer && contactUnlocked && data != null
        ? data['candidatePhone']
        : null;
    final contact = pendingJobContact(
      interestId: widget.interestId,
      chatId: data?['jobChatId']?.toString(),
      employer: data?['businessName']?.toString(),
      revision: (data?['revision'] as num?)?.toInt(),
      canChat: !employer && canChat && !_busy,
      requested: contactRequested,
      shared: contactUnlocked,
    );
    final body = data == null ? Center(child: _error == null ? const CircularProgressIndicator()
        : Column(mainAxisSize: MainAxisSize.min, children: [Text(_error!), TextButton(onPressed: _load, child: const Text('Try again'))]))
        : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(20), children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          Text('${data['jobType']}', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: context.gx.ink)),
          if ((data['description'] ?? '').toString().trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${data['description']}', style: TextStyle(height: 1.4, color: context.gx.ink.withValues(alpha: 0.8))),
          ],
          const SizedBox(height: 8),
          Text(employer ? '${data['candidateName'] ?? 'Candidate'}' : '${data['businessName'] ?? 'Employer'}'),
          Text('${data['location'] ?? ''}'),
          const SizedBox(height: 12),
          Text(summary ? CandidateApplicationStatus.fromCode(pipeline).label : pipeline,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            employer
                ? (phone != null ? 'Contact: $phone' : 'Candidate phone number hidden')
                : (p['contactShared'] == true ? 'You shared your number for this application.' : 'Your phone number is private.'),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: phone != null
                  ? GixbeeTheme.accentBlue
                  : context.gx.ink.withValues(alpha: 0.5),
            ),
          ),
          if (data['jobChatId'] != null) _button('Open in-app chat', _openChat),
          if (canRequestContact)
            _button('Request contact', () => _send('request-contact', {}))
          else if (employer && contactRequested && !contactUnlocked)
            _button('Contact requested', null),
          if (contact != null) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('The employer has requested your contact number.'),
            ),
            ShareJobContactButton(request: contact, onRefresh: _load),
            _button('Keep contact locked', () => _send('decline-contact', {})),
          ],
          if (!employer && data['canShareResume'] == true)
            _button('Share résumé', () => _confirm(
              'share-resume',
              'Share your résumé?',
              'This employer can download the résumé attached to this job profile, including any contact details in the file.',
            )),
          if (p['interviewAt'] != null) ...[
            const Divider(height: 32), const Text('Interview', style: TextStyle(fontWeight: FontWeight.w800)),
            Text(hiringInterviewTypeLabels[p['interviewType']?.toString() ?? 'IN_PERSON'] ?? 'Interview'),
            Text(eventDate(p['interviewAt'])), SelectableText('${p['interviewPlace'] ?? ''}'),
          ],
          if (p['offerTerms'] != null) ...[
            const Divider(height: 32), const Text('Offer', style: TextStyle(fontWeight: FontWeight.w800)),
            Text('${eventMoney(p['salary'])} per month'),
            Text('Joining: ${eventDate(p['joiningAt'])}'), SelectableText('${p['offerTerms']}'),
          ],
          if (stage == 'ACCEPTED' || stage == 'JOINED') ...[
            const SizedBox(height: 16),
            Text('Joining: employer ${p['employerJoinedAt'] == null ? 'pending' : 'confirmed'}, '
              'candidate ${p['candidateJoinedAt'] == null ? 'pending' : 'confirmed'}'),
          ],
          if (p['withdrawalReason'] != null) Text('Reason: ${p['withdrawalReason']}'),
          if (editable) ...[
            if (employer) ...[
              if (['SHORTLISTED', 'INTERVIEW_PROPOSED', 'INTERVIEW_ACCEPTED', 'INTERVIEW_DECLINED', 'INTERVIEW_COMPLETED', 'OFFER_DECLINED'].contains(stage))
                _button('Schedule / reschedule interview', () => _form('interview')),
              if (stage == 'INTERVIEW_ACCEPTED') _button('Mark interview completed', () => _confirm('complete-interview',
                'Interview completed?', 'Confirm the interview has taken place.')),
              if (['SHORTLISTED', 'INTERVIEW_COMPLETED', 'OFFER_DECLINED', 'OFFERED'].contains(stage))
                _button(stage == 'OFFERED' ? 'Update employment offer' : 'Send employment offer', () => _form('offer')),
            ] else ...[
              if (stage == 'INTERVIEW_PROPOSED') ...[
                _button('Accept interview', () => _confirm('accept-interview', 'Accept interview?',
                  '${eventDate(p['interviewAt'])}\n${p['interviewPlace']}')),
                _button('Decline interview', () => _confirm('decline-interview', 'Decline this interview time?',
                  'The employer can suggest another time.')),
              ],
              if (stage == 'OFFERED') ...[
                _button('Accept employment offer', () => _confirm('accept-offer', 'Accept this offer?',
                  'Monthly salary: ${eventMoney(p['salary'])}\nJoining: ${eventDate(p['joiningAt'])}\n\n${p['offerTerms']}')),
                _button('Decline employment offer', () => _confirm('decline-offer', 'Decline this offer?',
                  'The employer will see your response and may send a revised offer.')),
              ],
            ],
            if (stage == 'ACCEPTED' && p[employer ? 'employerJoinedAt' : 'candidateJoinedAt'] == null)
              _button(employer ? 'Confirm candidate joined' : 'Confirm I joined', () => _confirm('joined', 'Confirm joining?',
                'Confirm actual joining on or after the agreed start time. The hire is recorded once both parties acknowledge joining.')),
            _button(employer ? 'Close application / withdraw offer' : 'Withdraw application', () => _form('withdraw')),
          ],
          if (history.isNotEmpty) ...[
            const Divider(height: 32), const Text('Activity', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            for (final entry in history) ListTile(contentPadding: EdgeInsets.zero,
              title: Text('${entry['by']} · ${entry['action']}'.replaceAll('-', ' ')),
              subtitle: Text(eventDate(entry['at'])),
              onTap: () => showDialog<void>(context: context, builder: (context) => AlertDialog(
                title: const Text('Saved update'), content: SingleChildScrollView(child: SelectableText(
                  (entry['details'] as Map? ?? {}).entries.map((e) => '${e.key}: ${e.value}').join('\n\n'))),
                actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))]))),
          ],
        ]));
    final refresh = IconButton(
      onPressed: _busy ? null : _load,
      icon: const Icon(Icons.refresh),
    );
    if (widget.inSheet) {
      return SafeArea(child: Column(children: [
        Row(children: [
          const BackButton(),
          Expanded(child: Text('Application details',
              style: Theme.of(context).textTheme.titleMedium)),
          refresh,
        ]),
        Expanded(child: body),
      ]));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Application progress'), actions: [refresh]),
      body: body,
    );
  }
}

class _ApplicationForm extends StatefulWidget {
  const _ApplicationForm({required this.action, required this.initial});
  final String action;
  final Map<String, dynamic> initial;
  @override
  State<_ApplicationForm> createState() => _ApplicationFormState();
}

class _ApplicationFormState extends State<_ApplicationForm> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController _text;
  late final TextEditingController _salary;
  DateTime _date = DateTime.now().add(const Duration(days: 2));
  String _interviewType = 'IN_PERSON';
  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: '${widget.initial[widget.action == 'offer' ? 'offerTerms' : widget.action == 'interview' ? 'interviewPlace' : 'unused'] ?? ''}');
    _salary = TextEditingController(text: '${widget.initial['salary'] ?? ''}');
    final existing = widget.initial['interviewType']?.toString();
    if (hiringInterviewTypeLabels.containsKey(existing)) {
      _interviewType = existing!;
    }
  }
  @override
  void dispose() { _text.dispose(); _salary.dispose(); super.dispose(); }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final date = await showGxCalendar(context, title: 'Date', initialDate: _date,
      firstDate: DateTime(now.year, now.month, now.day), lastDate: now.add(const Duration(days: 730)));
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_date));
    if (time != null && mounted) setState(() => _date = DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.action == 'offer';
    final withdraw = widget.action == 'withdraw';
    final interview = widget.action == 'interview';
    return Scaffold(appBar: AppBar(title: Text(withdraw ? 'Close application' : offer ? 'Employment offer' : 'Schedule interview')),
      body: Form(key: _key, child: ListView(padding: const EdgeInsets.all(20), children: [
        if (!withdraw) ...[
          ListTile(contentPadding: EdgeInsets.zero, title: Text(offer ? 'Joining date and time' : 'Interview date and time'),
            subtitle: Text(eventDate(_date.toIso8601String())), trailing: const Icon(Icons.calendar_month), onTap: _pickDate),
          const Text('Times are shown in your device timezone.'), const SizedBox(height: 20),
        ],
        if (interview) ...[
          Text('Interview type', style: TextStyle(fontWeight: FontWeight.w800, color: context.gx.ink)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in hiringInterviewTypeLabels.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _interviewType == entry.key,
                  onSelected: (_) => setState(() => _interviewType = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],
        if (offer) ...[
          GxTextField(controller: _salary, label: 'Monthly salary (₹)', keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) { final n = double.tryParse(v ?? ''); return n == null || !n.isFinite || n <= 0 || n > 99999999 ? 'Enter a positive monthly salary' : null; }),
          const SizedBox(height: 20),
        ],
        GxTextField(controller: _text, label: withdraw ? 'Reason' : offer ? 'Role, workplace, hours and offer terms' : 'Meeting address / video link and instructions',
          maxLines: 6, maxLength: offer ? 5000 : 2000, validator: (v) => v == null || v.trim().isEmpty ? 'Enter the details' : null),
        const SizedBox(height: 24),
        GxButton(label: withdraw ? 'Close application' : 'Send for candidate response', onTap: () {
          if (!_key.currentState!.validate()) return;
          if (!withdraw && !_date.isAfter(DateTime.now())) { showGxSnack(context, 'Choose a future time'); return; }
          Navigator.pop(context, <String, dynamic>{
            if (withdraw) 'reason': _text.text.trim()
            else if (offer) ...{'salary': double.parse(_salary.text), 'joiningAt': _date.toUtc().toIso8601String(), 'offerTerms': _text.text.trim()}
            else ...{
              'interviewAt': _date.toUtc().toIso8601String(),
              'interviewPlace': _text.text.trim(),
              'interviewType': _interviewType,
            },
          });
        }),
      ])),
    );
  }
}
