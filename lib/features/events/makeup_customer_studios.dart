part of 'makeup_customer_screen.dart';

Widget _studioPhoto(BuildContext context, String? raw,
    {double? width, double height = 150, BoxFit fit = BoxFit.cover}) {
  final url = resolveProfileImageUrl(raw);
  const placeholder = DecoratedBox(
    decoration: BoxDecoration(
        gradient: LinearGradient(
            colors: [Color(0xFFFCE7F3), Color(0xFFFBCFE8)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight)),
    child: Center(
        child: Icon(Icons.brush_rounded, size: 36, color: Color(0xFF9D174D))),
  );
  return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
          width: width ?? double.infinity,
          height: height,
          child: url == null
              ? placeholder
              : Image.network(url,
                  cacheWidth: width == null
                      ? null
                      : (width * MediaQuery.devicePixelRatioOf(context)).ceil(),
                  fit: fit,
                  errorBuilder: (_, __, ___) => placeholder)));
}

String _rating(MakeupStudio studio) {
  final count = studio.reviewCount;
  if (studio.rating == null || count == 0) return 'No reviews yet';
  return '★ ${studio.rating!.toStringAsFixed(1)} · $count ${count == 1 ? 'review' : 'reviews'}';
}

class _Results extends ConsumerStatefulWidget {
  const _Results(this.query);
  final MakeupSearch query;

  @override
  ConsumerState<_Results> createState() => _ResultsState();
}

class _ResultsState extends ConsumerState<_Results> {
  static const _pageSize = 20;
  final _rows = <String, (MakeupStudio, String)>{};
  int _offset = 0;
  bool _loading = false, _more = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _rows.clear();
        _more = false;
        _offset = 0;
      }
    });
    try {
      final page = await widget.query.discover(
          ref.read(eventsRepositoryProvider),
          limit: _pageSize + 1,
          offset: _offset);
      if (!mounted) return;
      final before = _rows.length;
      for (final studio in page.take(_pageSize)) {
        final price = widget.query.priceLabel(studio);
        if (price != null) _rows[studio.id] = (studio, price);
      }
      _more =
          page.length > _pageSize && (_offset == 0 || _rows.length > before);
      _offset += _pageSize;
    } catch (e) {
      _error = e;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _card(MakeupStudio studio, String price) {
    final location = studio.location.isEmpty
        ? widget.query.city.displayName
        : studio.location;
    return Card(
      elevation: 0,
      color: context.gx.card,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: context.gx.border)),
      child: InkWell(
          onTap: () => _open(context, _Profile(studio, widget.query)),
          child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(children: [
                _studioPhoto(context, studio.photos.firstOrNull,
                    width: 82, height: 82),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(studio.name,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: makeupHeading(context))),
                      const SizedBox(height: 5),
                      Text('$location · ${_rating(studio)}',
                          style: TextStyle(
                              color: context.gxMutedInk, fontSize: 13)),
                      const SizedBox(height: 5),
                      Text(price,
                          style: TextStyle(
                              color: makeupAccent(context),
                              fontWeight: FontWeight.w800)),
                    ])),
              ]))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows.values.toList();
    final count =
        '${rows.length}${_more ? '+' : ''} ${rows.length == 1 && !_more ? 'studio' : 'studios'}';
    return Scaffold(
      backgroundColor: context.gx.card,
      appBar: _header(context, _title),
      body: _body(RefreshIndicator(
          onRefresh: () => _load(reset: true),
          child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              itemCount: rows.length + 2,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.query.summary,
                            style: TextStyle(color: context.gxMutedInk)),
                        Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            children: [
                              if (rows.isNotEmpty)
                                Text(count,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold)),
                              TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Edit search')),
                            ]),
                      ]);
                }
                if (i <= rows.length) {
                  return _card(rows[i - 1].$1, rows[i - 1].$2);
                }
                if (_loading) {
                  return const Center(
                      child: CircularProgressIndicator(color: _pink));
                }
                if (_error != null) {
                  return GxNetworkError(
                      error: _error!,
                      title: 'Could not load studios',
                      onRetry: _load);
                }
                if (_more) {
                  return OutlinedButton(
                      onPressed: _load, child: const Text('Load more studios'));
                }
                if (rows.isNotEmpty) return const SizedBox.shrink();
                return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Column(children: [
                      Icon(Icons.storefront_outlined,
                          color: makeupAccent(context), size: 46),
                      const SizedBox(height: 12),
                      const Text('No matching studios',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 18)),
                      Text(
                          'Try another area, date or budget, or change the selected ${widget.query.individual ? 'services' : 'package requirements'}.',
                          textAlign: TextAlign.center),
                    ]));
              }))),
    );
  }
}

