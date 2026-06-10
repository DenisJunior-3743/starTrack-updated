import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

class OpenAiService {
  // Separate timeouts: LLM responses can take 10-30 s for moderate prompts.
  static const Duration _connectTimeout = Duration(seconds: 4);
  static const Duration _sendTimeout = Duration(seconds: 15);
  static const Duration _receiveTimeout = Duration(seconds: 60);

  OpenAiService({
    required String apiKey,
    Dio? dio,
    String model = 'gpt-4o-mini',
    String diagnosticsTag = 'app',
  })  : _apiKey = apiKey.trim(),
        _model = model,
        _dio = dio ?? Dio() {
    if (kDebugMode) {
      debugPrint('[OpenAIInit][$diagnosticsTag] configured=$isConfigured');
    }
  }

  final Dio _dio;
  final String _apiKey;
  final String _model;

  static const String _proxyUrlFromEnv = String.fromEnvironment(
    'OPENAI_PROXY_URL',
    defaultValue: '',
  );

  static const String _proxyBaseUrlFromEnv = String.fromEnvironment(
    'OPENAI_PROXY_BASE_URL',
    defaultValue: '',
  );

  static const String _skillPatternProxyUrlFromEnv = String.fromEnvironment(
    'OPENAI_SKILL_PATTERN_PROXY_URL',
    defaultValue: '',
  );

  static const String _projectValidationProxyUrlFromEnv =
      String.fromEnvironment(
    'OPENAI_PROJECT_VALIDATION_PROXY_URL',
    defaultValue: '',
  );

  static const String _chatbotProxyUrlFromEnv = String.fromEnvironment(
    'OPENAI_CHATBOT_PROXY_URL',
    defaultValue: '',
  );

