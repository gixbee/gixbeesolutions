import 'dart:async';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../core/config/app_config.dart';

final socketServiceProvider = Provider((ref) => SocketService());

class SocketService {
  io.Socket? _socket;
  StreamSubscription<Position>? _locationStreamSub;
  String? _streamJobId;
  DateTime? _lastPresenceEmit;

  // Broadcast controllers — must survive logout/re-login. disconnect() must
  // NOT close them permanently (that killed realtime until app restart).
  StreamController<Map<String, dynamic>> _notificationController =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamController<bool> _connectionController =
      StreamController<bool>.broadcast();
  StreamController<Map<String, dynamic>> _messageController =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamController<Map<String, dynamic>> _voiceCallController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get notifications =>
      _notificationController.stream;

  /// Emits whenever the socket connects (`true`) or drops (`false`).
  /// Used by booking status polling to slow/fast the HTTP fallback.
  Stream<bool> get connectionChanges => _connectionController.stream;

  Stream<Map<String, dynamic>> get messages => _messageController.stream;

  final _chatStatus = StreamController<String>.broadcast();
  Stream<String> get chatStatus => _chatStatus.stream;

  // Receipts tell the sender to reload a thread. They are not new messages
  // and must never trigger a delivery acknowledgement in return.
  final _jobChatReceipts = StreamController<String>.broadcast();
  Stream<String> get jobChatReceipts => _jobChatReceipts.stream;
  static final _jobId = RegExp(r'^[a-zA-Z0-9_-]+$');

  StreamSubscription<Map<String, dynamic>> listenForJobDeliveries({
    required String? Function() currentUserId,
    required Future<void> Function(String jobChatId, String messageId) acknowledge,
  }) {
    return messages.listen((event) async {
      final chatId = event['jobChatId'];
      final messageId = event['id'];
      final sender = event['senderId'];
      final recipient = event['recipientId'];
      if (chatId is! String ||
          !_jobId.hasMatch(chatId) ||
          messageId is! String ||
          !_jobId.hasMatch(messageId) ||
          sender is! String ||
          sender.isEmpty ||
          recipient is! String ||
          recipient.isEmpty ||
          sender == recipient ||
          recipient != currentUserId()) {
        return;
      }
      try {
        await acknowledge(chatId, messageId);
      } catch (_) {
        // A later thread read also confirms delivery. Never retry an old
        // account's receipt after logout or a change of session.
      }
    });
  }

  /// WebRTC voice signaling: invite / accept / reject / hangup / signal.
  Stream<Map<String, dynamic>> get voiceCalls => _voiceCallController.stream;

  /// User id used to (re)join the personal chat room after every connect.
  String? _userId;

  /// Active Instant Help / booking room — re-joined on every (re)connect so
  /// the customer keeps receiving `locationUpdated` after a socket blip.
  String? _activeJobId;

  /// True after we emit joinUserRoom while connected (cleared on disconnect).
  bool _userRoomJoined = false;

  /// Customer tracking-screen callback for live worker GPS.
  void Function(Map<String, dynamic>)? _locationUpdatedCallback;

  io.Socket? get socket => _socket;
  bool get isConnected => _socket?.connected ?? false;

  /// Connected AND personal room joined — safe to back off HTTP status polls.
  bool get isLiveForPolling =>
      isConnected && _userId != null && _userRoomJoined;

  void _ensureControllersOpen() {
    if (_notificationController.isClosed) {
      _notificationController =
          StreamController<Map<String, dynamic>>.broadcast();
    }
    if (_connectionController.isClosed) {
      _connectionController = StreamController<bool>.broadcast();
    }
    if (_messageController.isClosed) {
      _messageController = StreamController<Map<String, dynamic>>.broadcast();
    }
    if (_voiceCallController.isClosed) {
      _voiceCallController =
          StreamController<Map<String, dynamic>>.broadcast();
    }
  }

  /// Join the personal room `user_<id>` so the server can push chat messages.
  /// Safe to call before connect — the id is cached and re-sent on (re)connect.
  void joinUserRoom(String userId) {
    _userId = userId;
    if (isConnected) {
      _socket!.emit('joinUserRoom', {'userId': userId});
      _userRoomJoined = true;
    }
  }

