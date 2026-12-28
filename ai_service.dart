import 'dart:convert';
import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../account.dart' show ready;
import '../main.dart';
import '../storage.dart' show key;
import 'ai_message.dart';

const secure = FlutterSecureStorage();
const proxyUrl = 'https://momfvsrimnzdfckktcwh.supabase.co/functions/v1/life-ai';
const localUrl = 'http://127.0.0.1:4318/v1';

class AiService {
  Future<String> send(List<AiMessage> history) async {
    final local = s.d['aiLocal'] == true;
    final headers = <String, String>{'Content-Type': 'application/json'};
    late Uri uri;

    if (local) {
      final base = '${s.d['aiUrl'] ?? localUrl}'.replaceAll(RegExp(r'/+$'), '');
      uri = Uri.parse('$base/chat/completions');
      if (uri.scheme != 'https' && uri.host != '127.0.0.1' && uri.host != 'localhost') {
        throw t('استخدم https لأي خادم خارج الهاتف', 'Use https for remote servers');
      }
      final k = await secure.read(key: 'aiKey') ?? '';
      if (k.isEmpty) throw t('أدخل المفتاح من إعدادات LIFE AI', 'Set the key in LIFE AI settings');
      headers['Authorization'] = 'Bearer $k';
    } else {
      final u = ready ? FirebaseAuth.instance.currentUser : null;
      if (u == null) throw t('سجّل الدخول أولاً', 'Sign in first');
      uri = Uri.parse(proxyUrl);
      headers['apikey'] = key;
      headers['x-firebase-token'] = (await u.getIdToken()) ?? '';
    }

    final last = history.length > 12 ? history.sublist(history.length - 12) : history;
    final payloadMessages = [
      for (final m in last)
        {
          'role': m.isUser ? 'user' : 'assistant',
          'content': m.imageUrl != null
            ? [
                if (m.content.trim().isNotEmpty) {'type': 'text', 'text': m.content},
                {'type': 'image_url', 'image_url': {'url': m.imageUrl}},
              ]
            : m.content,
        },
    ];

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(uri).timeout(const Duration(seconds: 20));
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      request.add(utf8.encode(jsonEncode(local
        ? {'model': 'auto', 'messages': payloadMessages}
        : {'action': 'chat', 'messages': payloadMessages})));
      final response = await request.close().timeout(const Duration(seconds: 90));
      final body = await response.transform(utf8.decoder).join();
      dynamic data;
      try { data = jsonDecode(body); } catch (_) {
        throw t('استجابة غير مفهومة من خادم الذكاء الاصطناعي', 'Invalid response from AI server');
      }
      if (response.statusCode >= 300) {
        final detail = data is Map ? (data['error'] ?? data['details'] ?? 'HTTP ${response.statusCode}') : 'HTTP ${response.statusCode}';
        throw '$detail';
      }
      // Parse both OpenAI-compatible provider responses and the life-ai
      // Edge Function response without null-aware index syntax. This avoids
      // Dart parser/type inference issues across Flutter/Dart toolchains.
      String answer = '';
      if (local) {
        final dynamic rawChoices = data is Map ? data['choices'] : null;
        if (rawChoices is List && rawChoices.isNotEmpty) {
          final dynamic firstChoice = rawChoices.first;
          if (firstChoice is Map) {
            final dynamic message = firstChoice['message'];
            if (message is Map) {
              final dynamic content = message['content'];
              if (content is String) {
                answer = content;
              } else if (content is List) {
                answer = content
                    .where((part) => part is Map && part['type'] == 'text')
                    .map((part) => (part as Map)['text']?.toString() ?? '')
                    .where((part) => part.isNotEmpty)
                    .join('\n');
              }
            }
          }
        }
      } else if (data is Map) {
        final dynamic rawAnswer = data['answer'] ?? data['response'] ?? data['content'];
        if (rawAnswer is String) answer = rawAnswer;
      }
      if (answer.trim().isEmpty) {
        throw t('لم يصل رد من النموذج', 'The model returned an empty answer');
      }
      return answer;
    } finally {
      client.close(force: true);
    }
  }
}