  static const String _functionsProjectIdFromEnv = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
    defaultValue: '',
  );

  static const String _disableCloudFallbackFromEnv = String.fromEnvironment(
    'OPENAI_DISABLE_CLOUD_FALLBACK',
    defaultValue: 'false',
  );

  static const String _chatbotAiOnlyModeFromEnv = String.fromEnvironment(
    'OPENAI_CHATBOT_AI_ONLY',
    defaultValue: 'false',
  );

  static const String _disableLocalProxyFallbackFromEnv =
      String.fromEnvironment(
    'OPENAI_DISABLE_LOCAL_PROXY_FALLBACK',
    defaultValue: 'false',
  );

  static const String _cloudFunctionsBaseUrlFromEnv = String.fromEnvironment(
    'OPENAI_CLOUD_FUNCTIONS_BASE_URL',
    defaultValue: '',
  );

  static const String _functionsRegionFromEnv = String.fromEnvironment(
    'FIREBASE_FUNCTIONS_REGION',
    defaultValue: 'us-central1',
  );

  static final Map<String, String> _preferredEndpointByPath =
      <String, String>{};
  static final Map<String, String> _lastEndpointErrorByPath =
      <String, String>{};

  static const String _localProxyLabel = 'Local Proxy';
  static const String _cloudFunctionLabel = 'Cloud Function';
  static const String _customProxyLabel = 'Custom Proxy';
  static const String _directOpenAiLabel = 'Direct OpenAI';
  static const String _unknownSourceLabel = 'Unknown';

  bool get isConfigured {
    return _apiKey.isNotEmpty ||
        _rerankProxyCandidates.isNotEmpty ||
        _chatbotProxyCandidates.isNotEmpty;
  }

  bool get chatbotAiOnlyModeEnabled {
    return _chatbotAiOnlyModeFromEnv.toLowerCase().trim() == 'true';
  }

  bool get _cloudFallbackDisabled {
    return _disableCloudFallbackFromEnv.toLowerCase().trim() == 'true';
  }

  bool get _localProxyFallbackDisabled {
    return _disableLocalProxyFallbackFromEnv.toLowerCase().trim() == 'true';
  }

  String aiSourceLabelForPath(String path) {
    final endpoint =
        _preferredEndpointByPath[path] ?? _configuredEndpointForPath(path);
    if (endpoint == null || endpoint.trim().isEmpty) {
      if (_apiKey.isNotEmpty && _localProxyFallbackDisabled) {
        return _directOpenAiLabel;
      }
      return _unknownSourceLabel;
    }
    final normalized = endpoint.toLowerCase();
    if (normalized.contains('127.0.0.1') || normalized.contains('localhost')) {
      return _localProxyLabel;
    }
    if (normalized.contains('cloudfunctions.net') ||
        normalized.contains('.run.app')) {
      return _cloudFunctionLabel;
    }
    return _customProxyLabel;
  }

  String? lastEndpointForPath(String path) {
    return _preferredEndpointByPath[path];
  }

  String? lastErrorForPath(String path) {
    return _lastEndpointErrorByPath[path];
  }

  String? _configuredEndpointForPath(String path) {
    final candidates = switch (path) {
      'openAiChatbot' => _chatbotProxyCandidates,
      'openAiRerank' => _rerankProxyCandidates,
      'openAiSkillPatterns' => _skillPatternProxyCandidates,
      'openAiProjectValidation' => _projectValidationProxyCandidates,
      _ => const <String>[],
    };
    if (candidates.isEmpty) return null;
    return candidates.first;
  }

  Future<String?> generateJson(String prompt) async {
    final proxyResult = await _generateJsonViaProxy(prompt);
    if (proxyResult != null && proxyResult.trim().isNotEmpty) {
      return proxyResult;
    }

    if (_cloudFallbackDisabled || _apiKey.isEmpty || kIsWeb) return null;

    final response = await _dio.post(
      'https://api.openai.com/v1/chat/completions',
      data: {
        'model': _model,
        'temperature': 0.2,
        'response_format': {'type': 'json_object'},
        'messages': [
          {
            'role': 'system',
            'content': 'You are the MUST StarTrack intelligent assistant. '
                'You know the platform deeply and always respond with valid JSON only.',
          },
          {
            'role': 'user',
            'content': prompt,
          },
        ],
      },
      options: Options(
        contentType: Headers.jsonContentType,
        connectTimeout: _connectTimeout,
        sendTimeout: _sendTimeout,
        receiveTimeout: _receiveTimeout,
        headers: {
          'Authorization': 'Bearer $_apiKey',
        },
      ),
    );

    final data = response.data;
    final choices = (data['choices'] as List?) ?? const [];
    if (choices.isEmpty) return null;

    final message = choices.first['message'] as Map?;
    final content = message?['content']?.toString();
    if (content == null || content.trim().isEmpty) return null;
    return content;
  }

  Future<Map<String, dynamic>?> rankPosts({
    required Map<String, dynamic> userProfile,
    required List<Map<String, dynamic>> posts,
  }) async {
    final proxy = await _rankPostsViaProxy(
      userProfile: userProfile,
      posts: posts,
    );
    if (_hasRankingRows(proxy)) {
      return proxy;
    }
    if (_cloudFallbackDisabled || _apiKey.isEmpty || kIsWeb) return proxy;

    final prompt = '''
Return strict JSON with key "ranking" as array of objects {"postId": string, "score": number, "reason": string}.
Use higher score for stronger skill/program/faculty match and recent engagement relevance.
User: ${jsonEncode(userProfile)}
Posts: ${jsonEncode(posts)}
''';

    final raw = await generateJson(prompt);
    if (raw == null || raw.isEmpty) return null;

    final normalizedRaw = _stripCodeFences(raw).trim();
    try {
      final decoded = jsonDecode(normalizedRaw);
      if (decoded is Map<String, dynamic>) {
        if (decoded['ranking'] is List) return decoded;
        if (decoded['results'] is List) {
          return <String, dynamic>{'ranking': decoded['results']};
        }
      }
      if (decoded is List) {
        return <String, dynamic>{'ranking': decoded};
      }
    } catch (_) {
      // Fall through to loose extraction.
    }

    final extracted = _extractFirstJsonObject(normalizedRaw);
    if (extracted == null) return null;
    try {
      final decoded = jsonDecode(extracted);
      if (decoded is Map<String, dynamic>) {
        if (decoded['ranking'] is List) return decoded;
        if (decoded['results'] is List) {
          return <String, dynamic>{'ranking': decoded['results']};
        }
      }
      if (decoded is List) {
        return <String, dynamic>{'ranking': decoded};
      }
    } catch (_) {
      return null;
    }

    return null;
  }

  Future<Map<String, dynamic>?> clusterSkills({
    required List<String> skills,
    required String mode,
    int maxClusters = 6,
  }) async {
    if (skills.isEmpty) {
      return <String, dynamic>{
        'source': 'empty',
        'mode': mode,
        'clusters': const <Map<String, dynamic>>[],
        'correlations': const <Map<String, dynamic>>[],
        'normalizedSkills': const <String>[],
      };
    }

    final proxy = await _clusterSkillsViaProxy(
      skills: skills,
      mode: mode,
      maxClusters: maxClusters,
    );
    if (_hasSkillClusters(proxy)) {
      return proxy;
    }
    if (_cloudFallbackDisabled || _apiKey.isEmpty || kIsWeb) return proxy;

    final prompt = '''
Return strict JSON with keys:
- "clusters": array of objects {"id": string, "label": string, "skills": string[], "keywords": string[], "summary": string}
- "correlations": array of objects {"from": string, "to": string, "weight": number, "reason": string}
- "normalizedSkills": string[]
- "source": "openai"
- "mode": string

Task:
Group semantically similar skills for recommendation systems.
Use stable, human-readable cluster labels.
Provide useful cross-cluster correlations between complementary skills.
Correlations must have weight between 0 and 1.

Mode: $mode
Max clusters: $maxClusters
Skills: ${jsonEncode(skills)}
''';

    final raw = await generateJson(prompt);
    if (raw == null || raw.isEmpty) return null;

    final normalizedRaw = _stripCodeFences(raw).trim();
    try {
      final decoded = jsonDecode(normalizedRaw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // fall through
    }

    final extracted = _extractFirstJsonObject(normalizedRaw);
    if (extracted == null) return null;
    try {
      final decoded = jsonDecode(extracted);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }

    return null;
  }

  Future<Map<String, dynamic>?> validateProjectPost({
    required Map<String, dynamic> post,
  }) async {
    final proxy = await _validateProjectPostViaProxy(post: post);
    if (_hasProjectValidation(proxy)) {
      return proxy;
    }
    if (_cloudFallbackDisabled || _apiKey.isEmpty || kIsWeb) return proxy;

    final prompt = '''
Return strict JSON only for MUST StarTrack project moderation.
Required keys:
- "decision": one of "approve", "reject", "needs_human"
- "confidence": number between 0 and 1
- "scores": object with integer 0-100 values for academic_relevance, originality, ownership_evidence, safety, completeness
- "findings": string array
- "evidence": string array
- "final_take": short admin-facing summary

Approve only student academic/innovation projects with clear ownership, plausible implementation detail, safe content, and evidence such as media, repo/demo links, named contribution, or process explanation.
Reject unsafe, spam, non-academic, plagiarized, impersonated, clearly fake, or commercially abusive submissions.
Use needs_human when ownership proof, originality, implementation detail, media/link evidence, or safety context is incomplete.
Do not approve a post with empty ownershipAnswers unless the media/links strongly prove original work.

Post: ${jsonEncode(post)}
''';

    final raw = await generateJson(prompt);
    if (raw == null || raw.isEmpty) return proxy;

    final normalizedRaw = _stripCodeFences(raw).trim();
    try {
      final decoded = jsonDecode(normalizedRaw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Fall through to loose extraction.
    }

    final extracted = _extractFirstJsonObject(normalizedRaw);
    if (extracted == null) return proxy;
    try {
      final decoded = jsonDecode(extracted);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return proxy;
    }

    return proxy;
  }

  Future<String?> _generateJsonViaProxy(String prompt) async {
    final payload = await _postProxyWithFailover(
      path: 'openAiChatbot',
      candidates: _chatbotProxyCandidates,
      body: <String, dynamic>{'prompt': prompt},
    );
    if (payload == null) return null;

    final content = payload['content'] ?? payload['raw'] ?? payload['json'];
    if (content is String && content.trim().isNotEmpty) return content;
    if (payload['answer'] != null) return jsonEncode(payload);
    return null;
  }

  Future<Map<String, dynamic>?> _rankPostsViaProxy({
    required Map<String, dynamic> userProfile,
    required List<Map<String, dynamic>> posts,
  }) async {
    return _postProxyWithFailover(
      path: 'openAiRerank',
      candidates: _rerankProxyCandidates,
      body: <String, dynamic>{
        'userProfile': userProfile,
        'posts': posts,
      },
    );
  }

  Future<Map<String, dynamic>?> _clusterSkillsViaProxy({
    required List<String> skills,
    required String mode,
    required int maxClusters,
  }) async {
    return _postProxyWithFailover(
      path: 'openAiSkillPatterns',
      candidates: _skillPatternProxyCandidates,
      body: <String, dynamic>{
        'skills': skills,
        'mode': mode,
        'maxClusters': maxClusters,
      },
    );
  }

  Future<Map<String, dynamic>?> _validateProjectPostViaProxy({
    required Map<String, dynamic> post,
  }) async {
    return _postProxyWithFailover(
      path: 'openAiProjectValidation',
      candidates: _projectValidationProxyCandidates,
      body: <String, dynamic>{'post': post},
    );
  }

  List<String> get _rerankProxyCandidates => _endpointCandidates(
        path: 'openAiRerank',
        overrideUrl: _proxyUrlFromEnv,
        localFallback: 'http://127.0.0.1:8787/openAiRerank',
      );

  List<String> get _skillPatternProxyCandidates => _endpointCandidates(
        path: 'openAiSkillPatterns',
        overrideUrl: _skillPatternProxyUrlFromEnv,
        localFallback: 'http://127.0.0.1:8787/openAiSkillPatterns',
      );

  List<String> get _projectValidationProxyCandidates => _endpointCandidates(
        path: 'openAiProjectValidation',
        overrideUrl: _projectValidationProxyUrlFromEnv,
        localFallback: 'http://127.0.0.1:8787/openAiProjectValidation',
      );

  List<String> get _chatbotProxyCandidates => _endpointCandidates(
        path: 'openAiChatbot',
        overrideUrl: _chatbotProxyUrlFromEnv,
        localFallback: 'http://127.0.0.1:8787/openAiChatbot',
      );

  List<String> _endpointCandidates({
    required String path,
    required String overrideUrl,
    required String localFallback,
  }) {
    final endpoints = <String>[];

    final override = overrideUrl.trim();
    if (override.isNotEmpty) endpoints.add(override);

    final fromBase = _endpointFromBase(path: path);
    if (fromBase.isNotEmpty) endpoints.add(fromBase);

    final cloud = _cloudFunctionEndpoint(path: path);
    if (cloud.isNotEmpty) endpoints.add(cloud);

    if (!_localProxyFallbackDisabled) {
      endpoints.add(localFallback);
    }

    return endpoints
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  String _endpointFromBase({required String path}) {
    final base = _proxyBaseUrlFromEnv.trim();
    if (base.isEmpty) return '';
    final normalizedBase =
        base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return '$normalizedBase/$path';
  }

  String _cloudFunctionEndpoint({required String path}) {
    if (_cloudFallbackDisabled) return '';

    final explicitBase = _cloudFunctionsBaseUrlFromEnv.trim();
    if (explicitBase.isNotEmpty) {
      final normalized = explicitBase.endsWith('/')
          ? explicitBase.substring(0, explicitBase.length - 1)
          : explicitBase;
      return '$normalized/$path';
    }

    final projectId = _functionsProjectIdFromEnv.trim();
    final region = _functionsRegionFromEnv.trim();
    if (projectId.isEmpty || region.isEmpty) return '';
    return 'https://$region-$projectId.cloudfunctions.net/$path';
  }

  Future<Map<String, dynamic>?> _postProxyWithFailover({
    required String path,
    required List<String> candidates,
    required Map<String, dynamic> body,
  }) async {
    if (candidates.isEmpty) return null;

    final preferred = _preferredEndpointByPath[path];
    final ordered = <String>[
      if (preferred != null && candidates.contains(preferred)) preferred,
      ...candidates.where((endpoint) => endpoint != preferred),
    ];

    Object? lastError;
    for (final endpoint in ordered) {
      try {
        final response = await _dio.post(
          endpoint,
          data: body,
          options: Options(
            contentType: Headers.jsonContentType,
            connectTimeout: _connectTimeout,
            sendTimeout: _sendTimeout,
            receiveTimeout: _receiveTimeout,
          ),
        );

        final data = response.data;
        final map = _asMap(data);
        if (map == null) continue;

        if (!_isSuccessfulProxyPayload(path: path, payload: map)) {
          _lastEndpointErrorByPath[path] =
              'invalid_payload:${map['error'] ?? map['status'] ?? 'unknown'}';
          if (kDebugMode) {
            debugPrint(
              '[OpenAI] endpoint $endpoint rejected payload for $path: '
              '${map['error'] ?? map['status'] ?? 'invalid_payload'}',
            );
          }
          continue;
        }

        _preferredEndpointByPath[path] = endpoint;
        _lastEndpointErrorByPath.remove(path);
        return map;
      } catch (error) {
        lastError = error;
        _lastEndpointErrorByPath[path] = error.toString();
      }
    }

    if (kDebugMode && lastError != null) {
      debugPrint(
        '[OpenAI] all endpoints failed for $path: $lastError',
      );
    }
    return null;
  }

  Map<String, dynamic>? _asMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  bool _isSuccessfulProxyPayload({
    required String path,
    required Map<String, dynamic> payload,
  }) {
    final errorText = payload['error']?.toString().trim() ?? '';

    switch (path) {
      case 'openAiChatbot':
        final content = payload['content'] ?? payload['raw'] ?? payload['json'];
        final hasContent = content is String && content.trim().isNotEmpty;
        final hasAnswer = payload['answer'] != null;
        return (hasContent || hasAnswer) && errorText.isEmpty;

      case 'openAiRerank':
        final ranking = payload['ranking'];
        return ranking is List && ranking.isNotEmpty && errorText.isEmpty;

      case 'openAiSkillPatterns':
        final clusters = payload['clusters'];
        return clusters is List && clusters.isNotEmpty && errorText.isEmpty;

      case 'openAiProjectValidation':
        final decision = payload['decision']?.toString().trim() ?? '';
        final scores = payload['scores'];
        final hasScores = scores is Map && scores.isNotEmpty;
        return (decision.isNotEmpty || hasScores) && errorText.isEmpty;

      default:
        return errorText.isEmpty;
    }
  }

  bool _hasRankingRows(Map<String, dynamic>? payload) {
    final ranking = payload?['ranking'];
    return ranking is List && ranking.isNotEmpty;
  }

  bool _hasSkillClusters(Map<String, dynamic>? payload) {
    final clusters = payload?['clusters'];
    return clusters is List && clusters.isNotEmpty;
  }

  bool _hasProjectValidation(Map<String, dynamic>? payload) {
    if (payload == null) return false;
    final error = payload['error']?.toString().trim() ?? '';
    if (error.isNotEmpty) return false;
    final decision = payload['decision']?.toString().trim() ?? '';
    final scores = payload['scores'];
    return decision.isNotEmpty || (scores is Map && scores.isNotEmpty);
  }

  String _stripCodeFences(String input) {
    final trimmed = input.trim();
    if (!trimmed.startsWith('```')) return trimmed;
    final withoutStart =
        trimmed.replaceFirst(RegExp(r'^```[a-zA-Z0-9_-]*\s*'), '');
    return withoutStart.replaceFirst(RegExp(r'\s*```$'), '').trim();
  }

  String? _extractFirstJsonObject(String input) {
    final start = input.indexOf('{');
    if (start < 0) return null;

    var depth = 0;
    for (var i = start; i < input.length; i++) {
      final ch = input[i];
      if (ch == '{') depth += 1;
      if (ch == '}') depth -= 1;
      if (depth == 0) {
        return input.substring(start, i + 1);
      }
    }
    return null;
  }
}