  void connect(String token) {
    _ensureControllersOpen();
    // Replace any prior socket (e.g. re-login without process kill).
    if (_socket != null) {
      try {
        _socket!.disconnect();
        _socket!.dispose();
      } catch (_) {}
      _socket = null;
    }
    _userRoomJoined = false;

    _socket = io.io(
      AppConfig.socketUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuth({'token': token})
          .enableForceNew()
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionAttempts(10)
          .setReconnectionDelay(2000)
          .setReconnectionDelayMax(10000)
          .build(),
    );

    _socket!.onConnect((_) {
      debugPrint('[Socket] Connected');
      if (!_connectionController.isClosed) {
        _connectionController.add(true);
      }
      // Re-join personal + job rooms after every (re)connect.
      if (_userId != null) {
        _socket!.emit('joinUserRoom', {'userId': _userId});
        _userRoomJoined = true;
      } else {
        // The server resolves this room from the JWT. Suspended users have
        // no profile payload but still need the reinstatement signal.
        _socket!.emit('joinUserRoom', const <String, dynamic>{});
      }
      if (_activeJobId != null) {
        _socket!.emit('joinJobRoom', {'jobId': _activeJobId});
        debugPrint('[Socket] Re-joined job room $_activeJobId');
      }
      _bindLocationUpdatedListener();
    });

    // ── Incoming chat messages (recipient receives) ───────────
    _socket!.on('chat_status', (data) {
      if (data is Map && data['userId'] is String) {
        _chatStatus.add(data['userId'] as String);
      }
    });
    _socket!.on('job_chat_receipt', (data) {
      final chatId = data is Map ? data['jobChatId'] : null;
      if (chatId is String && _jobId.hasMatch(chatId)) {
        _jobChatReceipts.add(chatId);
      }
    });
    _socket!.on('new_message', (data) {
      debugPrint('[Socket] new_message received');
      if (data is Map && !_messageController.isClosed) {
        _messageController.add(Map<String, dynamic>.from(data));
      }
    });

    _socket!.onDisconnect((_) {
      debugPrint('[Socket] Disconnected');
      _userRoomJoined = false;
      if (!_connectionController.isClosed) {
        _connectionController.add(false);
      }
    });

    _socket!.onConnectError((data) {
      debugPrint('[Socket] Connection error: $data');
      _userRoomJoined = false;
    });

    _socket!.onReconnect((_) {
      debugPrint('[Socket] Reconnected');
      if (!_connectionController.isClosed) {
        _connectionController.add(true);
      }
    });

    _socket!.on('access_changed', (_) {
      if (!_notificationController.isClosed) {
        _notificationController.add({'_event': 'access_changed'});
      }
    });

    _socket!.on('business_status', (data) {
      if (!_notificationController.isClosed) {
        _notificationController.add({
          '_event': 'business_status',
          if (data is Map && data['businessId'] is String)
            'businessId': data['businessId'],
        });
      }
    });

    _socket!.on('hiring_offer', (data) {
      if (!_notificationController.isClosed && data is Map) {
        _notificationController.add({
          '_event': 'hiring_offer',
          'requestId': data['requestId'],
          'closed': data['closed'] == true,
        });
      }
    });

    _socket!.on('hiring_request', (data) {
      if (!_notificationController.isClosed && data is Map) {
        _notificationController.add({
          '_event': 'hiring_request',
          'requestId': data['requestId'],
        });
      }
    });

    _socket!.on('hiring_application', (_) {
      if (!_notificationController.isClosed) {
        _notificationController.add({'_event': 'hiring_application'});
      }
    });

    _socket!.on('worker_job_access', (data) {
      if (!_notificationController.isClosed && data is Map) {
        _notificationController.add({
          ...Map<String, dynamic>.from(data),
          '_event': 'worker_job_access',
        });
      }
    });

    // ── Incoming booking events (worker receives) ─────────────
    _socket!.on('new_booking_request', (data) {
      debugPrint('[Socket] new_booking_request received');
      if (!_notificationController.isClosed) {
        _notificationController.add({
          ...Map<String, dynamic>.from(data as Map),
          '_event': 'new_booking_request',
        });
      }
    });

    _socket!.on('booking_accepted', (data) {
      debugPrint('[Socket] booking_accepted received');
      if (!_notificationController.isClosed) {
        _notificationController.add({
          ...Map<String, dynamic>.from(data as Map),
          '_event': 'booking_accepted',
        });
      }
    });

    _socket!.on('booking_cancelled', (data) {
      debugPrint('[Socket] booking_cancelled received');
      if (!_notificationController.isClosed) {
        _notificationController.add({
          ...Map<String, dynamic>.from(data as Map),
          '_event': 'booking_cancelled',
        });
      }
    });

    _socket!.on('booking_status_update', (data) {
      debugPrint('[Socket] booking_status_update received');
      if (!_notificationController.isClosed) {
        _notificationController.add({
          ...Map<String, dynamic>.from(data as Map),
          '_event': 'booking_status_update',
        });
      }
    });

    // Broadcast Instant Help: nobody accepted the first 90s wave, so the
    // backend widened the search and (maybe) notified more pros. The waiting
    // screen uses this to EXTEND its countdown instead of showing "no
    // workers" while the second wave is still running.
    _socket!.on('booking_search_expanded', (data) {
      debugPrint('[Socket] booking_search_expanded received');
      if (!_notificationController.isClosed) {
        _notificationController.add({
          ...Map<String, dynamic>.from(data as Map),
          '_event': 'booking_search_expanded',
        });
      }
    });

    void bindVoice(String event) {
      _socket!.on(event, (data) {
        debugPrint('[Socket] $event received');
        if (!_voiceCallController.isClosed) {
          _voiceCallController.add({
            ...Map<String, dynamic>.from(data as Map),
            '_event': event,
          });
        }
      });
    }

    bindVoice('voice_call_invite');
    bindVoice('voice_call_accept');
    bindVoice('voice_call_reject');
    bindVoice('voice_call_hangup');
    bindVoice('voice_call_signal');

    _bindLocationUpdatedListener();
  }

