import 'package:flutter/material.dart';

import '../../theme.dart';
import 'pro_job_steps.dart';

const alternativeProIds = {
  'PAN': 'PAN Card',
  'DRIVING_LICENCE': 'Driving Licence',
  'VOTER_ID': 'Voter ID',
};

class ProVerification extends StatelessWidget {
  const ProVerification({
    super.key,
    required this.aadhaar,
    required this.aadhaarVerified,
    required this.alternative,
    required this.document,
    required this.onMethod,
    required this.onAlternative,
    required this.onUpload,
    required this.onRemove,
    required this.resubmitting,
  });

  final bool aadhaar;
  final bool aadhaarVerified;
  final bool resubmitting;
  final String? alternative;
  final ProDocument? document;
  final ValueChanged<bool> onMethod;
  final ValueChanged<String> onAlternative;
  final VoidCallback onUpload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    Widget method(bool isAadhaar, String title, String description) {
      final selected = isAadhaar == aadhaar;
      return Semantics(
        checked: selected,
        inMutuallyExclusiveGroup: true,
        child: InkWell(
          onTap: () => onMethod(isAadhaar),
          borderRadius: BorderRadius.circular(16),
          child: Ink(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
            decoration: BoxDecoration(
              color: selected ? context.gxSuccessSurface : context.gx.card,
              border: Border.all(
                  color: selected ? green : context.gx.border,
                  width: selected ? 1.6 : 1),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(children: [
              Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: selected ? green : context.gxMutedInk,
                  size: 22),
              const SizedBox(width: 10),
              Icon(isAadhaar ? Icons.fingerprint : Icons.badge_outlined,
                  size: 42, color: isAadhaar ? context.gxWarningInk : green),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 5),
                  Text(description,
                      style: TextStyle(color: context.gxMutedInk)),
                ],
              )),
            ]),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Verify Your Identity',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 25)),
      const SizedBox(height: 8),
      const Text(
          'Verify using Aadhaar or another valid government ID proof. Choose one option.'),
      const SizedBox(height: 18),
      method(
          true,
          'Aadhaar Verification',
          aadhaarVerified
              ? 'Use your previously verified Aadhaar.'
              : 'Upload a masked Aadhaar for review. Only the last four digits should be visible.'),
      const SizedBox(height: 12),
      method(false, 'ID Proof Verification',
          'Use your PAN Card, Driving Licence or Voter ID.'),
      const SizedBox(height: 16),
      if (!aadhaar) ...[
        DropdownButtonFormField<String>(
          initialValue: alternative,
          isExpanded: true,
          decoration: const InputDecoration(
              labelText: 'Government ID', border: OutlineInputBorder()),
          items: [
            for (final item in alternativeProIds.entries)
              DropdownMenuItem(value: item.key, child: Text(item.value)),
          ],
          onChanged: (value) {
            if (value != null) onAlternative(value);
          },
        ),
        const SizedBox(height: 12),
      ],
      if (!(aadhaar && aadhaarVerified) &&
          (aadhaar || alternative != null)) ...[
        if (document != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.description_outlined, color: green),
            title: Text(document!.name, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
                tooltip: 'Remove ID',
                onPressed: onRemove,
                icon: const Icon(Icons.close)),
          ),
        OutlinedButton.icon(
          onPressed: onUpload,
          style: OutlinedButton.styleFrom(
            foregroundColor: green,
            side: BorderSide(color: green),
          ),
          icon: const Icon(Icons.upload_file_outlined),
          label: Text(document == null
              ? aadhaar
                  ? 'Upload masked Aadhaar'
                  : 'Upload ID proof'
              : 'Replace ID proof'),
        ),
        const Text('PDF, JPG, PNG or WebP up to 5 MB',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
      ],
      const SizedBox(height: 16),
      Text(
          resubmitting
              ? 'New or changed jobs need review. Other approved jobs stay available. Changing your name or identity proof requires a new identity review.'
              : 'An admin will review your profile before you can go live. Your ID is private and is never shown to customers.',
          style: TextStyle(color: context.gxMutedInk)),
    ]);
  }
}

class ProReviewStatus extends StatelessWidget {
  const ProReviewStatus({super.key, required this.status, this.reason});
  final String status;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final rejected = status == 'REJECTED';
    final green = context.gxSuccessInk;
    return Column(children: [
      const SizedBox(height: 30),
      CircleAvatar(
        radius: 56,
        backgroundColor: context.gxSuccessSurface,
        child: Icon(
            rejected
                ? Icons.assignment_late_outlined
                : Icons.pending_actions_rounded,
            color: rejected ? context.gxWarningInk : green,
            size: 58),
      ),
      const SizedBox(height: 22),
      Text(rejected ? 'Changes required' : 'Pending Review',
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
      const SizedBox(height: 12),
      Text(
          rejected
              ? 'Your professional profile was not approved. Update your details and submit it again.'
              : 'Your professional profile has been submitted. Once an admin approves it, you can go live to receive work requests.',
          textAlign: TextAlign.center,
          style:
              TextStyle(fontSize: 16, height: 1.5, color: context.gxMutedInk)),
      if (rejected && reason != null && reason!.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 18),
            child: Text(reason!, textAlign: TextAlign.center)),
    ]);
  }
}
