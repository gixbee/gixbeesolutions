import 'package:flutter/material.dart';

/// Silver Hiring Coin graphic used wherever wallet/package prices show coins.
class HiringCoinIcon extends StatelessWidget {
  const HiringCoinIcon({super.key, this.size = 20});

  static const assetPath = 'assets/images/hiring_coin.jpg';

  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: Image.asset(
        assetPath,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => Icon(
          Icons.monetization_on,
          size: size,
          color: const Color(0xFFC0C0C0),
        ),
      ),
    );
  }
}
