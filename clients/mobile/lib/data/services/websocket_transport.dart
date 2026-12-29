import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

class TransportClosedEvent {
  const TransportClosedEvent({this.code, this.reason, this.error});

  final int? code;
  final String? reason;
  final String? error;
}

class TransportException implements Exception {
  const TransportException(this.message, {this.httpStatus});

  final String message;
  final int? httpStatus;

  @override
  String toString() => 'TransportException: $message';
}

/// Abstract transport seam so `SessionRepository` runs identically against
/// real `dart:io` `WebSocket` connections and deterministic unit-test fakes.
abstract interface class FreefallWebSocketTransport {
  Stream<Object> get messages;
  Future<void> get closed;
  int? get closeCode;
  String? get closeReason;
  bool get isOpen;

  Future<void> connect(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  });

  void sendText(String payload);
  void sendBinary(Uint8List payload);
  Future<void> close({
    int code = WebSocketStatus.normalClosure,
    String reason = '',
  });
}

class DartIoWebSocketTransport implements FreefallWebSocketTransport {
  WebSocket? _socket;
  final StreamController<Object> _messages = StreamController<Object>.broadcast();
  Completer<void> _closed = Completer<void>();
  StreamSubscription<Object?>? _subscription;
  int? _closeCode;
  String? _closeReason;

  @override
  Stream<Object> get messages => _messages.stream;

  @override
  Future<void> get closed => _closed.future;

  @override
  int? get closeCode => _closeCode ?? _socket?.closeCode;

  @override
  String? get closeReason => _closeReason ?? _socket?.closeReason;

  @override
  bool get isOpen => _socket != null && _socket!.readyState == WebSocket.open;

  @override
  Future<void> connect(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    await close();
    _closed = Completer<void>();
    _closeCode = null;
    _closeReason = null;

    final WebSocket socket;
    try {
      socket = await WebSocket.connect(
        uri.toString(),
        headers: headers,
      ).timeout(timeout);
    } on TimeoutException {
      throw TransportException(
        'Connection timed out after ${timeout.inSeconds}s.',
      );
    } on WebSocketException catch (e) {
      final msg = e.message;
      var status = _extractHttpStatus(msg);
      // dart:io WebSocket.connect omits the HTTP status code on rejected upgrades.
      if (status == null && msg.contains('was not upgraded to websocket')) {
        status = await _probeHttpStatus(uri, headers, timeout);
      }
      if (status == 401) {
        throw const TransportException(
          'Authentication rejected (HTTP 401). Check your FREEFALL_MCP_TOKEN.',
          httpStatus: 401,
        );
      }
      if (status == 403) {
        throw const TransportException(
          'Connection forbidden (HTTP 403). Check server origin/auth policy.',
          httpStatus: 403,
        );
      }
      throw TransportException(
        status != null ? 'WebSocket upgrade rejected (HTTP $status).' : msg,
        httpStatus: status,
      );
    } on HandshakeException catch (e) {
      throw TransportException('TLS handshake failed: ${e.message}');
    } on SocketException catch (e) {
      throw TransportException('Network error: ${e.message}');
    }

    socket.pingInterval = const Duration(seconds: 20);
    _socket = socket;

    _subscription = socket.listen(
      (event) {
        if (event is String) {
          _messages.add(event);
        } else if (event is Uint8List) {
          _messages.add(event);
        } else if (event is List<int>) {
          _messages.add(Uint8List.fromList(event));
        }
      },
      onError: (Object err) {
        if (!_closed.isCompleted) {
          _closeReason = err.toString();
          _closed.complete();
        }
      },
      onDone: () {
        _closeCode = socket.closeCode;
        _closeReason = socket.closeReason;
        _socket = null;
        if (!_closed.isCompleted) {
          _closed.complete();
        }
      },
      cancelOnError: false,
    );
  }

  int? _extractHttpStatus(String message) {
    final statusMatch = RegExp(r'HTTP status code:\s*(\d{3})').firstMatch(message);
    return statusMatch != null ? int.tryParse(statusMatch.group(1)!) : null;
  }

  Future<int?> _probeHttpStatus(
    Uri wsUri,
    Map<String, String> headers,
    Duration timeout,
  ) async {
    final httpScheme = wsUri.scheme.toLowerCase() == 'wss' ? 'https' : 'http';
    final httpUri = wsUri.replace(scheme: httpScheme);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(httpUri).timeout(timeout);
      headers.forEach(req.headers.set);
      req.headers.set('Connection', 'Upgrade');
      req.headers.set('Upgrade', 'websocket');
      req.headers.set('Sec-WebSocket-Version', '13');
      req.headers.set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==');
      final res = await req.close().timeout(timeout);
      final code = res.statusCode;
      await res.drain<void>();
      return code;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @override
  void sendText(String payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) {
      throw const TransportException('WebSocket is not connected.');
    }
    socket.add(payload);
  }

  @override
  void sendBinary(Uint8List payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) {
      throw const TransportException('WebSocket is not connected.');
    }
    socket.add(payload);
  }

  @override
  Future<void> close({
    int code = WebSocketStatus.normalClosure,
    String reason = '',
  }) async {
    final socket = _socket;
    _socket = null;
    await _subscription?.cancel();
    _subscription = null;
    if (socket != null) {
      try {
        await socket.close(code, reason);
      } catch (_) {
        // Closing an already-broken socket should not mask the caller's flow.
      }
      _closeCode = socket.closeCode ?? code;
      _closeReason = socket.closeReason ?? reason;
    }
    if (!_closed.isCompleted) {
      _closed.complete();
    }
  }

  Future<void> dispose() async {
    await close();
    await _messages.close();
  }
}
