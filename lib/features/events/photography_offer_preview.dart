import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'photography_owner_pricing.dart';

const photoPackageSections = [
  ('Package details & price', Icons.sell_outlined),
  ('Wedding functions', Icons.calendar_today_outlined),
  ('Ceremony types', Icons.people_outline),
  ('Shoot duration & team size', Icons.groups_outlined),
  ('Photos, videos & albums', Icons.photo_library_outlined),
  ('Add-ons & extras', Icons.add_circle_outline),
  ('Delivery timeline', Icons.schedule),
  ('Payment & policies', Icons.payments_outlined),
  ('Customer requirements', Icons.checklist_outlined),
];

const photoServiceSections = [
  ('Service category', Icons.category_outlined),
  ('Service information', Icons.image_outlined),
  ('Pricing', Icons.sell_outlined),
  ('Duration & team', Icons.groups_outlined),
  ('Photos, videos & albums', Icons.photo_library_outlined),
  ('Add-ons & extras', Icons.add_circle_outline),
  ('Delivery timeline', Icons.schedule),
  ('Payments, policies & requirements', Icons.payments_outlined),
];

String photoSectionSummary(Map item, int index) {
  String labels(String key) => (item[key] as List? ?? const []).join(', ');
  List<String> selected(String key) =>
      (item[key] as List? ?? const []).whereType<String>().toList();
  String formattedPrice() => PhotographyOwnerPrice.money(item['price']);
  String summary(List<dynamic> parts) =>
      parts.whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');
  if (index == 4) {
    final included = selected('inclusions');
    return summary([
      for (final n in included)
        n +
            (item['deliverableDetails']?[n]?['quantity'] == null
                ? ''
                : ' × ${item['deliverableDetails'][n]['quantity']}') +
            (item['deliverableDetails']?[n]?['format'] == null
                ? ''
                : ' (${item['deliverableDetails'][n]['format']})'),
      if (item['includes'] != included.join(', ')) item['includes'],
    ]);
  }
  if (index == 5) {
    return summary([
      for (final n in selected('extras'))
        n +
            (item['extraPrices']?[n] == null
                ? ''
                : ' ${PhotographyOwnerPrice.money(item['extraPrices'][n])}'),
      item['extrasNotes'],
    ]);
  }
  if (index == 6) {
    return summary([
      for (final n in selected('inclusions'))
        if (item['deliveryTimelines']?[n]?['days'] != null)
          '$n in ${item['deliveryTimelines'][n]['days']} days',
      item['delivery'],
    ]);
  }
  if (index == 7) {
    final payments = (item['paymentSplit'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => "${row['label']} ${row['percent']}%")
        .join(' · ');
    return summary([
      payments.isNotEmpty ? payments : item['paymentStages'],
      item['policy'],
      if (item['kind'] == 'ITEM') item['customerRequirements'],
    ]);
  }
  if (item['kind'] == 'PACKAGE') {
    return switch (index) {
      0 => summary([item['packageLevel'], formattedPrice()]),
      1 => labels('functions'),
      2 => labels('ceremonies'),
      3 => summary([
          for (final n in selected('functions'))
            if ((item['functionCoverage']?[n]?['duration'] ?? '') != '')
              '$n ${item['functionCoverage'][n]['duration']}',
          item['photographerTeam'],
          item['videographerTeam'],
          item['coverageNotes'],
        ]),
      _ => item['customerRequirements'] ?? '',
    };
  }
  return switch (index) {
    0 => item['category'] ?? '',
    1 => item['description'] ?? '',
    2 => formattedPrice(),
    _ => summary([item['duration'], item['team'], item['coverageNotes']]),
  };
}

/// Customer-facing fields only. The preview and saved copy use the same data.
List<(String, String)> _details(Map item) {
  final package = item['kind'] == 'PACKAGE';
  final sections = package ? photoPackageSections : photoServiceSections;
  String rules(String key) => (item[key] as List? ?? const [])
      .whereType<Map>()
      .map((rule) => "${rule['label']} · ${rule['deductionPercent']}%")
      .join('\n');
  return <(String, String)>[
    ('Customer price', PhotographyOwnerPrice.money(item['price'])),
    if ((item['discountPct'] ?? 0) > 0)
      (
        'Discount',
        '${item['discountPct']}% off ${PhotographyOwnerPrice.money(item['listPrice'])}',
      ),
    (
      package ? 'Package details' : 'Service information',
      item['description'] ?? '',
    ),
    if (package) ('Package level', item['packageLevel'] ?? ''),
    for (final (index, s) in sections.indexed)
      if (package ? index > 0 : index != 1 && index != 2)
        (s.$1, photoSectionSummary(item, index)),
    if ((item['extraHourPrice'] ?? 0) > 0)
      ('Additional hour', PhotographyOwnerPrice.money(item['extraHourPrice'])),
    ('Equipment', item['equipmentNote'] ?? ''),
    ('Quality & editing', item['qualityNote'] ?? ''),
    ('Cancellation deductions', rules('cancelRules')),
    ('Rescheduling deductions', rules('rescheduleRules')),
  ].where((d) => d.$2.trim().isNotEmpty).toList();
}

class PhotographyOfferPreview extends StatefulWidget {
  const PhotographyOfferPreview({
    super.key,
    required this.business,
    required this.offer,
  });
  final Business business;
  final Map<String, dynamic> offer;
  @override
  State<PhotographyOfferPreview> createState() =>
      _PhotographyOfferPreviewState();
}

class _PhotographyOfferPreviewState extends State<PhotographyOfferPreview> {
  bool _busy = false;
  Future<void> _export({bool share = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await photographyPdf(widget.business.name, widget.offer);
      if (!mounted) return;
      if (share) {
        await const MethodChannel('gixbee/photography').invokeMethod<void>(
          'shareOffer',
          data,
        );
        return;
      }
      final name = 'Gixbee-${widget.offer['name']}'.replaceAll(
        RegExp(r'[^a-zA-Z0-9_-]'),
        '-',
      );
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Download PDF',
        fileName: '$name.pdf',
        bytes: data,
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (mounted && path != null) showGxSnack(context, 'PDF saved');
    } catch (_) {
      if (mounted) {
        showGxSnack(
          context,
          share
              ? 'Could not open sharing. Download the PDF to share it manually.'
              : 'Could not save the PDF. Try a different folder.',
          type: GxSnackType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(
              widget.offer['kind'] == 'PACKAGE' ? 'Package PDF' : 'Service PDF',
            ),
          ),
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        widget.business.name,
                        style: TextStyle(
                          color: businessAccent(context),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        widget.offer['name'],
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 12),
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final (i, d) in _details(
                                widget.offer,
                              ).indexed) ...[
                                if (i > 0) const Divider(height: 26),
                                Text(
                                  d.$1,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: businessAccent(context),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(d.$2),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      if (!kIsWeb &&
                          const {TargetPlatform.android, TargetPlatform.iOS}
                              .contains(defaultTargetPlatform))
                        FilledButton.icon(
                          onPressed: _busy ? null : () => _export(share: true),
                          icon: const Icon(Icons.share_outlined),
                          label: const Text('Share PDF'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _export(),
                        icon: const Icon(Icons.download_outlined),
                        label: Text(_busy ? 'Preparing…' : 'Download PDF'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

// Use Flutter's font shaping for local names and rupee amounts. Each page is
// flattened to an image so PDF readers don't require embedded language fonts.
Uint8List _compressPage(Uint8List rgba) => img.encodeJpg(
      img.Image.fromBytes(
        width: 1190,
        height: 1684,
        bytes: rgba.buffer,
        bytesOffset: rgba.offsetInBytes,
        numChannels: 4,
      ),
      quality: 90,
    );

Future<Uint8List> photographyPdf(
  String studio,
  Map<String, dynamic> item,
) async {
  final pages = <Uint8List>[];
  const green = Color(0xff075d32);
  late ui.PictureRecorder recorder;
  late Canvas canvas;
  var y = 0.0;
  void draw(String text, Color color, double size, bool bold) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          fontSize: size,
          color: color,
          height: 1.3,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 515);
    painter.paint(canvas, Offset(40, y));
    y += painter.height;
    painter.dispose();
  }

  void begin() {
    recorder = ui.PictureRecorder();
    canvas = Canvas(recorder)
      ..scale(2)
      ..drawColor(Colors.white, BlendMode.src);
    y = 28;
    draw(
      'Gixbee   /   Photography                                      ${pages.length + 1}',
      green,
      15,
      true,
    );
    y += 14;
  }

  Future<void> end() async {
    final picture = recorder.endRecording();
    final page = await picture.toImage(1190, 1684);
    picture.dispose();
    final data = await page.toByteData(format: ui.ImageByteFormat.rawRgba);
    page.dispose();
    if (data == null) throw StateError('Unable to render page');
    pages.add(
      await compute(
        _compressPage,
        Uint8List.view(data.buffer, data.offsetInBytes, data.lengthInBytes),
      ),
    );
  }

  begin();
  for (final (label, value) in [
    ('Studio', studio),
    ('Offering', item['name'] as String),
    ..._details(item),
  ]) {
    if (y > 752) {
      await end();
      begin();
    }
    draw(label, green, 13, true);
    y += 3;
    final layout = TextPainter(
      text: TextSpan(
        text: value,
        style: const TextStyle(color: Colors.black, fontSize: 13, height: 1.3),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 515);
    final lines = layout.computeLineMetrics();
    // Keep original paragraph shaping, clipping only between complete lines.
    for (final line in lines) {
      final top = line.baseline - line.ascent;
      if (y + line.height > 808) {
        await end();
        begin();
      }
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(40, y, 515, line.height));
      layout.paint(canvas, Offset(40, y - top));
      canvas.restore();
      y += line.height;
    }
    layout.dispose();
    y += 14;
  }
  await end();
  final out = BytesBuilder(copy: false);
  void put(String s) => out.add(ascii.encode(s));
  final offsets = <int>[];
  void object(String body) {
    offsets.add(out.length);
    put('${offsets.length} 0 obj\n$body\nendobj\n');
  }

  put('%PDF-1.4\n');
  object('<< /Type /Catalog /Pages 2 0 R >>');
  final ids = [for (var i = 0; i < pages.length; i++) '${3 + i * 3} 0 R'];
  object('<< /Type /Pages /Kids [${ids.join(' ')}] /Count ${pages.length} >>');
  for (final page in pages) {
    final id = offsets.length + 1;
    object(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /XObject << /Im ${id + 2} 0 R >> >> /Contents ${id + 1} 0 R >>',
    );
    const commands = 'q 595 0 0 842 0 0 cm /Im Do Q';
    object('<< /Length ${commands.length} >>\nstream\n$commands\nendstream');
    offsets.add(out.length);
    put(
      '${offsets.length} 0 obj\n<< /Type /XObject /Subtype /Image /Width 1190 /Height 1684 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${page.length} >>\nstream\n',
    );
    out.add(page);
    put('\nendstream\nendobj\n');
  }
  final index = out.length;
  put('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    put("${offset.toString().padLeft(10, '0')} 00000 n \n");
  }
  put(
    'trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\nstartxref\n$index\n%%EOF\n',
  );
  return out.takeBytes();
}
