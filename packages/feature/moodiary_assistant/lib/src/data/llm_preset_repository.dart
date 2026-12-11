import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:moodiary_http/moodiary_http.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';

@lazySingleton
class LlmPresetRepository {
  LlmPresetRepository(this._http);

  final IHttpClient _http;

  static const String _apiUrl = 'https://models.dev/api.json';

  static const Duration _timeout = Duration(seconds: 15);
  static const Duration _cacheLifetime = Duration(days: 1);

  int get cachedAt => MoodiaryKVs.llmPresetCacheAt.get() ?? 0;

  Future<List<LlmProviderPreset>> load() async {
    final cache = _readCache();
    if (cache == null || cache.presets.isEmpty) return refresh();

    final age = DateTime.now().millisecondsSinceEpoch - cachedAt;
    if (cache.current && age >= 0 && age < _cacheLifetime.inMilliseconds) {
      return cache.presets;
    }

    try {
      return await refresh();
    } catch (error, stack) {
      logger.e(
        'Could not refresh the model catalog',
        error: error.runtimeType,
        stackTrace: stack,
      );
      return cache.presets;
    }
  }

  List<LlmProviderPreset> cachedPresets() => _readCache()?.presets ?? const [];

  ({List<LlmProviderPreset> presets, bool current})? _readCache() {
    final cached = MoodiaryKVs.llmPresetCache.get() ?? '';
    if (cached.isEmpty) return null;
    try {
      return _decodeCache(cached);
    } catch (_) {
      return null;
    }
  }

  Future<List<LlmProviderPreset>>? _inFlight;

  Future<List<LlmProviderPreset>> refresh() {
    final running = _inFlight;
    if (running != null) return running;
    final future = _refresh().whenComplete(() => _inFlight = null);
    _inFlight = future;
    return future;
  }

  Future<List<LlmProviderPreset>> _refresh() async {
    final body = await _fetchBody();
    final normalized = await compute(_normalize, body);
    final presets = _decodeCache(normalized).presets;
    MoodiaryKVs.llmPresetCache.set(normalized);
    MoodiaryKVs.llmPresetCacheAt.set(DateTime.now().millisecondsSinceEpoch);
    return presets;
  }

  Future<String> _fetchBody() async {
    final res = await _http.get<String>(
      _apiUrl,
      timeout: _timeout,
      silent: true,
      plainText: true,
    );
    final data = res.data;
    if (data == null || data.isEmpty) {
      throw StateError('empty response from $_apiUrl');
    }
    return data;
  }
}

const _cacheVersion = 1;

String _normalize(String body) {
  final presets = parseModelsDevCatalog(body);
  if (presets.isEmpty) throw const FormatException('empty preset catalog');
  return jsonEncode({
    'version': _cacheVersion,
    'presets': presets.map((preset) => preset.toJson()).toList(),
  });
}

({List<LlmProviderPreset> presets, bool current}) _decodeCache(String source) {
  final decoded = jsonDecode(source);
  final current = decoded is Map && decoded['version'] == _cacheVersion;
  final entries = decoded is Map ? decoded['presets'] : decoded;
  if (entries is! List) throw const FormatException('invalid preset cache');
  final presets = [
    for (final item in entries)
      if (item is Map) LlmProviderPreset.fromJson(item.cast<String, dynamic>()),
  ];
  return (
    presets: current ? presets : _availablePresets(presets),
    current: current,
  );
}

List<LlmProviderPreset> parseModelsDevCatalog(String body) {
  final root = jsonDecode(body);
  if (root is! Map) {
    throw const FormatException('invalid models.dev api.json root');
  }
  final result = <LlmProviderPreset>[];
  root.forEach((id, value) {
    if (id is String && value is Map) {
      final preset = LlmProviderPreset.fromModelsDev(
        id,
        _withDashScopeModels(id, value.cast<String, dynamic>()),
      );
      if (preset != null) result.add(preset);
    }
  });
  result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return _availablePresets(result);
}

Map<String, dynamic> _withDashScopeModels(
  String id,
  Map<String, dynamic> json,
) {
  final api = switch (id) {
    'alibaba' => 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1',
    'alibaba-cn' => 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    _ => null,
  };
  final models = json['models'];
  if (api == null || json['api'] != api || models is! Map) return json;
  return {
    ...json,
    'models': {..._dashScopeModels, ...models},
  };
}

// Fill gaps in models.dev for Alibaba's Beijing and Singapore endpoints.
// https://help.aliyun.com/zh/model-studio/qwen3-8-27b
// https://help.aliyun.com/zh/model-studio/qwen3-8-2-4t-a95b
const _qwen38Limits = {'context': 1000000, 'input': 991808, 'output': 131072};
const _dashScopeModels = {
  'qwen3.8-27b': {
    'name': 'Qwen3.8 27B',
    'tool_call': true,
    'reasoning': true,
    'structured_output': true,
    'limit': _qwen38Limits,
    'modalities': {
      'input': ['text', 'image', 'video'],
      'output': ['text'],
    },
  },
  'qwen3.8-2.4t-a95b': {
    'name': 'Qwen3.8 2.4T-A95B',
    'tool_call': true,
    'reasoning': true,
    'structured_output': true,
    'limit': _qwen38Limits,
    'modalities': {
      'input': ['text'],
      'output': ['text'],
    },
  },
};

List<LlmProviderPreset> _availablePresets(List<LlmProviderPreset> presets) => [
  for (final preset in presets)
    if (_availableModels(preset) case final models when models.isNotEmpty)
      preset.copyWith(models: models),
];

List<LlmModelPreset> _availableModels(LlmProviderPreset preset) {
  final retired = _retiredModelIds[preset.id] ?? const <String>{};
  return [
    for (final model in preset.models)
      if (!model.deprecated && !retired.contains(model.id)) model,
  ];
}

// Direct API retirements that may still appear as active in models.dev or in
// an older local cache. The same IDs can still be served by other providers.
const _retiredMiniMaxModels = {
  'MiniMax-M2',
  'MiniMax-M2.1',
  'MiniMax-M2.1-highspeed',
  'MiniMax-M2.5',
  'MiniMax-M2.5-highspeed',
  'MiniMax-M2.7',
  'MiniMax-M2.7-highspeed',
  'M2-her',
};

const _retiredModelIds = {
  // https://api-docs.deepseek.com/ and https://api-docs.deepseek.com/news/news260424/
  'deepseek': {
    'deepseek-chat',
    'deepseek-reasoner',
    'deepseek-v4-flash',
    'deepseek-v4-flash-vision-exp',
  },
  // https://ai.google.dev/gemini-api/docs/deprecations
  'google': {
    'gemini-2.0-flash',
    'gemini-2.0-flash-lite',
    'gemini-2.5-pro',
    'gemini-2.5-flash',
  },
  // https://console.groq.com/docs/deprecations
  'groq': {'groq/compound', 'groq/compound-mini'},
  // https://platform.minimax.io/docs/faq/models
  // https://platform.minimax.cn/docs/faq/models
  'minimax': _retiredMiniMaxModels,
  'minimax-cn': _retiredMiniMaxModels,
};
