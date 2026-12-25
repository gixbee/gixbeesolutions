import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../shared/widgets/business_workspace.dart';
import 'decoration_price_math.dart';

final _rupees =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
String makeupMoney(int amount) => _rupees.format(amount);

/// Both catalogue editors use integer rupees, rounded once after discount.
class MakeupPrice {
  MakeupPrice({Map<String, dynamic>? initial})
      : listPrice = (initial?['listPrice'] ?? initial?['price'] ?? 0) as int,
        discountPct = initial?['discountPct'] as int? ?? 0,
        gstTreatment = initial?['gstTreatment'] as String? ?? 'Included';

  int listPrice;
  int discountPct;
  String gstTreatment;
  late bool offerEnabled = discountPct > 0;

  int get amount => DecorationPriceMath.isValid(listPrice, discountPct)
      ? DecorationPriceMath.offerPrice(listPrice, discountPct)
      : 0;

  Map<String, dynamic> get fields => {
        'listPrice': listPrice,
        'price': amount,
        'discountPct': discountPct,
        'gstTreatment': gstTreatment,
      };

  static String? validateAmount(String? text) {
    final amount = int.tryParse(text ?? '') ?? 0;
    return amount > 0 && amount <= DecorationPriceMath.maxPrice
        ? null
        : 'Enter ₹1 to ${makeupMoney(DecorationPriceMath.maxPrice)}.';
  }
}

class MakeupPriceFields extends StatefulWidget {
  const MakeupPriceFields({
    super.key,
    required this.price,
    required this.amountLabel,
    this.unit,
  });

  final MakeupPrice price;
  final String amountLabel;
  final Widget? unit;

  @override
  State<MakeupPriceFields> createState() => _MakeupPriceFieldsState();
}

class _MakeupPriceFieldsState extends State<MakeupPriceFields> {
  @override
  Widget build(BuildContext context) {
    final price = widget.price;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextFormField(
        initialValue: price.listPrice > 0 ? '${price.listPrice}' : '',
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(8)
        ],
        decoration: InputDecoration(labelText: widget.amountLabel),
        validator: MakeupPrice.validateAmount,
        onChanged: (value) =>
            setState(() => price.listPrice = int.tryParse(value) ?? 0),
      ),
      if (widget.unit != null) ...[
        const SizedBox(height: 12),
        widget.unit!,
      ],
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(widget.unit == null
            ? 'Offer / discount for customers'
            : 'Discount for customers'),
        value: price.offerEnabled,
        onChanged: (enabled) => setState(() {
          price.offerEnabled = enabled;
          if (!enabled) price.discountPct = 0;
        }),
      ),
      if (price.offerEnabled)
        TextFormField(
          initialValue: price.discountPct > 0 ? '${price.discountPct}' : '',
          decoration: const InputDecoration(labelText: 'Discount % (1–90)'),
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2)
          ],
          onChanged: (value) =>
              setState(() => price.discountPct = int.tryParse(value) ?? 0),
          validator: (_) {
            if (price.discountPct < 1 || price.discountPct > 90) {
              return 'Enter 1 to 90%.';
            }
            if (price.amount < 1) return 'Offer price must be at least ₹1.';
            return null;
          },
        ),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: const Text('GST included in price'),
        value: price.gstTreatment == 'Included',
        onChanged: (included) => setState(
            () => price.gstTreatment = included ? 'Included' : 'Additional'),
      ),
      if (price.gstTreatment != 'Included') ...[
        const Text('How GST shows for customers'),
        Wrap(spacing: 8, children: [
          for (final choice in const {
            'Additional': 'GST additional (as applicable)',
            'Not Applicable': 'GST not applicable',
          }.entries)
            ChoiceChip(
              label: Text(choice.value),
              selected: price.gstTreatment == choice.key,
              onSelected: (_) =>
                  setState(() => price.gstTreatment = choice.key),
            ),
        ]),
      ],
      if (price.amount > 0) ...[
        const Divider(),
        const Text('Customer sees'),
        MakeupPriceSummary(price: price),
      ],
    ]);
  }
}

class MakeupPriceSummary extends StatelessWidget {
  const MakeupPriceSummary({super.key, required this.price});
  final MakeupPrice price;

  @override
  Widget build(BuildContext context) {
    final bold = Theme.of(context)
        .textTheme
        .titleMedium
        ?.copyWith(fontWeight: FontWeight.bold, color: businessAccent(context));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (price.discountPct > 0)
              Text(makeupMoney(price.listPrice),
                  style:
                      const TextStyle(decoration: TextDecoration.lineThrough)),
            Text(makeupMoney(price.amount), style: bold),
            if (price.discountPct > 0)
              Text('−${price.discountPct}%', style: bold),
          ]),
      if (price.gstTreatment != 'Not Applicable')
        Text(price.gstTreatment == 'Included'
            ? 'GST included'
            : 'GST additional (as applicable)'),
    ]);
  }
}
