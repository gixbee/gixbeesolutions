import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/repositories/chat_repository.dart';
import 'package:gixbee/services/socket_service.dart';

class _Socket extends SocketService {
  final incoming = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get messages => incoming.stream;
}

void main() {
  const event = {
    'jobChatId': 'job-42',
    'id': 'message-1',
    'senderId': 'candidate',
    'recipientId': 'employer',
  };

  test(
      'only the signed-in recipient confirms delivery without reading a thread',
      () async {
    final socket = _Socket();
    addTearDown(socket.incoming.close);
    final dio = Dio();
    final requests = <RequestOptions>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options);
      handler.resolve(Response(requestOptions: options, statusCode: 204));
    }));
    String? userId = 'employer';
    final sub = socket.listenForJobDeliveries(
      currentUserId: () => userId,
      acknowledge: ChatRepository(dio).acknowledgeJobDelivery,
    );
    socket.incoming
      ..add({...event}..remove('jobChatId'))
      ..add({...event}..remove('recipientId'))
      ..add({...event, 'id': ''})
      ..add({...event, 'id': 1})
      ..add({...event, 'jobChatId': '../other'})
      ..add({...event, 'recipientId': 'another-user'})
      ..add({...event, 'senderId': 'employer'})
      ..add(event);
    await pumpEventQueue();
    expect(requests.single.method, 'POST');
    expect(requests.single.path, '/messages/jobs/job-42/delivered');
    expect(requests.single.data, {'messageId': 'message-1'});

    socket.incoming.add({...event, 'id': 'queued-before-logout'});
    userId = null;
    await pumpEventQueue();
    userId = 'candidate';
    socket.incoming
      ..add({...event, 'id': 'previous-session'})
      ..add({
        ...event,
        'id': 'message-2',
        'recipientId': 'candidate',
        'senderId': 'employer',
      });
    await pumpEventQueue();
    expect(requests, hasLength(2));
    expect(requests.last.data, {'messageId': 'message-2'});
    await sub.cancel();
    expect(socket.incoming.hasListener, isFalse);
  });

  test('a missed receipt does not replay or interrupt later messages',
      () async {
    final socket = _Socket();
    addTearDown(socket.incoming.close);
    final sent = <String>[];
    final sub = socket.listenForJobDeliveries(
      currentUserId: () => 'employer',
      acknowledge: (chatId, messageId) async {
        sent.add(messageId);
        if (sent.length == 1) throw StateError('Disconnected');
      },
    );
    socket.incoming
      ..add(event)
      ..add({...event, 'id': 'message-2'});
    await pumpEventQueue();
    expect(sent, ['message-1', 'message-2']);
    await sub.cancel();
  });
}
