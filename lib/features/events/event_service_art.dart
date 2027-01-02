import 'package:flutter/material.dart';

/// Decorative artwork supplied with the event hub. A single shared asset
/// contains six square photos in a three-column, two-row grid.
class EventServiceArt extends StatelessWidget {
  const EventServiceArt(this.name, {super.key});

  final String name;

  static const _tiles = {
    'hall': Alignment.topLeft,
    'catering': Alignment.topCenter,
    'photography': Alignment.topRight,
    'decoration': Alignment.bottomLeft,
    'makeup': Alignment.bottomCenter,
    'rental': Alignment.bottomRight,
  };

  @override
  Widget build(BuildContext context) {
    if (name == 'search') {
      return Image.asset(
        'assets/images/hall_search.png',
        fit: BoxFit.cover,
        alignment: Alignment.centerLeft,
        cacheWidth: 768,
        excludeFromSemantics: true,
      );
    }
    return FittedBox(
      fit: BoxFit.cover,
      alignment: name == 'hall' ? Alignment.centerLeft : Alignment.center,
      clipBehavior: Clip.hardEdge,
      child: SizedBox.square(
        dimension: 512,
        child: ClipRect(
          child: FractionallySizedBox(
            widthFactor: 3,
            heightFactor: 2,
            alignment: _tiles[name]!,
            child: Image.asset('assets/images/event_services.webp',
                fit: BoxFit.fill, excludeFromSemantics: true),
          ),
        ),
      ),
    );
  }
}
