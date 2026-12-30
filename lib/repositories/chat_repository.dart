import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_repository.dart'; // dioProvider

final chatRepositoryProvider = Provider((ref) {
  return ChatRepository(ref.watch(dioProvider));
});

/// A one-shot deadline, also valid on web where a single setTimeout cannot
/// exceed 2^31 - 1 ms. Never poll the API to check the remaining time.
class ChatExpiry {
  Timer? _timer;
  DateTime? _deadline;

  bool get hasExpired =>
      _deadline != null && !_deadline!.isAfter(DateTime.now());

  void schedule(DateTime deadline, void Function() expire,
      {bool fixed = false}) {
    if (_timer?.isActive == true &&
        (_deadline == deadline || fixed && _deadline!.isBefore(deadline))) {
      return;
    }
    _timer?.cancel();
    _deadline = deadline;
    const maxDelay = Duration(days: 24);
    void arm() {
      final remaining = deadline.difference(DateTime.now());
      _timer = remaining > maxDelay
          ? Timer(maxDelay, arm)
          : Timer(remaining, expire);
    }

    arm();
  }

  void cancel() => _timer?.cancel();
}

/// Inbox list — invalidate after sending or receiving a message.
final conversationsProvider =
    FutureProvider.autoDispose<List<ChatConversation>>((ref) async {
  return ref.watch(chatRepositoryProvider).getConversations();
});

/// Thread with a specific user.
final threadProvider = FutureProvider.autoDispose
    .family<List<ChatMessage>, String>((ref, userId) async {
  return ref.watch(chatRepositoryProvider).getThread(userId);
});

class ChatConversation {
  final String? jobChatId;
  final String? position;
  final DateTime? expiresOnDevice;
  final String userId;
  final String name;
  final String phoneNumber;
  final String lastMessage;
  final DateTime lastAt;
  final int unread;

  ChatConversation({
    this.jobChatId,
    this.position,
    this.expiresOnDevice,
    required this.userId,
    required this.name,
    required this.phoneNumber,
    required this.lastMessage,
    required this.lastAt,
    required this.unread,
  });

  factory ChatConversation.fromMap(Map<String, dynamic> m,
      {DateTime? requestedAt}) {
    final jobChatId = m['jobChatId']?.toString();
    final deadline = DateTime.tryParse(m['deleteAt']?.toString() ?? '');
    final serverTime = DateTime.tryParse(m['serverTime']?.toString() ?? '');
    return ChatConversation(
      jobChatId: jobChatId,
      position: m['position']?.toString(),
      expiresOnDevice:
          serverTime != null && requestedAt != null && deadline != null
              ? requestedAt.add(deadline.difference(serverTime))
              : deadline,
      userId: m['userId']?.toString() ?? '',
      name: (m['name'] ?? 'Gixbee user').toString(),
      phoneNumber: jobChatId == null ? (m['phoneNumber'] ?? '').toString() : '',
      lastMessage: (m['lastMessage'] ?? '').toString(),
      lastAt:
          DateTime.tryParse(m['lastAt']?.toString() ?? '') ?? DateTime.now(),
      unread: (m['unread'] is num) ? (m['unread'] as num).toInt() : 0,
    );
  }
}

class ChatMessage {
  final String? jobChatId;
  final String id;
  final String body;
  final String? bookingId;
  final bool isRead;
  final bool isDelivered;
  final DateTime createdAt;
  final String senderId;
  final String recipientId;

  ChatMessage({
    this.jobChatId,
    required this.id,
    required this.body,
    required this.bookingId,
    required this.isRead,
    this.isDelivered = false,
    required this.createdAt,
    required this.senderId,
    required this.recipientId,
  });

  factory ChatMessage.fromMap(Map<String, dynamic> m) => ChatMessage(
        jobChatId: m['jobChatId']?.toString(),
        id: m['id']?.toString() ?? '',
        body: (m['body'] ?? '').toString(),
        bookingId: m['bookingId']?.toString(),
        isRead: m['isRead'] == true,
        isDelivered: m['isDelivered'] == true || m['isRead'] == true,
        createdAt: DateTime.tryParse(m['createdAt']?.toString() ?? '') ??
            DateTime.now(),
        senderId: m['senderId']?.toString() ?? '',
        recipientId: m['recipientId']?.toString() ?? '',
      );
}

/// The hiring record defines the lifetime of the conversation. Sending a
/// message never changes these timestamps, even if the device clock is wrong.
class JobChat {
  final String id;
  final String employerId;
  final String candidateId;
  final String employerName;
  final String candidateName;
  final String? candidatePhotoUrl;
  final String position;
  final bool verifiedEmployer;
  final bool blocked;
  final bool blockedByMe;
  final bool canSend;
  final DateTime acceptedAt;
  final DateTime deleteAt;
  final DateTime serverTime;
  final List<ChatMessage> messages;

