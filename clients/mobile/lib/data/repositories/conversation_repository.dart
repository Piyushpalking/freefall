import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../domain/models/app_models.dart';
import '../services/local_store_service.dart';

/// Manages local conversation history and incremental streaming message state.
class ConversationRepository extends ChangeNotifier {
  ConversationRepository({required this._localStore});

  static const String _storeKey = 'conversations';
  static const int maxConversations = 100;

  final LocalStoreService _localStore;

  List<Conversation> _conversations = const [];
  String? _activeId;
  String? _streamingMessageId;

  List<Conversation> get conversations => _conversations;
  String? get activeConversationId => _activeId;

  Conversation? get activeConversation {
    if (_conversations.isEmpty) return null;
    if (_activeId == null) return _conversations.first;
    for (final c in _conversations) {
      if (c.id == _activeId) return c;
    }
    return _conversations.first;
  }

  Future<void> load() async {
    final raw = await _localStore.readJson(_storeKey);
    final list = raw?['conversations'];
    if (list is List && list.isNotEmpty) {
      _conversations = List.unmodifiable(
        list
            .whereType<Map>()
            .map((e) => Conversation.fromJson(Map<String, Object?>.from(e)))
            .take(maxConversations)
            .toList(growable: false),
      );
      _activeId = raw?['activeId'] as String? ?? _conversations.first.id;
    } else {
      final first = _makeConversation();
      _conversations = List.unmodifiable([first]);
      _activeId = first.id;
    }
    notifyListeners();
  }

  Conversation ensureActive() {
    final current = activeConversation;
    if (current != null) return current;
    final created = _makeConversation();
    _conversations = List.unmodifiable([created]);
    _activeId = created.id;
    return created;
  }

  Future<Conversation> createConversation({String? title}) async {
    _streamingMessageId = null;
    final created = _makeConversation(title: title);
    _conversations = List.unmodifiable(
      [created, ..._conversations].take(maxConversations).toList(growable: false),
    );
    _activeId = created.id;
    await _persist();
    notifyListeners();
    return created;
  }

  Future<void> selectConversation(String id) async {
    if (!_conversations.any((c) => c.id == id)) return;
    _streamingMessageId = null;
    _activeId = id;
    await _persist();
    notifyListeners();
  }

  Future<void> renameConversation(String id, String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return;
    _conversations = List.unmodifiable(
      _conversations.map((c) {
        if (c.id == id) {
          return c.copyWith(title: clean, updatedAt: DateTime.now());
        }
        return c;
      }).toList(growable: false),
    );
    await _persist();
    notifyListeners();
  }

  Future<void> deleteConversation(String id) async {
    final remaining = _conversations.where((c) => c.id != id).toList();
    if (remaining.isEmpty) {
      final replacement = _makeConversation();
      _conversations = List.unmodifiable([replacement]);
      _activeId = replacement.id;
    } else {
      _conversations = List.unmodifiable(remaining);
      if (_activeId == id) {
        _activeId = remaining.first.id;
      }
    }
    _streamingMessageId = null;
    await _persist();
    notifyListeners();
  }

  Future<ChatMessage> appendUserMessage(
    String text, {
    bool spoken = false,
  }) async {
    final convo = ensureActive();
    final msg = ChatMessage(
      id: _newId(),
      role: MessageRole.user,
      text: text,
      timestamp: DateTime.now(),
      status: MessageStatus.complete,
      spoken: spoken,
    );
    final updatedTitle =
        convo.messages.isEmpty ? _deriveTitle(text) : convo.title;
    _updateConversation(
      convo.id,
      (c) => c.copyWith(
        title: updatedTitle,
        updatedAt: DateTime.now(),
        messages: List.unmodifiable([...c.messages, msg]),
      ),
    );
    await _persist();
    notifyListeners();
    return msg;
  }

  Future<void> appendSystemMessage(
    String text, {
    bool isError = false,
    String? errorDetail,
  }) async {
    final convo = ensureActive();
    final msg = ChatMessage(
      id: _newId(),
      role: isError ? MessageRole.error : MessageRole.system,
      text: text,
      timestamp: DateTime.now(),
      status: isError ? MessageStatus.failed : MessageStatus.complete,
      errorDetail: errorDetail,
    );
    _updateConversation(
      convo.id,
      (c) => c.copyWith(
        updatedAt: DateTime.now(),
        messages: List.unmodifiable([...c.messages, msg]),
      ),
    );
    await _persist();
    notifyListeners();
  }