  // ── Outgoing events ──────────────────────────────────────────

  void updateLocation(String userId, double lat, double lng, {String? jobId}) {
    if (isConnected) {
      _socket!.emit('updateLocation', {
        'userId': userId,
        'lat': lat,
        'lng': lng,
        if (jobId != null) 'jobId': jobId,
      });
    }
  }

  /// Join `job_<id>` so this client receives worker `locationUpdated` events.
  /// Safe before connect — job id is cached and emitted on (re)connect.
  void joinJobRoom(String jobId) {
    _activeJobId = jobId;
    if (isConnected) {
      _socket!.emit('joinJobRoom', {'jobId': jobId});
    } else {
      debugPrint('[Socket] joinJobRoom queued until connect: $jobId');
    }
  }

  /// Leave the active job room (call from tracking screen dispose).
  void leaveJobRoom([String? jobId]) {
    final id = jobId ?? _activeJobId;
    if (id == null) return;
    if (isConnected) {
      _socket!.emit('leaveJobRoom', {'jobId': id});
    }
    if (_activeJobId == id) _activeJobId = null;
    if (_streamJobId == id) stopLocationStream();
  }

  void onLocationUpdated(Function(Map<String, dynamic>) callback) {
    // AUDIT FIX: remove any previous handler first — screens registered a new
    // callback on every initState with no matching off(), so reopening the
    // tracking screen stacked duplicate listeners (each firing setState).
    _locationUpdatedCallback = callback;
    _bindLocationUpdatedListener();
  }

  void _bindLocationUpdatedListener() {
    _socket?.off('locationUpdated');
    final cb = _locationUpdatedCallback;
    if (cb == null || _socket == null) return;
    _socket!.on('locationUpdated', (data) {
      if (data is Map) {
        cb(Map<String, dynamic>.from(data));
      }
    });
  }

  /// Unsubscribe from location updates — call from the tracking screen's
  /// dispose so a dead State's setState is never invoked.
  void offLocationUpdated() {
    _locationUpdatedCallback = null;
    _socket?.off('locationUpdated');
  }

  // ── WebRTC voice signaling ───────────────────────────────────