  JobChat.fromMap(Map<String, dynamic> m)
      : id = m['jobChatId'] as String,
        employerId = m['employerId'] as String,
        candidateId = m['candidateId'] as String,
        employerName = (m['employerName'] as String?)?.trim() ?? '',
        candidateName = (m['candidateName'] as String?)?.trim() ?? '',
        candidatePhotoUrl = m['candidatePhotoUrl'] as String?,
        position = m['position'] as String,
        verifiedEmployer = m['verifiedEmployer'] == true,
        blocked = m['blocked'] == true,
        blockedByMe = m['blockedByMe'] == true,
        canSend = m['canSend'] == true && m['blocked'] != true,
        acceptedAt = DateTime.parse(m['acceptedAt'] as String),
        deleteAt = DateTime.parse(m['deleteAt'] as String),
        serverTime = DateTime.parse(m['serverTime'] as String),
        messages = (m['messages'] as List)
            .map((e) => ChatMessage.fromMap(Map<String, dynamic>.from(e)))
            .where((msg) =>
                msg.jobChatId == m['jobChatId'] &&
                ((msg.senderId == m['candidateId'] &&
                        msg.recipientId == m['employerId']) ||
                    (msg.senderId == m['employerId'] &&
                        msg.recipientId == m['candidateId'])))
            .toList()
          ..sort((a, b) {
            final timestamp = a.createdAt.compareTo(b.createdAt);
            return timestamp == 0 ? a.id.compareTo(b.id) : timestamp;
          });

  String peerName({required bool asEmployer}) {
    final name = asEmployer ? candidateName : employerName;
    return name.isNotEmpty ? name : (asEmployer ? 'Candidate' : 'Employer');
  }

  String? peerOf(String? userId) => userId == candidateId
      ? employerId
      : userId == employerId
          ? candidateId
          : null;
}

typedef BlockedChatUser = ({String userId, String name, DateTime blockedAt});

class ChatRepository {
  final Dio _dio;
  ChatRepository(this._dio);

  Future<List<ChatConversation>> getConversations() async {
    final requestedAt = DateTime.now();
    final response = await _dio.get('/messages/conversations');
    return (response.data as List)
        .map((e) => ChatConversation.fromMap(Map<String, dynamic>.from(e),
            requestedAt: requestedAt))
        .toList();
  }

  Future<JobChat> getJobChat(String id) async {
    final response = await _dio.get('/messages/jobs/$id');
    return JobChat.fromMap(Map<String, dynamic>.from(response.data));
  }

  Future<void> acknowledgeJobDelivery(
      String jobChatId, String messageId) async {
    await _dio.post('/messages/jobs/$jobChatId/delivered',
        data: {'messageId': messageId});
  }

  Future<void> reportJobChat(String id, String reason, String details) async {
    await _dio.post('/messages/jobs/$id/report', data: {
      'reason': reason,
      if (details.trim().isNotEmpty) 'details': details.trim(),
    });
  }

  Future<void> setJobChatBlock(String id, bool blocked) async {
    await _dio.post('/messages/jobs/$id/block', data: {'blocked': blocked});
  }

  Future<List<BlockedChatUser>> getBlockedUsers() async {
    final response = await _dio.get<List<dynamic>>('/messages/blocks');
    return response.data!.map((row) {
      final name = (row['name'] as String?)?.trim() ?? '';
      return (
        userId: row['userId'] as String,
        name: name.isEmpty ? 'Gixbee user' : name,
        blockedAt: DateTime.parse(row['blockedAt'] as String).toLocal(),
      );
    }).toList();
  }

  Future<void> unblockUser(String userId) async {
    await _dio.delete('/messages/blocks/$userId');
  }

  Future<List<ChatMessage>> getThread(String userId) async {
    final response = await _dio.get('/messages/thread/$userId');
    return (response.data as List)
        .map((e) => ChatMessage.fromMap(Map<String, dynamic>.from(e)))
        .where((m) => m.jobChatId == null)
        .toList();
  }

  Future<ChatMessage> sendMessage({
    required String recipientId,
    required String body,
    String? bookingId,
    String? jobChatId,
    bool sharePhoneConfirmed = false,
  }) async {
    final response = await _dio.post('/messages', data: {
      'recipientId': recipientId,
      'body': body,
      if (bookingId != null) 'bookingId': bookingId,
      if (jobChatId != null) 'jobChatId': jobChatId,
      if (sharePhoneConfirmed) 'sharePhoneConfirmed': true,
    });
    return ChatMessage.fromMap(Map<String, dynamic>.from(response.data));
  }
}
