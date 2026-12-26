import 'package:flutter/material.dart';

import '../../shared/media/profile_photo.dart';
import '../../theme.dart';

class ProProgress extends StatelessWidget {
  const ProProgress({super.key, required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    const names = ['Profile', 'Jobs', 'Details', 'Verify'];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < names.length; i++)
            Expanded(
              child: Column(children: [
                Row(children: [
                  Expanded(
                      child: Divider(
                    color: i == 0
                        ? Colors.transparent
                        : i < step
                            ? green
                            : context.gx.border,
                    thickness: 2,
                  )),
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: i < step ? green : context.gx.border,
                    foregroundColor:
                        i < step ? context.gx.card : context.gx.ink,
                    child: i + 1 < step
                        ? const Icon(Icons.check_rounded, size: 20)
                        : Text('${i + 1}',
                            style:
                                const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  Expanded(
                      child: Divider(
                    color: i == 3
                        ? Colors.transparent
                        : i + 1 < step
                            ? green
                            : context.gx.border,
                    thickness: 2,
                  )),
                ]),
                const SizedBox(height: 4),
                Text(names[i],
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: i < step ? green : null)),
              ]),
            ),
        ],
      ),
    );
  }
}

class ProLanding extends StatelessWidget {
  const ProLanding({super.key});

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 460;
      // Spread the artwork and checklist over taller phones without adding
      // fixed-height gaps to the landscape and small-screen layouts.
      final room =
          ((MediaQuery.sizeOf(context).height - 620) / 240).clamp(0.0, 1.0);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 10 + room * 44),
          Text('Work on Your Skills\nEarn Per Hour',
              style: TextStyle(
                  fontSize: (box.maxWidth * .105).clamp(26.0, 40.0),
                  letterSpacing: -1.1,
                  fontWeight: FontWeight.w900,
                  height: 1.12)),
          SizedBox(height: 18 + room * 8),
          Text(
              'Create your professional profile, get verified and receive job requests near you.',
              style: TextStyle(
                  color: context.gxMutedInk,
                  fontSize: wide ? 22 : 18 + room * 3,
                  height: 1.4)),
          SizedBox(height: 24 + room * 26),
          Stack(alignment: Alignment.bottomRight, children: [
            Positioned.fill(
              child: DecoratedBox(
                  decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(.5, 1.3),
                  radius: .9,
                  colors: [
                    green.withValues(alpha: .23),
                    green.withValues(alpha: 0)
                  ],
                ),
              )),
            ),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                  flex: 55,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final label in const [
                          'Choose your service',
                          'Add your skills',
                          'Set your hourly rate',
                          'Get verified',
                          'Go Live & start earning',
                        ])
                          Padding(
                              padding:
                                  EdgeInsets.symmetric(vertical: 10 + room * 7),
                              child: Row(children: [
                                Icon(Icons.check_circle_rounded,
                                    color: green, size: 22),
                                const SizedBox(width: 7),
                                Expanded(
                                    child: Text(label,
                                        style: TextStyle(
                                            fontSize: wide ? 18 : 15 + room * 2,
                                            fontWeight: FontWeight.w700))),
                              ])),
                      ],
                    ),
                  )),
              Expanded(
                  flex: 45,
                  child: ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.white, Colors.transparent],
                      stops: [.88, 1],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: Image.asset('assets/images/earn_hourly.png',
                        excludeFromSemantics: true, fit: BoxFit.contain),
                  )),
            ]),
          ]),
        ],
      );
    });
  }
}

class ProProfileDetails extends StatelessWidget {
  const ProProfileDetails({
    super.key,
    required this.name,
    required this.bio,
    required this.location,
    required this.photo,
    required this.onPhoto,
    required this.onLocation,
    required this.onChanged,
    required this.showErrors,
  });

  final TextEditingController name;
  final TextEditingController bio;
  final String location;
  final String? photo;
  final VoidCallback onPhoto;
  final VoidCallback onLocation;
  final VoidCallback onChanged;
  final bool showErrors;

  @override
  Widget build(BuildContext context) {
    final url = resolveProfileImageUrl(photo);
    final green = context.gxSuccessInk;
    final placeholder = Icon(Icons.person_outline, size: 66, color: green);
    Widget label(String text, {bool optional = false}) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 7),
          child: Text.rich(
              TextSpan(text: text, children: [
                if (optional)
                  const TextSpan(
                      text: ' (optional)',
                      style: TextStyle(fontWeight: FontWeight.w400))
                else
                  TextSpan(
                      text: ' *',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ]),
              style:
                  const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        );
    InputDecoration field(IconData icon, String hint, String? error) =>
        InputDecoration(
          prefixIcon: Icon(icon),
          hintText: hint,
          errorText: showErrors ? error : null,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
            child: InkWell(
          borderRadius: BorderRadius.circular(26),
          onTap: onPhoto,
          child: Column(children: [
            Stack(children: [
              CircleAvatar(
                  backgroundColor: context.gxSuccessSurface,
                  radius: 64,
                  child: url == null
                      ? placeholder
                      : ClipOval(
                          child: Image.network(url,
                              width: 128,
                              height: 128,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => placeholder))),
              Positioned(
                  bottom: 0,
                  right: 0,
                  child: CircleAvatar(
                    backgroundColor: context.gx.card,
                    radius: 23,
                    child: CircleAvatar(
                        backgroundColor: green,
                        child: Icon(Icons.camera_alt_rounded,
                            color: context.gx.card)),
                  )),
            ]),
            const SizedBox(height: 8),
            Text(url == null ? 'Add Profile Photo' : 'Change Profile Photo',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ]),
        )),
        label('Full Name'),
        TextField(
          controller: name,
          onChanged: (_) => onChanged(),
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.name],
          maxLength: 100,
          decoration: field(
                  Icons.person_outline,
                  'Enter your full name',
                  name.text.trim().isEmpty
                      ? 'Enter your full name.'
                      : name.text.trim().runes.length > 100
                          ? 'Keep your name within 100 characters.'
                          : null)
              .copyWith(counterText: ''),
        ),
        label('Location'),
        Semantics(
            button: true,
            child: InkWell(
              onTap: onLocation,
              child: InputDecorator(
                decoration: field(
                        Icons.location_on_outlined,
                        'Select location',
                        location.isEmpty
                            ? 'Select a location.'
                            : location.runes.length > 500
                                ? 'Choose a location within 500 characters.'
                                : null)
                    .copyWith(suffixIcon: const Icon(Icons.chevron_right)),
                child: Text(location.isEmpty ? 'Select location' : location),
              ),
            )),
        label('About You', optional: true),
        TextField(
          controller: bio,
          onChanged: (_) => onChanged(),
          minLines: 3,
          maxLines: 6,
          maxLength: 250,
          textCapitalization: TextCapitalization.sentences,
          decoration: field(
              Icons.edit_outlined,
              'Tell customers about your work and skills.',
              bio.text.trim().runes.length > 250
                  ? 'Keep this within 250 characters.'
                  : null),
        ),
      ],
    );
  }
}
