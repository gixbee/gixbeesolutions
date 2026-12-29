import '../../shared/widgets/module_route.dart';
import '../../shared/widgets/business_workspace.dart';
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../core/config/app_config.dart';
import '../../repositories/auth_repository.dart';
import '../../providers/hiring_catalogue_provider.dart';
import '../../repositories/matching_repository.dart';
import '../../services/journey_tracker.dart';
import '../jobs/course_status_field.dart';
import '../jobs/driving_preferences.dart';
import '../jobs/hiring_catalog.dart';
import '../jobs/hiring_master_picker.dart';
import '../jobs/hiring_position_heading.dart';
import '../jobs/qualification_marks.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/hiring_coin_icon.dart';
import '../../theme.dart';
import 'hiring_employment_cards.dart';
import 'hiring_language_picker.dart';
import 'hiring_location_pay.dart';
import 'hiring_requests_screen.dart';
import 'hiring_sector_grid.dart';
import 'hiring_wizard_chips.dart';

/// Employer Smart Hiring wizard: estimate → pay → match.
///
/// Steps mirror the prototype — same POST body to `/hiring/match/requests`.
class HireEmployeeScreen extends ConsumerStatefulWidget {
  const HireEmployeeScreen({super.key, this.businessId});
  final String? businessId;

  @override
  ConsumerState<HireEmployeeScreen> createState() => _HireEmployeeScreenState();
}

class _HireEmployeeScreenState extends ConsumerState<HireEmployeeScreen> {
  static const _stepLabels = [
    'Type & sector',
    'Position',
    'Requirements',
    'Location & pay',
    'Review'
  ];

  int _step = 0;
  bool _sectionViewed = false;
  bool _qualificationStarted = false;
  bool _salaryEntered = false;

  void _track(String event, {String? selection, bool failed = false}) {
    ref
        .read(journeyTrackerProvider)
        .track('hire_service', event, selection: selection, failed: failed);
  }

  void _startQualification() {
    if (_qualificationStarted) return;
    _qualificationStarted = true;
    _track('qualification_started');
  }

  void _recordSalary() {
    if (_salaryEntered || _salaryIssue() != null) return;
    _salaryEntered = true;
    _track('salary_entered');
  }

  void _showStep(int step) {
    final previous = _step;
    setState(() {
      _step = step;
      if (step < 3) _clearEstimate();
    });
    // Recheck after editing requirements or returning from the review.
    // A pending Step 4 query can finish on the review page.
    if (step == 3 || (step == 4 && previous > step)) _scheduleEstimate();
    const views = [
      'section_viewed',
      'position_viewed',
      'qualification_viewed',
      'salary_location_viewed',
    ];
    if (step < views.length) _track(views[step]);
  }

  String? _employmentType; // FT | PT | INTERN | CONTRACT
  String? _sectorId;
  String? _positionId;
  String? _positionLabel;
  String? _qualificationId;
  String? _qualificationCourseStatus;
  String _salaryPeriod = 'MONTHLY';
  Set<String> _workModes = {'ONSITE'};
  bool _workModeApplicable = true;
  String _typeLabel = 'Type';
  static const _visibleTypeCount = 6;
  List<Map<String, dynamic>> _specializationChoices = [];
  List<Map<String, dynamic>> _skillChoices = [];
  bool _skillSheetShowAll = false;
  String? _locationId;
  String? _locationLabel;
  bool get _needsLocation =>
      needsWorkLocation(_workModes, applicable: _workModeApplicable);
  bool get _modesReady => !_workModeApplicable || _workModes.isNotEmpty;
  bool get _workplaceReady =>
      _modesReady && (!_needsLocation || _locationId != null);
  String get _advertisedLocation => _needsLocation
      ? [
          if (_locationLabel?.isNotEmpty == true) _locationLabel!,
          if (_locationCtrl.text.trim().isNotEmpty) _locationCtrl.text.trim(),
        ].join(' · ')
      : 'Remote';
  final _specializationIds = <String>{};
  bool _drivingPreferencesEnabled = false;
  Set<String> _drivingPreferences = {};
  final List<String> _skillIds = [];
  final _minimumMarksCtrl = TextEditingController();
  final _locationCtrl = TextEditingController();
  final _salaryMinCtrl = TextEditingController(text: '25000');
  final _salaryCtrl = TextEditingController();
  final _expCtrl = TextEditingController(text: '0');
  final _descriptionCtrl = TextEditingController();
  final Set<String> _skills = {};
  int _vacancies = 1;
  bool _salaryNegotiable = false;
  String? _joiningDate;
  final List<String> _languageIds = ['en', 'ml'];
  int _experienceYears = 0;
  int _positionDetailGen = 0;
  bool _positionLoading = false;
  bool _positionLoadFailed = false;
  int _estimateGen = 0;

  int? _estimated;
  final _packages = <int, int>{};
  int? _candidatePackage;
  bool _packageTermsAccepted = false;
  ({int fee, int credit, int due})? _paymentQuote;
  Map<String, dynamic>? _pendingOrder;
  String? _pendingDraft;
  bool _loadingPackages = false;
  bool _packageLoadFailed = false;
  int? get _fee => _packages[_candidatePackage];
  bool _paidInternship = true;
  bool get _unpaidInternship => _isIntern && !_paidInternship;
  Set<String> _workSchedules = {defaultWorkSchedule};
  final _preferredGenders = {'MALE', 'FEMALE'};
  RangeValues _ageRange = const RangeValues(30, 50);
  bool _accommodation = false;
  bool _food = false;

  Map<String, Object?> get _hiringTerms => {
        if (_isIntern) 'internshipPay': _paidInternship ? 'PAID' : 'UNPAID',
        if (_joiningDate != null) 'joiningDate': _joiningDate,
        'workSchedule': _workSchedules.first,
        'workSchedules': _workSchedules.toList(),
        'genders': _preferredGenders.toList(),
        'minimumAge': _ageRange.start.round(),
        'maximumAge': _ageRange.end.round(),
        'accommodation': _accommodation,
        'food': _food,
      };

  Future<void> _loadPackages() async {
    if (_loadingPackages) return;
    setState(() {
      _loadingPackages = true;
      _packageLoadFailed = false;
    });
    try {
      final pricing = await ref.read(matchingRepositoryProvider).pricing();
      if (!mounted) return;
      final rows =
          (pricing['candidatePackages'] as List?)?.whereType<Map>() ?? [];
      setState(() {
        _packages.clear();
        for (final row in rows) {
          final count = row['candidates'];
          final fee = row['fee'];
          if (count is int && count > 0 && fee is int && fee > 0) {
            _packages[count] = fee;
          }
        }
        if (!_packages.containsKey(_candidatePackage)) {
          _candidatePackage = _packages.keys.firstOrNull;
        }
        _packageLoadFailed = _packages.isEmpty;
      });
    } catch (_) {
      if (mounted) setState(() => _packageLoadFailed = true);
    } finally {
      if (mounted) setState(() => _loadingPackages = false);
    }
  }

  int _creditBalance = 0;
  int _creditGeneration = 0;
  bool _estimating = false;
  String? _estimateError;
  bool _submitting = false;
  Timer? _debounce;
  Razorpay? _razorpay;