  void applySayPartial(String text, {bool withdrawn = false}) {
    final convo = ensureActive();
    if (withdrawn) {
      if (_streamingMessageId != null) {
        final targetId = _streamingMessageId!;
        _streamingMessageId = null;
        _updateConversation(
          convo.id,
          (c) => c.copyWith(
            updatedAt: DateTime.now(),
            messages: List.unmodifiable(
              c.messages.where((m) => m.id != targetId).toList(growable: false),
            ),
          ),
        );
        notifyListeners();
      }
      return;
    }

    if (_streamingMessageId == null) {
      final msg = ChatMessage(
        id: _newId(),
        role: MessageRole.assistant,
        text: text,
        timestamp: DateTime.now(),
        status: MessageStatus.streaming,
      );
      _streamingMessageId = msg.id;
      _updateConversation(
        convo.id,
        (c) => c.copyWith(
          updatedAt: DateTime.now(),
          messages: List.unmodifiable([...c.messages, msg]),
        ),
      );
    } else {
      final targetId = _streamingMessageId!;
      _updateConversation(
        convo.id,
        (c) => c.copyWith(
          updatedAt: DateTime.now(),
          messages: List.unmodifiable(
            c.messages.map((m) {
              if (m.id == targetId) {
                return m.copyWith(text: text, status: MessageStatus.streaming);
              }
              return m;
            }).toList(growable: false),
          ),
        ),
      );
    }
    notifyListeners();
  }

  Future<void> applySayFinal(String text) async {
    final convo = ensureActive();
    final targetId = _streamingMessageId;
    _streamingMessageId = null;
    if (targetId != null && convo.messages.any((m) => m.id == targetId)) {
      _updateConversation(
        convo.id,
        (c) => c.copyWith(
          updatedAt: DateTime.now(),
          messages: List.unmodifiable(
            c.messages.map((m) {
              if (m.id == targetId) {
                return m.copyWith(text: text, status: MessageStatus.complete);
              }
              return m;
            }).toList(growable: false),
          ),
        ),
      );
    } else {
      final msg = ChatMessage(
        id: _newId(),
        role: MessageRole.assistant,
        text: text,
        timestamp: DateTime.now(),
        status: MessageStatus.complete,
      );
      _updateConversation(
        convo.id,
        (c) => c.copyWith(
          updatedAt: DateTime.now(),
          messages: List.unmodifiable([...c.messages, msg]),
        ),
      );
    }
    await _persist();
    notifyListeners();
  }

  Future<void> markStreamingStopped({String? note}) async {
    final convo = activeConversation;
    final targetId = _streamingMessageId;
    _streamingMessageId = null;
    if (convo == null || targetId == null) return;
    _updateConversation(
      convo.id,
      (c) => c.copyWith(
        updatedAt: DateTime.now(),
        messages: List.unmodifiable(
          c.messages.map((m) {
            if (m.id == targetId) {
              final nextText = note == null || note.isEmpty
                  ? m.text
                  : '${m.text}\n\n_${note}_';
              return m.copyWith(
                text: nextText,
                status: MessageStatus.stopped,
              );
            }
            return m;
          }).toList(growable: false),
        ),
      ),
    );
    await _persist();
    notifyListeners();
  }

  List<Conversation> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return _conversations;
    return _conversations.where((c) {
      if (c.title.toLowerCase().contains(q)) return true;
      return c.messages.any((m) => m.text.toLowerCase().contains(q));
    }).toList(growable: false);
  }

  Future<void> clearAll() async {
    _streamingMessageId = null;
    final fresh = _makeConversation();
    _conversations = List.unmodifiable([fresh]);
    _activeId = fresh.id;
    await _localStore.delete(_storeKey);
    notifyListeners();
  }

  void _updateConversation(
    String id,
    Conversation Function(Conversation) transform,
  ) {
    _conversations = List.unmodifiable(
      _conversations
          .map((c) => c.id == id ? transform(c) : c)
          .toList(growable: false),
    );
  }

  Conversation _makeConversation({String? title}) {
    final now = DateTime.now();
    return Conversation(
      id: _newId(),
      title: title ?? 'New conversation',
      createdAt: now,
      updatedAt: now,
    );
  }

  String _deriveTitle(String text) {
    final collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.length <= 40) return collapsed;
    return '${collapsed.substring(0, 39)}…';
  }

  Future<void> _persist() async {
    await _localStore.writeJson(_storeKey, {
      'activeId': _activeId,
      'conversations':
          _conversations.map((c) => c.toJson()).toList(growable: false),
    });
  }

  String _newId() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}