class _Profile extends StatefulWidget {
  const _Profile(this.studio, this.query);
  final MakeupStudio studio;
  final MakeupSearch query;

  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  int _tab = 0;
  MakeupStudio get studio => widget.studio;

  void _viewPhoto(String photo) {
    showDialog<void>(
        context: context,
        builder: (context) => Dialog.fullscreen(
            backgroundColor: Colors.black,
            child: Stack(children: [
              Positioned.fill(
                  child: InteractiveViewer(
                      child: _studioPhoto(context, photo,
                          fit: BoxFit.contain, height: double.infinity))),
              const SafeArea(child: CloseButton(color: Colors.white)),
            ])));
  }

  Widget _heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(text,
          style: TextStyle(
              fontSize: 16,
              color: makeupHeading(context),
              fontWeight: FontWeight.w800)));

  List<Widget> _content() {
    if (_tab == 1) {
      if (studio.photos.isEmpty) return [const Text('No photos yet.')];
      return [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final photo in studio.photos)
            InkWell(
                onTap: () => _viewPhoto(photo),
                child: _studioPhoto(context, photo, width: 120, height: 120)),
        ]),
      ];
    }
    if (_tab == 2) {
      return [
        if (studio.reviews.isEmpty) const Text('No reviews yet.'),
        for (final review in studio.reviews) ...[
          Text('${review["name"]} · ★ ${review["stars"]}',
              style: TextStyle(
                  fontWeight: FontWeight.bold, color: makeupHeading(context))),
          if (review['text'] case final String text when text.isNotEmpty)
            Text(text),
          const Divider(height: 24),
        ],
      ];
    }
    return [
      if (studio.about.isNotEmpty) ...[
        _heading('About Us'),
        Text(studio.about)
      ],
      if (studio.specialties.isNotEmpty) ...[
        _heading('Our Specialities'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final label in studio.specialties)
            Container(
                decoration: BoxDecoration(
                    color: _pink.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(14)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Text(label,
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: makeupHeading(context)))),
        ]),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.gx.card,
        appBar: _header(context, studio.name),
        body: _body(Column(children: [
          Expanded(
              child: ListView(padding: const EdgeInsets.all(16), children: [
            _studioPhoto(context, studio.photos.firstOrNull),
            const SizedBox(height: 12),
            Wrap(
                spacing: 10,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(_rating(studio),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('Serves in your area',
                      style: TextStyle(
                          color: context.gxSuccessInk,
                          fontWeight: FontWeight.w700)),
                ]),
            if (studio.location.isNotEmpty) Text(studio.location),
            DefaultTabController(
                length: 3,
                initialIndex: _tab,
                child: TabBar(
                  onTap: (value) => setState(() => _tab = value),
                  indicatorColor: _pink,
                  labelColor: makeupAccent(context),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  tabs: const [
                    Tab(text: 'Overview'),
                    Tab(text: 'Photos'),
                    Tab(text: 'Reviews')
                  ],
                )),
            const SizedBox(height: 12),
            ..._content(),
          ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: MakeupAction(
                  label: widget.query.individual
                      ? 'View Individual Services'
                      : 'View Packages',
                  onPressed: () => _open(
                      context,
                      MakeupCustomerSelectionScreen(
                          studio: studio, query: widget.query)))),
        ])),
      );
}