  @override
  void initState() {
    super.initState();
    _track('entered');
    _loadCredit();
    ref.listenManual(hiringCatalogueSnapshotProvider, (previous, next) {
      final data = next.asData?.value;
      if (!_sectionViewed && (data != null || next.hasError)) {
        _sectionViewed = data != null;
        _track('section_viewed', failed: !_sectionViewed);
      }
      if (data == null ||
          identical(previous?.value, data) ||
          _sectorId == null ||
          _submitting ||
          _step == 6) {
        return;
      }
      if (!activeHiringRows(data['sectors']).any((s) => s['id'] == _sectorId)) {
        setState(() {
          _sectorId = null;
          _clearPosition();
          _step = 0;
        });
        showGxSnack(context,
            'This sector is no longer available. Choose another sector.',
            type: GxSnackType.error);
      } else if (_positionId != null) {
        _loadPositionDetails(_positionId!);
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _razorpay?.clear();
    _locationCtrl.dispose();
    _salaryCtrl.dispose();
    _salaryMinCtrl.dispose();
    _expCtrl.dispose();
    _descriptionCtrl.dispose();
    _minimumMarksCtrl.dispose();
    super.dispose();
  }

  String get _resolvedJobType => _positionLabel?.trim() ?? '';

  bool get _isIntern => _employmentType == 'INTERN';
  bool get _isPursuing =>
      _isIntern && usesLatestYearMarks(_qualificationCourseStatus);
  int? get _minimumMarks => parseQualificationMarks(_minimumMarksCtrl.text);
  bool get _requirementsReady =>
      (!_drivingPreferencesEnabled || _drivingPreferences.isNotEmpty) &&
      _qualificationId != null &&
      _minimumMarks != null &&
      (!_isIntern || _qualificationCourseStatus != null);

  void _chooseEmployment(String code) {
    if (_employmentType == code) return;
    setState(() {
      final wasIntern = _isIntern;
      _employmentType = code;
      if (_isIntern && _experienceYears > 1) {
        _experienceYears = 0;
        _expCtrl.text = '0';
      }
      if (wasIntern != _isIntern) {
        _qualificationCourseStatus = null;
        _minimumMarksCtrl.clear();
        _salaryMinCtrl.text = _isIntern ? '' : '25000';
        _salaryCtrl.clear();
        _paidInternship = true;
      }
    });
  }

  Future<void> _loadCredit() async {
    final generation = ++_creditGeneration;
    try {
      final c =
          await ref.read(matchingRepositoryProvider).hiringCreditBalance();
      if (!mounted || generation != _creditGeneration) return;
      final available = c['availableHiringCoins'] ?? c['balance'];
      setState(() => _creditBalance = num.tryParse('$available')?.toInt() ?? 0);
    } catch (_) {}
  }

  void _clearEstimate() {
    _debounce?.cancel();
    _estimateGen++;
    _estimated = null;
    _estimateError = null;
    _estimating = false;
  }

  void _scheduleEstimate() {
    final pay = _salaryRange;
    setState(() {
      _clearEstimate();
      _estimating = (_step == 3 || _step == 4) &&
          !_positionLoading &&
          !_positionLoadFailed &&
          _resolvedJobType.isNotEmpty &&
          _workSchedules.isNotEmpty &&
          _workplaceReady &&
          _requirementsReady &&
          pay != null;
    });
    if (!_estimating || pay == null) return;
    final generation = _estimateGen;
    _debounce = Timer(
        const Duration(milliseconds: 400), () => _estimate(generation, pay));
  }

  Future<void> _estimate(int gen, ({num min, num max}) pay) async {
    try {
      final repo = ref.read(matchingRepositoryProvider);
      final est = await repo.estimate(
        jobType: _resolvedJobType,
        salary: pay.max,
        salaryMin: pay.min,
        salaryMax: pay.max,
        salaryNegotiable: !_unpaidInternship && _salaryNegotiable,
        employmentType: _employmentType,
        location: _advertisedLocation,
        experienceMin: int.tryParse(_expCtrl.text.trim()) ?? 0,
        skills: _skills.toList(),
        sectorId: _sectorId,
        positionId: _positionId,
        specializationIds: _specializationIds.toList(),
        drivingPreferences: _drivingPreferences.toList(),
        skillIds: _skillIds,
        qualificationId: _qualificationId,
        qualificationRequired: true,
        minimumMarksBps: _minimumMarks,
        qualificationCourseStatus: _qualificationCourseStatus,
        salaryPeriod: _isIntern ? 'MONTHLY' : _salaryPeriod,
        hiringTerms: _hiringTerms,
        locationId: _needsLocation ? _locationId : null,
        workMode: _workModeApplicable ? _workModes.first : null,
        workModes: _workModeApplicable ? _workModes.toList() : const [],
        languageIds: _languageIds,
      );
      if (!mounted || gen != _estimateGen) return;
      final count = est['estimated'];
      if (count is! int || count < 0) {
        throw const FormatException('Invalid candidate count');
      }
      setState(() {
        _estimated = count;
        _estimating = false;
      });
    } catch (_) {
      if (!mounted || gen != _estimateGen) return;
      setState(() {
        _estimating = false;
        _estimateError = 'Unable to estimate candidates';
        _estimated = null;
      });
    }
  }

  String? _salaryIssue() {
    if (_unpaidInternship) return null;
    bool valid(num? value) =>
        value != null &&
        value.isFinite &&
        value >= (_isIntern ? 1 : 0.01) &&
        value <= 99999999;
    final min = num.tryParse(_salaryMinCtrl.text.trim());
    if (!valid(min)) return 'Enter a valid minimum salary';
    final maxText = _salaryCtrl.text.trim();
    if (maxText.isEmpty) return null;
    final max = num.tryParse(maxText);
    if (!valid(max)) return 'Enter a valid maximum salary';
    if (max! < min!) return 'Maximum salary cannot be below the minimum';
    return null;
  }

  ({num min, num max})? get _salaryRange {
    if (_unpaidInternship) return (min: 0, max: 0);
    if (_salaryIssue() != null) return null;
    final min = num.parse(_salaryMinCtrl.text.trim());
    return (min: min, max: num.tryParse(_salaryCtrl.text.trim()) ?? min);
  }

  Map<String, dynamic> _draft() {
    final pay = _salaryRange!;
    return {
      'jobType': _resolvedJobType,
      if (widget.businessId != null) 'businessId': widget.businessId,
      'skills': _skills.toList(),
      'location': _advertisedLocation,
      if (_workModeApplicable) ...{
        'workMode': _workModes.first,
        'workModes': _workModes.toList(),
      },
      'salaryOffered': pay.max,
      'salaryMin': pay.min,
      'salaryMax': pay.max,
      'salaryNegotiable': !_unpaidInternship && _salaryNegotiable,
      if (_employmentType != null) 'employmentType': _employmentType,
      'experienceMinYears': int.tryParse(_expCtrl.text.trim()) ?? 0,
      'vacancies': _vacancies,
      'salaryPeriod': _isIntern ? 'MONTHLY' : _salaryPeriod,
      'hiringTerms': _hiringTerms,
      'candidatePackage': _candidatePackage,
      'expectedPackageFee': _fee,
      'packageTermsAccepted': _packageTermsAccepted,
      if (_sectorId != null) 'sectorId': _sectorId,
      if (_positionId != null) 'positionId': _positionId,
      if (_specializationIds.isNotEmpty)
        'specializationIds': _specializationIds.toList(),
      if (_drivingPreferencesEnabled)
        'drivingPreferences': _drivingPreferences.toList(),
      if (_skillIds.isNotEmpty) 'skillIds': _skillIds,
      if (_qualificationId != null) 'qualificationId': _qualificationId,
      'qualificationRequired': true,
      'minimumMarksBps': _minimumMarks,
      if (_isIntern) 'qualificationCourseStatus': _qualificationCourseStatus,
      if (_needsLocation && _locationId != null) 'locationId': _locationId,
      if (_needsLocation && _locationCtrl.text.trim().isNotEmpty)
        'addressText': _locationCtrl.text.trim(),
      if (_descriptionCtrl.text.trim().isNotEmpty)
        'description': _descriptionCtrl.text.trim(),
      if (_languageIds.isNotEmpty) 'languageIds': _languageIds,
    };
  }

  Future<void> _submit() async {
    if (_submitting || _fee == null || !_packageTermsAccepted) return;
    if (!_requirementsReady) {
      setState(() => _step = 2);
      return;
    }
    if (!_workplaceReady || _workSchedules.isEmpty) {
      setState(() => _step = 3);
      return;
    }
    if (_resolvedJobType.isEmpty) {
      showGxSnack(context, 'Job Type is required', type: GxSnackType.error);
      return;
    }
    final salaryIssue = _salaryIssue();
    if (salaryIssue != null) {
      showGxSnack(context, salaryIssue, type: GxSnackType.error);
      return;
    }
    setState(() => _submitting = true);
    final repo = ref.read(matchingRepositoryProvider);
    try {
      final draft = _draft();
      final draftKey = jsonEncode(draft);
      final pending = _pendingOrder;
      if (pending != null && _pendingDraft == draftKey) {
        final orderId = pending['orderId'] as String;
        final payment = await repo.paymentStatusDetails(orderId);
        if (!mounted) return;
        switch (payment['status']) {
          case 'CREDITED':
            final requestId = payment['hiringRequestId'] as String?;
            if (requestId != null) {
              _showMatchingStarted(requestId);
            } else {
              _openHiringRequests();
            }
            return;
          case 'CREATED':
            final quote = _quoteForOrder(pending);
            if (_step == 6 && _paymentQuote == quote) {
              _openCheckout(pending);
            } else {
              setState(() {
                _paymentQuote = quote;
                _step = 6;
                _submitting = false;
              });
            }
            return;
          case 'EXPIRED':
          case 'REFUNDED':
            _pendingOrder = null;
            _pendingDraft = null;
            setState(() {
              _paymentQuote = null;
              _step = 5;
            });
            break;
          default:
            _openHiringRequests();
            return;
        }
      }
      final result = await repo.createRequest(draft);
      if (!mounted) return;
      if (result['needsPayment'] == true) {
        final quote = (
          fee: (result['fee'] as num).toInt(),
          credit: (result['creditApplied'] as num).toInt(),
          due: (result['amountDue'] as num).toInt(),
        );
        if (_step == 6 && _paymentQuote == quote) {
          await _payAndCreate(draft);
        } else {
          setState(() {
            _paymentQuote = quote;
            _step = 6;
            _submitting = false;
          });
        }
        return;
      }
      final request = result['request'];
      final requestId = request is Map ? request['id']?.toString() : null;
      if (requestId == null || requestId.isEmpty) {
        throw StateError('The hiring request reference is missing.');
      }
      _showMatchingStarted(requestId);
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data['message']?.toString() ?? e.message)
          : e.message;
      if (!mounted) return;
      _track('request_submitted', failed: true);
      if (await _refreshChangedPrice(msg) || !mounted) return;
      showGxSnack(context, _friendlyPayMessage(msg), type: GxSnackType.error);
      setState(() => _submitting = false);
    } catch (e) {
      if (!mounted) return;
      _track('request_submitted', failed: true);
      showGxSnack(context, '$e', type: GxSnackType.error);
      setState(() => _submitting = false);
    }
  }

  String _friendlyPayMessage(String? msg) {
    final m = (msg ?? '').toLowerCase();
    if (m.contains('not configured') ||
        m.contains('not available') ||
        m.contains('needsapikey') ||
        m.contains('gateway')) {
      return 'Payment gateway is not configured yet — matching itself is fine once Razorpay keys are set on the server.';
    }
    if (m.contains('verif')) {
      return msg ??
          'Your hiring business must be verified by admin before Hire Employee.';
    }
    return msg ?? 'Could not start hiring';
  }

  Future<bool> _refreshChangedPrice(String? message) async {
    if (message?.contains('HIRING_PACKAGE_PRICE_CHANGED') != true) return false;
    setState(() {
      _paymentQuote = null;
      _packageTermsAccepted = false;
      _step = 5;
      _submitting = false;
    });
    await _loadPackages();
    if (mounted) {
      showGxSnack(context,
          'The package price changed. Review the updated price before continuing.');
    }
    return true;
  }

  Future<void> _payAndCreate(Map<String, dynamic> draft) async {
    try {
      final order = await ref
          .read(matchingRepositoryProvider)
          .createHiringMatchOrder(draft);
      if (!mounted) return;
      if (order['needsApiKey'] == true) {
        _track('request_submitted', failed: true);
        showGxSnack(
          context,
          'Payment gateway is not configured yet — matching itself is fine once Razorpay keys are set on the server.',
          type: GxSnackType.error,
        );
        setState(() => _submitting = false);
        return;
      }
      _pendingOrder = order;
      _pendingDraft = jsonEncode(draft);
      final quote = _quoteForOrder(order);
      if (_paymentQuote == quote) {
        _openCheckout(order);
      } else {
        setState(() {
          _paymentQuote = quote;
          _submitting = false;
        });
      }
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data['message']?.toString() ?? e.message)
          : e.message;
      if (!mounted) return;
      _track('request_submitted', failed: true);
      if (await _refreshChangedPrice(msg) || !mounted) return;
      showGxSnack(context, _friendlyPayMessage(msg), type: GxSnackType.error);
      setState(() => _submitting = false);
    }
  }

  ({int fee, int credit, int due}) _quoteForOrder(Map<String, dynamic> order) =>
      (
        fee: (order['fee'] as num).toInt(),
        credit: (order['creditApplied'] as num).toInt(),
        due: (order['amount'] as num).toInt() ~/ 100,
      );

  void _openCheckout(Map<String, dynamic> order) {
    final user = ref.read(currentUserProvider).value;
    _razorpay ??= Razorpay()
      ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _onPaid)
      ..on(Razorpay.EVENT_PAYMENT_ERROR, _onPayFail)
      ..on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {});
    _razorpay!.open({
      'key': order['keyId'] ?? AppConfig.razorpayKey,
      'amount': order['amount'],
      'order_id': order['orderId'],
      'currency': order['currency'] ?? 'INR',
      'name': AppConfig.appName,
      'description': 'Smart Hiring match fee',
      'timeout': AppConfig.paymentTimeoutSeconds,
      'prefill': {'contact': user?.phone ?? '', 'email': user?.email ?? ''},
    });
  }

  Future<void> _onPaid(PaymentSuccessResponse payment) async {
    if (!mounted) return;
    try {
      if (payment.orderId == null || payment.paymentId == null) {
        throw StateError('Missing payment reference');
      }
      final result = await ref
          .read(matchingRepositoryProvider)
          .verifyPaymentDetails(payment.orderId!, payment.paymentId!);
      final status = result['status'];
      final requestId = result['hiringRequestId']?.toString();
      if (mounted &&
          status == 'CREDITED' &&
          requestId != null &&
          requestId.isNotEmpty) {
        _showMatchingStarted(requestId);
        return;
      }
      if (mounted) {
        if (const {'REFUND_REQUIRED', 'REFUND_PENDING', 'REFUNDED'}
            .contains(status)) {
          _track('request_submitted', failed: true);
        }
        showGxSnack(
            context,
            switch (status) {
              'CREDITED' => 'Payment confirmed — matching started',
              'REFUND_REQUIRED' ||
              'REFUND_PENDING' =>
                'This checkout expired. Your refund is being processed.',
              'REFUNDED' =>
                'This checkout expired and your payment was refunded.',
              _ => 'Payment confirmation is pending.',
            },
            type:
                status == 'CREDITED' ? GxSnackType.success : GxSnackType.info);
      }
    } catch (_) {
      if (mounted) {
        _track('request_submitted', failed: true);
        showGxSnack(context,
            'Payment confirmation is pending. Open Pending payments to check it.');
      }
    }
    if (mounted) _openHiringRequests();
  }

  void _openHiringRequests() {
    Navigator.pushReplacement(
      context,
      ModuleRoute<void>.hireService(
        builder: (_) => HiringRequestsScreen(businessId: widget.businessId),
      ),
    );
  }

  void _showMatchingStarted(String requestId) {
    // A quote or checkout alone has not created a hiring request. Actual
    // search completion is recorded by the asynchronous matching engine.
    _track('request_submitted', selection: requestId);
    _track('search_started', selection: requestId);
    Navigator.pushReplacement(
      context,
      ModuleRoute<void>.hireService(
        builder: (_) => _HiringStartedScreen(
          requestId: requestId,
          businessId: widget.businessId,
          jobType: _resolvedJobType,
          candidateCount: _candidatePackage!,
        ),
      ),
    );
  }

  void _onPayFail(PaymentFailureResponse r) {
    if (!mounted) return;
    if (r.code != Razorpay.PAYMENT_CANCELLED) {
      _track('request_submitted', failed: true);
    }
    setState(() => _submitting = false);
    showGxSnack(context, 'Payment failed: ${r.message ?? 'try again'}',
        type: GxSnackType.error);
  }

  bool get _canContinue {
    if (_positionLoading) return false;
    switch (_step) {
      case 0:
        return _employmentType != null && _sectorId != null;
      case 1:
        return _positionId != null && !_positionLoadFailed;
      case 2:
        return _languageIds.isNotEmpty && _requirementsReady;
      case 3:
        if (!_workplaceReady ||
            _workSchedules.isEmpty ||
            _salaryIssue() != null ||
            _preferredGenders.isEmpty) {
          return false;
        }
        return true;
      case 4:
        return true;
      case 5:
        return _fee != null &&
            _packageTermsAccepted &&
            !_loadingPackages &&
            !_packageLoadFailed;
      case 6:
        return _paymentQuote != null && _packageTermsAccepted;
      default:
        return false;
    }
  }

  void _onContinue() {
    if (_step < 5) {
      if (_step == 2) {
        _track('qualification_submitted', selection: _skillIds.firstOrNull);
      }
      // Continuing also confirms an unchanged or unpaid salary.
      if (_step == 3) _recordSalary();
      _showStep(_step + 1);
      if (_step == 5) {
        if (_packages.isEmpty) _loadPackages();
        _loadCredit();
      }
      return;
    }
    _submit();
  }

  void _onBack() {
    if (_submitting) return;
    if (_step == 0) {
      Navigator.pop(context);
    } else {
      _showStep(_step - 1);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final catalog =
        ref.watch(hiringCatalogProvider).value ?? HiringCatalog.fallback;
    final creditApplied = (_fee != null) ? (_creditBalance.clamp(0, _fee!)) : 0;
    final due = (_fee != null) ? (_fee! - creditApplied).clamp(0, _fee!) : null;
    final step = switch (_step) {
      0 => _stepSector(),
      1 => _stepPosition(),
      2 => _hj2Details(),
      3 => _hj3Compensation(due, creditApplied),
      4 => _hj4Preview(due, creditApplied, catalog),
      5 => _packageStep(due, creditApplied),
      _ => _securePaymentStep(),
    };
    final footer = _footer(context, due);

    return PopScope<void>(
      canPop: _step == 0 && !_submitting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) _onBack();
      },
      child: Scaffold(
        backgroundColor: context.gx.bg,
        body: SafeArea(
          child: LayoutBuilder(builder: (context, constraints) {
            // Keep the focused field reachable when the keyboard leaves little room.
            final scrollFooter = constraints.maxHeight < 420;
            return Column(
              children: [
                _header(context),
                _progress(context),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            20,
                            8,
                            20,
                            _step >= 2 && !scrollFooter ? 96 : 20,
                          ),
                          child: step,
                        ),
                        if (scrollFooter) footer,
                      ],
                    ),
                  ),
                ),
                if (!scrollFooter) footer,
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    Future<void> showRequests() async {
      await Navigator.push(
        context,
        ModuleRoute.hireService(
          builder: (_) => HiringRequestsScreen(businessId: widget.businessId),
        ),
      );
      if (mounted) await _loadCredit();
    }

    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth <
          360 * MediaQuery.textScalerOf(context).scale(17) / 17;
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 12, 4),
        child: Row(
          children: [
            Semantics(
              label: 'Go back',
              button: true,
              child: IconButton(
                icon: Icon(Icons.arrow_back, color: context.gx.ink),
                onPressed: _onBack,
              ),
            ),
            Expanded(
              child: Text(
                'Hire Employee',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                  color: context.gx.ink,
                ),
              ),
            ),
            if (compact)
              IconButton(
                tooltip: 'My requests',
                onPressed: showRequests,
                icon: const Icon(Icons.assignment_outlined),
              )
            else
              TextButton(
                onPressed: showRequests,
                child: const Text('My requests'),
              ),
          ],
        ),
      );
    });
  }

  Widget _progress(BuildContext context) {
    final position = _resolvedJobType;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (position.isNotEmpty) ...[
            HiringPositionHeading('Selected Position: $position', pinned: true),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              for (var i = 0; i < 5; i++) ...[
                Expanded(
                  child: Semantics(
                    label: 'Step ${i + 1}: ${_stepLabels[i]}',
                    selected: i == _step,
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color:
                            i <= _step ? context.gx.accent : context.gx.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                if (i < 4) const SizedBox(width: 6),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _step < 5
                ? 'Step ${_step + 1} of 5 · ${_stepLabels[_step]}'
                : _step == 5
                    ? 'PACKAGE'
                    : 'PAYMENT',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
              color: context.gxMutedInk,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title, String sub) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w900,
            color: context.gx.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          sub,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: context.gxMutedInk,
          ),
        ),
        const SizedBox(height: 18),
      ],
    );
  }

  // ── hj1: employment type + category catalog ─────────────────────────────
  Widget _stepSector() {
    final catalogue = ref.watch(hiringCatalogueSnapshotProvider);
    return catalogue.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => TextButton(
        onPressed: () => ref.invalidate(hiringCatalogueSnapshotProvider),
        child: const Text('Unable to load sectors. Retry'),
      ),
      data: (data) {
        final sectors = activeHiringRows(data['sectors']);
        final types = ((data['employmentTypes'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(
              'What type of help do you need?',
              'Choose how you want to hire.',
            ),
            HiringEmploymentCards(
              types: types,
              selectedCode: _employmentType,
              onSelect: _chooseEmployment,
              showMinimumHours: true,
            ),
            const SizedBox(height: 28),
            _sectionTitle(
              'Select a sector',
              'Choose the type of work you need help with.',
            ),
            if (sectors.isEmpty)
              Text(
                'No sectors yet. Import the hiring catalogue from admin.',
                style: TextStyle(color: context.gxMutedInk),
              )
            else
              HiringSectorGrid(
                sectors: sectors,
                selectedId: _sectorId,
                onSelect: (sector) {
                  if (_sectorId == sector['id']) return;
                  _track('section_selected', selection: '${sector['id']}');
                  setState(() {
                    _sectorId = '${sector['id']}';
                    _clearPosition();
                  });
                },
              ),
          ],
        );
      },
    );
  }

  void _clearPosition() {
    _positionId = _positionLabel = null;
    _positionDetailGen++;
    _clearEstimate();
    _positionLoading = _positionLoadFailed = _skillSheetShowAll = false;
    _specializationIds.clear();
    _drivingPreferencesEnabled = false;
    _drivingPreferences = {};
    _skillIds.clear();
    _skills.clear();
    _specializationChoices = [];
    _skillChoices = [];
  }

  void _positionUnavailable() {
    setState(() {
      _clearPosition();
      if (_step > 1) _step = 1;
    });
    showGxSnack(context,
        'This position is no longer available in this sector. Choose another position.',
        type: GxSnackType.error);
  }

  Future<void> _loadPositionDetails(String id) async {
    final generation = ++_positionDetailGen;
    setState(() {
      _clearEstimate();
      _positionLoading = true;
      _positionLoadFailed = false;
    });
    try {
      final detail =
          await ref.read(matchingRepositoryProvider).hiringPosition(id);
      if (!mounted || _positionId != id || generation != _positionDetailGen) {
        return;
      }
      if (!positionAvailableIn(detail, _sectorId)) {
        _positionUnavailable();
        return;
      }
      final specializations = activeHiringRows(detail['specializations']);
      final skills = activeHiringRows(detail['skills']);
      final selected = _skillIds.length + _specializationIds.length;
      final wasApplicable = _workModeApplicable;
      setState(() {
        _positionLabel = detail['label'] as String? ?? _positionLabel;
        _typeLabel = '${detail['typeLabel'] ?? 'Type'}';
        _workModeApplicable = workModeApplicable(detail);
        _drivingPreferencesEnabled =
            detail['drivingPreferencesEnabled'] == true;
        if (!_drivingPreferencesEnabled) _drivingPreferences = {};
        _specializationChoices = specializations;
        _skillChoices = skills;
        _specializationIds.retainAll(specializations.map((s) => s['id']));
        _skillIds.retainWhere(skills.map((s) => s['id']).toSet().contains);
        _skills
          ..clear()
          ..addAll(_skillIds.map(_skillLabel));
        if (_step > 2 &&
            (selected != _skillIds.length + _specializationIds.length ||
                !_requirementsReady)) {
          _step = 2;
        } else if (_step > 3 && wasApplicable != _workModeApplicable) {
          _step = 3;
          _paymentQuote = null;
        }
        _positionLoading = false;
      });
      _scheduleEstimate();
      if (selected != _skillIds.length + _specializationIds.length) {
        showGxSnack(context,
            'Some selections are no longer available. Review the job requirements.',
            type: GxSnackType.error);
      }
    } catch (error) {
      if (!mounted || _positionId != id || generation != _positionDetailGen) {
        return;
      }
      _track('position_selected', selection: id, failed: true);
      if (error is DioException && error.response?.statusCode == 404) {
        _positionUnavailable();
        return;
      }
      setState(() {
        if (_step > 1) _step = 1;
        _positionLoading = false;
        _positionLoadFailed = true;
      });
    }
  }

  Widget _stepPosition() {
    final version =
        ref.watch(hiringCatalogueSnapshotProvider).value?['cacheVersion'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Choose a position',
            'Select the role you want to fill in this sector.'),
        HiringPositionSearch(
          key: ValueKey((_sectorId, version)),
          sectorId: _sectorId,
          selectedId: _positionId,
          selectedLabel: _positionLabel,
          onPick: (pick) async {
            if (_positionId == pick.id && !_positionLoadFailed) return;
            _track('position_selected', selection: pick.id);
            setState(() {
              _clearPosition();
              _positionId = pick.id;
              _positionLabel = pick.label;
            });
            await _loadPositionDetails(pick.id);
          },
        ),
        if (_positionLoading) const LinearProgressIndicator(),
        if (_positionLoadFailed)
          TextButton(
            onPressed: () => _loadPositionDetails(_positionId!),
            child: const Text('Retry loading position details'),
          ),
      ],
    );
  }

  Widget _hj2Details() {
    final catalogue = ref.watch(hiringCatalogueSnapshotProvider).value;
    final qualifications = ((catalogue?['qualifications'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((qualification) => qualification['id'] != 'below-class-10')
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_drivingPreferencesEnabled)
          DrivingPreferences(
            employer: true,
            value: _drivingPreferences,
            onChanged: (next) {
              _startQualification();
              setState(() => _drivingPreferences = next);
              _scheduleEstimate();
            },
          ),
        if (_drivingPreferencesEnabled && _specializationChoices.isNotEmpty)
          const SizedBox(height: 12),
        if (!_drivingPreferencesEnabled || _specializationChoices.isNotEmpty)
          _sectionTitle(
              _typeLabel,
              _specializationChoices.isEmpty
                  ? 'Choices come from the selected position.'
                  : 'Select all that apply to this position.'),
        if (_positionId == null) const Text('Select a position first.'),
        if (_specializationChoices.isNotEmpty) ...[
          Text(
            '$_typeLabel${_specializationIds.isNotEmpty ? ' (${_specializationIds.length} selected)' : ''}',
            style:
                TextStyle(fontWeight: FontWeight.w800, color: context.gx.ink),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (index, spec) in _specializationChoices.indexed)
                if (index < _visibleTypeCount ||
                    _specializationIds.contains(spec['id']))
                  HiringWizardChip(
                    label: '${spec['label']}',
                    selected: _specializationIds.contains(spec['id']),
                    onSelected: (selected) {
                      final id = '${spec['id']}';
                      _startQualification();
                      setState(() => selected
                          ? _specializationIds.add(id)
                          : _specializationIds.remove(id));
                      _scheduleEstimate();
                    },
                  ),
            ],
          ),
          if (_specializationChoices.length > _visibleTypeCount)
            TextButton(
                onPressed: _openSpecializationSheet,
                child: const Text('Show more')),
        ],
        const SizedBox(height: 16),
        const HiringFieldCaption('Qualification (required)'),
        DropdownButtonFormField<String>(
          key: ValueKey(_qualificationId),
          initialValue: _qualificationId,
          isExpanded: true,
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          ),
          hint: const Text('Select a qualification'),
          items: [
            for (final qual in qualifications)
              DropdownMenuItem(
                  value: '${qual['id']}', child: Text('${qual['label']}')),
          ],
          onChanged: (value) {
            if (value == _qualificationId) return;
            _startQualification();
            setState(() {
              _qualificationId = value;
              _qualificationCourseStatus = null;
              _minimumMarksCtrl.clear();
            });
          },
        ),
        if (_qualificationId != null && _isIntern) ...[
          const SizedBox(height: 12),
          CourseStatusField(
            value: _qualificationCourseStatus,
            onChanged: (status) => setState(() {
              _qualificationCourseStatus = status;
              _minimumMarksCtrl.clear();
            }),
          ),
        ],
        if (_qualificationId != null &&
            (!_isIntern || _qualificationCourseStatus != null)) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _minimumMarksCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _isPursuing
                  ? 'Latest year marks (minimum %)'
                  : 'Minimum marks (%)',
              helperText: _isPursuing
                  ? 'Use the last completed year or semester.'
                  : 'Candidates must score at or above this percentage.',
              helperMaxLines: 2,
              errorText:
                  _minimumMarksCtrl.text.isNotEmpty && _minimumMarks == null
                      ? qualificationMarksHelp
                      : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text('Minimum experience (years)',
                  style: TextStyle(
                      fontWeight: FontWeight.w800, color: context.gx.ink)),
            ),
            IconButton(
              onPressed: _experienceYears > 0
                  ? () {
                      _startQualification();
                      setState(() => _experienceYears -= 1);
                      _expCtrl.text = '$_experienceYears';
                      _scheduleEstimate();
                    }
                  : null,
              icon: const Icon(Icons.remove),
            ),
            Text('$_experienceYears',
                style:
                    const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            IconButton(
              onPressed: _experienceYears < 30
                  ? () {
                      _startQualification();
                      setState(() => _experienceYears += 1);
                      _expCtrl.text = '$_experienceYears';
                      _scheduleEstimate();
                    }
                  : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Skills (${_skillIds.length} selected)',
          style: TextStyle(fontWeight: FontWeight.w800, color: context.gx.ink),
        ),
        const SizedBox(height: 8),
        if (_skillChoices.isEmpty && _positionId != null)
          const Text('This position has no catalogue skills yet.'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final id in _skillIds)
              InputChip(
                label: Text(_skillLabel(id)),
                onDeleted: () {
                  setState(() {
                    _skillIds.remove(id);
                    _skills.remove(_skillLabel(id));
                  });
                  _scheduleEstimate();
                },
              ),
          ],
        ),
        HiringAddButton(
          label: 'Add skills',
          onPressed: _skillChoices.isEmpty ? null : _openSkillsSheet,
        ),
        const SizedBox(height: 8),
        HiringLanguageSection(
          selectedIds: _languageIds,
          applyEmployerDefaults: true,
          minSelection: 1,
          catalogRows: ((catalogue?['languages'] as List?) ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList(),
          onChanged: (ids) {
            _startQualification();
            setState(() {
              _languageIds
                ..clear()
                ..addAll(ids);
            });
            _scheduleEstimate();
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _descriptionCtrl,
          onChanged: (_) => _startQualification(),
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Job description (optional)',
            alignLabelWithHint: true,
          ),
        ),
      ],
    );
  }

  String _skillLabel(String id) {
    for (final skill in _skillChoices) {
      if ('${skill['id']}' == id) return '${skill['label']}';
    }
    return id;
  }

  String _specLabel(String id) {
    for (final spec in _specializationChoices) {
      if ('${spec['id']}' == id) return '${spec['label']}';
    }
    return id;
  }

  Future<void> _openSkillsSheet() async {
    final draftIds = {..._skillIds};
    final qCtrl = TextEditingController();
    var showAll = _skillSheetShowAll ||
        !_skillChoices.any((skill) => skill['tier'] != 'more');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            final q = qCtrl.text.trim().toLowerCase();
            var list = _skillChoices.where((skill) {
              if (q.isNotEmpty) {
                return '${skill['label']}'.toLowerCase().contains(q);
              }
              if (showAll) return true;
              return skill['tier'] != 'more';
            }).toList();
            return Padding(
              padding:
                  EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
              child: SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Add skills (${draftIds.length} selected)',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 17),
                            ),
                          ),
                          IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.close)),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: qCtrl,
                        decoration:
                            const InputDecoration(hintText: 'Search skills'),
                        onChanged: (_) => setSheet(() {}),
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final skill in list)
                            CheckboxListTile(
                              value: draftIds.contains('${skill['id']}'),
                              title: Text('${skill['label']}'),
                              subtitle: skill['tier'] == 'more'
                                  ? const Text('Additional skill')
                                  : null,
                              onChanged: (v) {
                                setSheet(() {
                                  final id = '${skill['id']}';
                                  if (v == true) {
                                    draftIds.add(id);
                                  } else {
                                    draftIds.remove(id);
                                  }
                                });
                              },
                            ),
                        ],
                      ),
                    ),
                    if (_skillChoices.any((s) => s['tier'] == 'more') &&
                        _skillChoices.any((s) => s['tier'] != 'more') &&
                        q.isEmpty)
                      TextButton(
                        onPressed: () => setSheet(() => showAll = !showAll),
                        child:
                            Text(showAll ? 'Fewer skills' : 'Show more skills'),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () {
                            if (draftIds.isNotEmpty) _startQualification();
                            setState(() {
                              _skillIds
                                ..clear()
                                ..addAll(draftIds.where(_skillChoices
                                    .map((s) => s['id'])
                                    .toSet()
                                    .contains));
                              _skills
                                ..clear()
                                ..addAll(_skillIds.map(_skillLabel));
                              _skillSheetShowAll = showAll;
                            });
                            _scheduleEstimate();
                            Navigator.pop(ctx);
                          },
                          child: Text('OK (${draftIds.length} selected)'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    qCtrl.dispose();
  }

  Future<void> _openSpecializationSheet() async {
    final draft = {..._specializationIds};
    var query = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '$_typeLabel (${draft.length} selected)',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 17),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      decoration: InputDecoration(
                        labelText: 'Search ${_typeLabel.toLowerCase()}',
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onChanged: (value) =>
                          setSheet(() => query = value.trim().toLowerCase()),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final spec in _specializationChoices.where((row) =>
                            '${row['label']}'.toLowerCase().contains(query)))
                          CheckboxListTile(
                            value: draft.contains('${spec['id']}'),
                            title: Text('${spec['label']}'),
                            onChanged: (selected) {
                              final id = '${spec['id']}';
                              setSheet(() => selected == true
                                  ? draft.add(id)
                                  : draft.remove(id));
                            },
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                      onPressed: () {
                        if (draft.isNotEmpty) _startQualification();
                        setState(() {
                          _specializationIds
                            ..clear()
                            ..addAll(draft.where(_specializationChoices
                                .map((s) => s['id'])
                                .toSet()
                                .contains));
                        });
                        _scheduleEstimate();
                        Navigator.pop(ctx);
                      },
                      child: Text('OK (${draft.length} selected)'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ── step 4/5: location, pay, live estimate ───────────────────────────────
  String? get _joiningDateLabel => switch (_joiningDate) {
        null => null,
        'IMMEDIATE' => 'Immediately',
        final date => DateFormat('d MMM yyyy').format(DateTime.parse(date)),
      };

  Future<void> _pickJoiningDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final saved = DateTime.tryParse(_joiningDate ?? '');
    final date = await showDatePicker(
      context: context,
      firstDate: today,
      lastDate: DateTime(2100, 12, 31),
      initialDate: saved == null || saved.isBefore(today) ? today : saved,
    );
    if (!mounted || date == null) return;
    setState(() => _joiningDate = date.toIso8601String().split('T').first);
  }

  Widget _joiningDateOptions() {
    final dated = _joiningDate != null && _joiningDate != 'IMMEDIATE';
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          label: const Text('Immediately'),
          selected: _joiningDate == 'IMMEDIATE',
          onSelected: (selected) =>
              setState(() => _joiningDate = selected ? 'IMMEDIATE' : null),
        ),
        ChoiceChip(
          avatar: const Icon(Icons.calendar_today_outlined, size: 16),
          label: Text(dated ? _joiningDateLabel! : 'Choose date'),
          selected: dated,
          onSelected: (_) => _pickJoiningDate(),
        ),
        if (_joiningDate != null)
          IconButton(
            tooltip: 'Clear joining date',
            icon: const Icon(Icons.clear),
            onPressed: () => setState(() => _joiningDate = null),
          ),
      ],
    );
  }

  Widget _hj3Compensation(int? due, int creditApplied) {
    final catalogue = ref.watch(hiringCatalogueSnapshotProvider);
    final salaryUnit =
        hiringSalaryUnitLabel(_isIntern ? 'MONTHLY' : _salaryPeriod);
    final salaryRangeError = _salaryIssue();

    return catalogue.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Text('Unable to load pay options. $e'),
      data: (data) {
        final periods = ((data['salaryPeriods'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(
              'Where do you need help?',
              'Set the work location and salary to help us find matching candidates.',
            ),
            if (_workModeApplicable) ...[
              HiringWorkModeCards.multiple(
                employer: true,
                selected: _workModes,
                onSelect: (mode) {
                  setState(() => _workModes = toggleWorkMode(_workModes, mode));
                  if (_workModes.isNotEmpty && !_needsLocation) {
                    _track('location_entered');
                  }
                  _scheduleEstimate();
                },
              ),
              const SizedBox(height: 24),
            ],
            if (_needsLocation) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: context.gx.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: context.gx.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.location_on_outlined,
                            color: context.gxAccentInk, size: 22),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Job location',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: context.gx.ink),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    HiringLocationSearch(
                      embedded: true,
                      enableGps: !kIsWeb,
                      selectedLabel: _locationLabel,
                      selectedId: _locationId,
                      onSelectionCleared: () {
                        setState(() {
                          _locationId = null;
                          _locationLabel = null;
                        });
                        _scheduleEstimate();
                      },
                      onPick: (pick) {
                        _track('location_entered');
                        setState(() {
                          _locationId = pick.id;
                          _locationLabel = pick.label;
                        });
                        _scheduleEstimate();
                      },
                    ),
                    if (_locationId == null && _locationLabel == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'Choose a location from search results',
                          style: TextStyle(
                              fontSize: 12, color: context.gxMutedInk),
                        ),
                      ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _locationCtrl,
                      onChanged: (_) => _scheduleEstimate(),
                      decoration: const InputDecoration(
                        hintText: 'Street address (optional)',
                        prefixIcon: Icon(Icons.home_outlined),
                        border: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.all(Radius.circular(12))),
                        filled: true,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (_isIntern)
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Paid')),
                  ButtonSegment(value: false, label: Text('Unpaid')),
                ],
                selected: {_paidInternship},
                onSelectionChanged: (selection) {
                  setState(() => _paidInternship = selection.single);
                  _recordSalary();
                  _scheduleEstimate();
                },
              ),
            if (_unpaidInternship)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Unpaid internship · Experience and certificate'),
              ),
            if (!_isIntern)
              HiringSalaryPeriodChips(
                periods: periods.isNotEmpty
                    ? periods
                    : [
                        {'code': 'HOURLY', 'label': 'Hourly'},
                        {'code': 'DAILY', 'label': 'Daily'},
                        {'code': 'WEEKLY', 'label': 'Weekly'},
                        {'code': 'MONTHLY', 'label': 'Monthly'},
                        {'code': 'PER_JOB', 'label': 'Per job'},
                      ],
                selectedCode: _salaryPeriod,
                onSelect: (code) {
                  setState(() => _salaryPeriod = code);
                  _recordSalary();
                  _scheduleEstimate();
                },
              ),
            const SizedBox(height: 24),
            if (!_unpaidInternship) ...[
              Text(
                _isIntern ? 'Monthly stipend range' : 'Salary range',
                style: TextStyle(
                    fontWeight: FontWeight.w800, color: context.gx.ink),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        HiringFieldCaption('Min (₹/$salaryUnit) · required'),
                        TextField(
                          controller: _salaryMinCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12)),
                            filled: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 14),
                          ),
                          onChanged: (_) {
                            _recordSalary();
                            _scheduleEstimate();
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        HiringFieldCaption('Max (₹/$salaryUnit) · optional'),
                        TextField(
                          controller: _salaryCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12)),
                            filled: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 14),
                          ),
                          onChanged: (_) {
                            _recordSalary();
                            _scheduleEstimate();
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (salaryRangeError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    salaryRangeError,
                    style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
            const SizedBox(height: 16),
            const HiringFieldCaption('Joining date (optional)'),
            _joiningDateOptions(),
            const SizedBox(height: 16),
            const HiringFieldCaption('Preferred gender'),
            Wrap(
              spacing: 8,
              children: [
                for (final (code, label) in const [
                  ('MALE', 'Male'),
                  ('FEMALE', 'Female'),
                  ('TRANSGENDER', 'Transgender'),
                  ('OTHER', 'Other'),
                ])
                  FilterChip(
                    label: Text(label),
                    selected: _preferredGenders.contains(code),
                    onSelected: (selected) {
                      if (!selected && _preferredGenders.length == 1) return;
                      setState(() {
                        if (selected) {
                          _preferredGenders.add(code);
                        } else {
                          _preferredGenders.remove(code);
                        }
                      });
                      _scheduleEstimate();
                    },
                  ),
              ],
            ),
            HiringFieldCaption(
                'Age range · ${_ageRange.start.round()}–${_ageRange.end.round()} years'),
            RangeSlider(
              values: _ageRange,
              min: 18,
              max: 65,
              divisions: 47,
              labels: RangeLabels(
                  '${_ageRange.start.round()}', '${_ageRange.end.round()}'),
              onChanged: (value) {
                setState(() => _ageRange = value);
                _scheduleEstimate();
              },
            ),
            WorkScheduleChoices(
              employer: true,
              selected: _workSchedules,
              onSelect: (schedule) {
                setState(() => _workSchedules =
                    toggleWorkSchedule(_workSchedules, schedule));
                _scheduleEstimate();
              },
            ),
            const SizedBox(height: 16),
            HiringMatchEstimateCard(
              estimating: _estimating,
              error: _estimateError,
              estimated: _estimated,
              onRetry: _scheduleEstimate,
            ),
            const SizedBox(height: 12),
            if (!_unpaidInternship)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _isIntern ? 'Stipend negotiable' : 'Salary negotiable',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: context.gx.ink),
                ),
                subtitle: Text(
                  'Widens matcher overlap for candidates below your minimum',
                  style: TextStyle(fontSize: 12, color: context.gxMutedInk),
                ),
                value: _salaryNegotiable,
                activeThumbColor: context.gx.onAccent,
                activeTrackColor: Theme.of(context).colorScheme.primary,
                onChanged: (v) {
                  setState(() => _salaryNegotiable = v);
                  _scheduleEstimate();
                },
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Vacancies',
                    style: TextStyle(
                        fontWeight: FontWeight.w800, color: context.gx.ink),
                  ),
                ),
                IconButton(
                  onPressed: _vacancies > 1
                      ? () => setState(() => _vacancies -= 1)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                Text('$_vacancies',
                    style: const TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 16)),
                IconButton(
                  onPressed: _vacancies < 20
                      ? () => setState(() => _vacancies += 1)
                      : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            if (_creditBalance > 0) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const HiringCoinIcon(size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Hiring Coins available: $_creditBalance',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: context.gxSuccessInk,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_fee != null) ...[
              const SizedBox(height: 8),
              Text(
                _reservationSummary(due, creditApplied),
                style: TextStyle(fontSize: 12, color: context.gxMutedInk),
              ),
            ],
          ],
        );
      },
    );
  }

  String _reservationSummary(int? due, int creditApplied) =>
      'Reserve $_fee Hiring Coins for up to $_candidatePackage interested candidates '
      '· $creditApplied from wallet · pay ₹$due';

  Widget _estimateCard(int? due, int creditApplied) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.gx.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.gx.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _estimating
                ? 'Estimating matches…'
                : _estimateError != null
                    ? _estimateError!
                    : _estimated == null
                        ? 'Enter position, location and salary for an estimate'
                        : _estimated == 0
                            ? 'No candidates match these requirements yet'
                            : '≈ $_estimated matching candidates',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: context.gx.ink,
            ),
          ),
          if (_fee != null) ...[
            const SizedBox(height: 8),
            Text(
              _reservationSummary(due, creditApplied),
              style: TextStyle(
                fontSize: 13,
                color: context.gx.ink.withValues(alpha: 0.6),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── hj4: candidate-facing preview card ──────────────────────────────────
  Widget _hj4Preview(int? due, int creditApplied, HiringCatalog catalog) {
    final pay = _salaryRange;
    final location = _advertisedLocation;
    final exp = _expCtrl.text.trim();
    final unit = hiringSalaryUnitLabel(_isIntern ? 'MONTHLY' : _salaryPeriod);
    final salaryLabel = _unpaidInternship
        ? 'Unpaid internship'
        : pay == null
            ? 'Salary TBD'
            : pay.min == pay.max
                ? '₹${pay.min} / $unit'
                : '₹${pay.min}–₹${pay.max} / $unit';
    final empLabel = catalog.labelForCode(_employmentType);
    final catalogue = ref.watch(hiringCatalogueSnapshotProvider).value;
    final qualifications = ((catalogue?['qualifications'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final qualLabel = qualifications
        .where((q) => '${q['id']}' == _qualificationId)
        .map((q) => '${q['label']}')
        .firstOrNull;
    final sectorLabel = ((catalogue?['sectors'] as List?) ?? [])
        .cast<Map>()
        .where((s) => '${s['id']}' == _sectorId)
        .map((s) => '${s['label']}')
        .firstOrNull;
    final specText = _specializationIds.map(_specLabel).join(', ');
    final schedules = _workSchedules.map((code) => workScheduleLabels[code]!);
    final langText =
        _languageIds.map(HiringLanguageCatalog.labelFor).join(', ');
    final skillsText = _skills.join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Review & publish',
            'Confirm the job details before choosing a package.'),
        const HiringFieldCaption('Employee benefits (optional)'),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Providing accommodation'),
          value: _accommodation,
          onChanged: (value) => setState(() => _accommodation = value == true),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Providing food'),
          value: _food,
          onChanged: (value) => setState(() => _food = value == true),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.gx.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.gx.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('Job summary',
                      style: TextStyle(
                          fontWeight: FontWeight.w900, color: context.gx.ink)),
                  const Spacer(),
                  TextButton(
                      onPressed: () => _showStep(2), child: const Text('Edit')),
                ],
              ),
              const SizedBox(height: 8),
              _summaryRow(
                  'Employment type', empLabel.isNotEmpty ? empLabel : '—'),
              _summaryRow('Sector', sectorLabel ?? '—'),
              _summaryRow('Position', _resolvedJobType),
              if (_drivingPreferencesEnabled)
                _summaryRow('Driving preferences',
                    drivingPreferencesLabel(_drivingPreferences)),
              if (specText.isNotEmpty)
                _summaryRow('Types / specializations', specText),
              if (qualLabel != null) _summaryRow('Qualification', qualLabel),
              if (_isIntern && _qualificationCourseStatus != null)
                _summaryRow('Course status',
                    qualificationCourseStatuses[_qualificationCourseStatus]!),
              if (_minimumMarks case final marks?)
                _summaryRow(
                  _isPursuing ? 'Latest year marks (minimum)' : 'Minimum marks',
                  '${formatQualificationMarks(marks)}%',
                ),
              _summaryRow('Experience', '${exp.isEmpty ? '0' : exp}+ years'),
              if (skillsText.isNotEmpty) _summaryRow('Skills', skillsText),
              if (langText.isNotEmpty) _summaryRow('Languages', langText),
              if (_descriptionCtrl.text.trim().isNotEmpty)
                _summaryRow('Description', _descriptionCtrl.text.trim()),
              if (_workModeApplicable)
                _summaryRow('Work arrangement', workModeListLabel(_workModes)),
              if (location.isNotEmpty) _summaryRow('Location', location),
              _summaryRow(_isIntern ? 'Stipend' : 'Salary',
                  '$salaryLabel${!_unpaidInternship && _salaryNegotiable ? ' (negotiable)' : ''}'),
              if (_joiningDateLabel case final date?)
                _summaryRow('Joining date', date),
              _summaryRow('Work schedule', schedules.join(', ')),
              _summaryRow(
                  'Preferred gender',
                  _preferredGenders
                      .map((g) => g[0] + g.substring(1).toLowerCase())
                      .join(', ')),
              _summaryRow('Age range',
                  '${_ageRange.start.round()}–${_ageRange.end.round()} years'),
              _summaryRow('Vacancies', '$_vacancies'),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _sectionTitle(
          'Candidate preview',
          'This is what interested candidates see before they tap Interested.',
        ),
        Semantics(
          label: 'Job preview card',
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: context.gx.card,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.gx.border),
              boxShadow: [
                BoxShadow(
                  color: context.gx.ink.withValues(alpha: 0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: context.gx.accentSoft.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        empLabel.isNotEmpty ? empLabel : 'Full Time',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: context.gxAccentInk,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Smart Hiring',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: context.gxMutedInk,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  _resolvedJobType,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: context.gx.ink,
                  ),
                ),
                if (location.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        size: 16,
                        color: context.gxMutedInk,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          location,
                          style: TextStyle(
                            fontSize: 13,
                            color: context.gxMutedInk,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  salaryLabel,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: context.gxSuccessInk,
                  ),
                ),
                if (_salaryNegotiable)
                  Text(
                    'Negotiable',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: context.gxMutedInk,
                    ),
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (exp.isNotEmpty && exp != '0')
                      _previewTag('$exp+ yrs exp'),
                    if (_workModeApplicable)
                      for (final mode in _workModes)
                        _previewTag(hiringWorkModeLabel(mode)),
                    for (final schedule in schedules) _previewTag(schedule),
                    _previewTag(
                        '$_vacancies vacancy${_vacancies > 1 ? 'ies' : ''}'),
                    for (final s in _skills) _previewTag(s),
                  ],
                ),
                if (_descriptionCtrl.text.trim().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    _descriptionCtrl.text.trim(),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: context.gx.ink.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Hiring Coins are reserved when you publish. You pay only for '
          'interested candidates. After 24 hours, unused coins return to '
          'your wallet. Each coin covers ₹1 of a future '
          'Hire Employee fee. Coins cannot be withdrawn or transferred.',
          style: TextStyle(
            fontSize: 13,
            height: 1.35,
            color: context.gxMutedInk,
          ),
        ),
        const SizedBox(height: 16),
        _estimateCard(due, creditApplied),
      ],
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(label,
                style: TextStyle(fontSize: 13, color: context.gxMutedInk)),
          ),
          Expanded(
            flex: 3,
            child: Text(value,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.gx.ink)),
          ),
        ],
      ),
    );
  }

  Widget _previewTag(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: context.gx.card2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.gx.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: context.gx.ink.withValues(alpha: 0.75),
        ),
      ),
    );
  }

  Widget _packageStep(int? due, int creditApplied) {
    if (_loadingPackages) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_packageLoadFailed) {
      return Column(
        children: [
          const Text('Could not load hiring packages.'),
          TextButton(onPressed: _loadPackages, child: const Text('Retry')),
        ],
      );
    }
    final remaining = _creditBalance - creditApplied;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _sectionTitle(
                'Interested Candidates',
                'Choose how many interested candidates you want to receive.',
              ),
            ),
            const SizedBox(width: 8),
            _walletBalanceChip(),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final package in _packages.entries) ...[
              if (package.key != _packages.keys.first) const SizedBox(width: 8),
              Expanded(child: _packageCard(package.key, package.value)),
            ],
          ],
        ),
        const SizedBox(height: 16),
        _coinsSummaryRow(
          'Coins to reserve',
          '${_fee ?? 0} Coins (₹${_fee ?? 0})',
        ),
        _coinsSummaryRow(
          'Use from Wallet',
          '- $creditApplied Coins (₹$creditApplied)',
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: context.gxSuccessSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: context.gxSuccessInk.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Remaining Wallet Balance',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.gx.ink,
                  ),
                ),
              ),
              const HiringCoinIcon(size: 16),
              const SizedBox(width: 6),
              Text(
                '$remaining Coins (₹$remaining)',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: context.gxSuccessInk,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _packageTermsAccepted,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            'I agree that after 24 hours, unused Hiring Coins return to my '
            'Gixbee wallet as platform credits.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.35,
              color: context.gx.ink.withValues(alpha: 0.8),
            ),
          ),
          onChanged: _submitting
              ? null
              : (value) =>
                  setState(() => _packageTermsAccepted = value == true),
        ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.gx.card2,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: context.gx.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 18, color: context.gxSuccessInk),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: context.gxMutedInk,
                    ),
                    children: [
                      TextSpan(
                        text: '1 Coin = ₹1',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: context.gx.ink,
                        ),
                      ),
                      const TextSpan(
                        text: ' towards future hiring requests. Your wallet is '
                            'applied first. You pay the remaining amount.',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (due != null) ...[
          const SizedBox(height: 8),
          Text(
            due == 0
                ? 'No extra payment needed — coins cover this package.'
                : 'Amount due after wallet: ₹$due',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: context.gx.ink,
            ),
          ),
        ],
      ],
    );
  }

  Widget _walletBalanceChip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: context.gx.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.gx.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const HiringCoinIcon(size: 18),
              const SizedBox(width: 6),
              Text(
                '$_creditBalance Coins',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: context.gx.ink,
                ),
              ),
            ],
          ),
          Text(
            'Wallet Balance',
            style: TextStyle(fontSize: 10.5, color: context.gxMutedInk),
          ),
        ],
      ),
    );
  }

  Widget _packageCard(int candidates, int coins) {
    final selected = candidates == _candidatePackage;
    final per = NumberFormat('0.##').format(coins / candidates);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _submitting || selected
            ? null
            : () => setState(() {
                  _candidatePackage = candidates;
                  _packageTermsAccepted = false;
                }),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
          decoration: BoxDecoration(
            color: selected ? context.gxSuccessSurface : context.gx.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? context.gxSuccessInk.withValues(alpha: 0.55)
                  : context.gx.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              const HiringCoinIcon(size: 36),
              const SizedBox(height: 8),
              Text(
                '$candidates',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: context.gx.ink,
                ),
              ),
              Text(
                'Candidates',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: context.gxMutedInk,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '$coins Coins',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: context.gx.ink,
                ),
              ),
              Text(
                '(₹$coins)',
                style: TextStyle(fontSize: 11, color: context.gxMutedInk),
              ),
              const SizedBox(height: 4),
              Text(
                '$per coins per candidate',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: context.gxMutedInk,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _coinsSummaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: context.gxMutedInk),
            ),
          ),
          const HiringCoinIcon(size: 14),
          const SizedBox(width: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: context.gx.ink,
            ),
          ),
        ],
      ),
    );
  }

  Widget _securePaymentStep() {
    final quote = _paymentQuote!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(
            'Secure payment', 'Confirm your quote before opening Razorpay.'),
        _summaryRow(
            'Package', 'Up to $_candidatePackage interested candidates'),
        _summaryRow('Coins to reserve', '${quote.fee} Hiring Coins'),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: Text(
                  'Hiring Coins applied',
                  style: TextStyle(fontSize: 13, color: context.gxMutedInk),
                ),
              ),
              const HiringCoinIcon(size: 16),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: Text(
                  '${quote.credit}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.gx.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
        _summaryRow('Amount due', '₹${quote.due}'),
        const SizedBox(height: 12),
        const Text('Matching starts after Razorpay confirms your payment. '
            'Unused Hiring Coins return to your wallet after 24 hours.'),
      ],
    );
  }

  Widget _footer(BuildContext context, int? due) {
    final isLast = _step >= 5;
    String label;
    if (isLast) {
      if (_submitting) {
        label = 'Starting…';
      } else if (_step == 6) {
        label = 'Continue to Razorpay';
      } else if (due == 0) {
        label = 'Start matching (use coins)';
      } else {
        label = 'Review payment';
      }
    } else {
      label = _step == 4 ? 'Choose package' : 'Continue';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_step == 3) ...[
            if (!_canContinue && _modesReady && _workSchedules.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  !_workplaceReady
                      ? 'Pick a job location from search results to continue.'
                      : 'Enter a valid salary to continue.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context)
                        .colorScheme
                        .error
                        .withValues(alpha: 0.85),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'After publishing, matching candidates can express interest.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: context.gxMutedInk,
                ),
              ),
            ),
          ],
          Semantics(
            label: label,
            button: true,
            enabled: _canContinue && !_submitting,
            child: GxButton(
              label: label,
              icon: isLast ? null : Icons.arrow_forward,
              onTap: !_canContinue || _submitting ? null : _onContinue,
            ),
          ),
        ],
      ),
    );
  }
}

class _HiringStartedScreen extends StatelessWidget {
  const _HiringStartedScreen({
    required this.requestId,
    required this.businessId,
    required this.jobType,
    required this.candidateCount,
  });

  final String requestId;
  final String? businessId;
  final String jobType;
  final int candidateCount;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Matching')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Icon(Icons.check_circle_outline,
              size: 48, color: context.gxSuccessInk),
          const SizedBox(height: 16),
          Text('Matching started for $jobType',
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
              'Your request can collect up to $candidateCount interested candidates over the next 24 hours.',
              textAlign: TextAlign.center),
          const SizedBox(height: 24),
          GxButton(
            label: 'View request',
            onTap: () => Navigator.push<void>(
              context,
              ModuleRoute.hireService(
                  builder: (_) =>
                      HiringRequestDetailScreen(requestId: requestId)),
            ),
          ),
          const SizedBox(height: 12),
          GxButton(
            label: 'Post another',
            filled: false,
            onTap: () => Navigator.pushReplacement(
              context,
              ModuleRoute<void>.hireService(
                  builder: (_) => HireEmployeeScreen(businessId: businessId)),
            ),
          ),
        ],
      ),
    );
  }
}