  /// Always resolves to a map so the caller can tell "server said no" from
  /// "nothing came back" — a null return used to leave the call UI hanging.
  Future<Map<String, dynamic>> emitVoiceCallInvite({
    required String bookingId,
    required String callerName,
  }) async {
    if (!isConnected) {
      return {'ok': false, 'error': 'You are offline. Check your connection.'};
    }
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck(
      'voice_call_invite',
      {'bookingId': bookingId, 'callerName': callerName},
      ack: (dynamic data) {
        if (completer.isCompleted) return;
        if (data is Map) {
          completer.complete(Map<String, dynamic>.from(data));
        } else {
          completer.complete({'ok': false, 'error': 'Call server unavailable'});
        }
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () =>
          {'ok': false, 'error': 'Call server did not respond in time'},
    );
  }

  Future<void> emitVoiceCallAccept({
    required String bookingId,
    String? callId,
  }) async {
    if (!isConnected) return;
    _socket!.emit('voice_call_accept', {
      'bookingId': bookingId,
      if (callId != null) 'callId': callId,
    });
  }

  void emitVoiceCallReject({required String bookingId, String? callId}) {
    if (!isConnected) return;
    _socket!.emit('voice_call_reject', {
      'bookingId': bookingId,
      if (callId != null) 'callId': callId,
    });
  }

  void emitVoiceCallHangup({required String bookingId, String? callId}) {
    if (!isConnected) return;
    _socket!.emit('voice_call_hangup', {
      'bookingId': bookingId,
      if (callId != null) 'callId': callId,
    });
  }

  void emitVoiceCallSignal({
    required String bookingId,
    String? callId,
    required Map<String, dynamic> signal,
  }) {
    if (!isConnected) return;
    _socket!.emit('voice_call_signal', {
      'bookingId': bookingId,
      if (callId != null) 'callId': callId,
      'signal': signal,
    });
  }

  // ── Worker-side: stream GPS to the job room ─────────────────

  /// Starts streaming the worker's GPS while Go Live is on (no job room).
  /// Instant Help matching requires Redis location — without this, live
  /// workers are never notified.
  ///
  /// BATTERY-SAVER profile: while merely live (nobody is watching a map),
  /// medium accuracy keeps the GPS chip mostly off — network/cell fixes are
  /// plenty for dispatch matching — and a 100 m movement gate plus a 30 s
  /// time gate cap the emit rate. The tight high-accuracy stream in
  /// [startLocationStream] runs only during an ACTIVE job, when a customer
  /// is actually tracking the pin. A pro live for an 8-hour shift should
  /// end the day with a working phone.
  void startLivePresenceStream(String userId) {
    stopLocationStream();
    debugPrint('[Socket] Starting live presence stream (battery-saver)');
    _lastPresenceEmit = null;
    _locationStreamSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.medium,
        distanceFilter: 100,
      ),
    ).listen(
      (position) {
        final now = DateTime.now();
        if (_lastPresenceEmit != null &&
            now.difference(_lastPresenceEmit!).inSeconds < 30) {
          return; // time gate: at most one presence emit per 30 s
        }
        _lastPresenceEmit = now;
        updateLocation(userId, position.latitude, position.longitude);
      },
      onError: (e) {
        debugPrint('[Socket] Live presence stream error: $e');
      },
    );
  }

  /// Starts streaming the worker's GPS location to the booking's Socket.IO room.
  /// Call after accepting a booking. Emits `updateLocation` every ~5 seconds.
  void startLocationStream(String userId, String jobId) {
    stopLocationStream();
    _streamJobId = jobId;
    // Ensure the worker is also in the job room (harmless if already joined).
    joinJobRoom(jobId);

    debugPrint('[Socket] Starting location stream for job $jobId');

    _locationStreamSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10, // Only emit if moved 10+ meters
      ),
    ).listen(
      (position) {
        updateLocation(userId, position.latitude, position.longitude, jobId: jobId);

      },
      onError: (e) {
        debugPrint('[Socket] Location stream error: $e');
      },
    );
  }

  /// Stops the worker's GPS streaming.
  void stopLocationStream() {
    _streamJobId = null;
    _locationStreamSub?.cancel();
    _locationStreamSub = null;
    debugPrint('[Socket] Location stream stopped');
  }

  /// Tear down the socket without closing stream controllers so a later
  /// [connect] / re-login keeps working in the same process.
  void disconnect() {
    stopLocationStream();
    _userId = null;
    _activeJobId = null;
    _locationUpdatedCallback = null;
    _userRoomJoined = false;
    try {
      _socket?.disconnect();
      _socket?.dispose();
    } catch (_) {}
    _socket = null;
    if (!_connectionController.isClosed) {
      _connectionController.add(false);
    }
  }

  /// After Dio silent JWT refresh — reconnect with the new access token so
  /// guarded handlers (`joinUserRoom`) keep working.
  void reconnectWithToken(String token) {
    // connect replaces only the transport and rejoins the current rooms.
    // The active stream continues to emit through the replacement socket.
    connect(token);
  }
}
