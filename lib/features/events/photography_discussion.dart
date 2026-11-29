import 'package:flutter/material.dart';

import '../messages/chat_thread_screen.dart';

Future<void> openPhotographyDiscussion(
  BuildContext context,
  Map discussion, {
  required String fallbackName,
}) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ChatThreadScreen(
          otherUserId: discussion['userId'] as String,
          otherUserName: discussion['name'] as String? ?? fallbackName,
        ),
      ),
    );
