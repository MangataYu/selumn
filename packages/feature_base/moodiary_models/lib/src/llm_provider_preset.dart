import 'package:freezed_annotation/freezed_annotation.dart';

import 'assistant_provider_type.dart';
import 'llm_model_preset.dart';

part 'llm_provider_preset.freezed.dart';
part 'llm_provider_preset.g.dart';

const _openAiShapeNpm = {
  '@ai-sdk/openai',
  '@ai-sdk/openai-compatible',
  '@openrouter/ai-sdk-provider',
  'merge-gateway-ai-sdk-provider',
  'kiro-acp-ai-provider',
};

const _anthropicShapeNpm = {'@ai-sdk/anthropic'};

const _officialEndpointNpm = {
  '@ai-sdk/openai',
  '@ai-sdk/anthropic',
  'kiro-acp-ai-provider',
};

@freezed
abstract class LlmProviderPreset with _$LlmProviderPreset {
  const factory LlmProviderPreset({
    required String id,
    required String name,
    required List<LlmModelPreset> models,

    String? docUrl,

    @Default(<String>[]) List<String> env,

    String? logoUrl,
  }) = _LlmProviderPreset;

  factory LlmProviderPreset.fromJson(Map<String, dynamic> json) =>
      _$LlmProviderPresetFromJson(json);

  static LlmProviderPreset? fromModelsDev(
    String id,
    Map<String, dynamic> json,
  ) {
    final pid = _trimOr(json['id'], id.trim());
    if (pid.isEmpty) return null;

    final npm = _trimToNull(json['npm']);
    if (npm == null) return null;
    final baseUrl = _normalizeBaseUrl(_trimOr(json['api'], ''));
    // 这些官方目录使用原生 SDK 名称，但官方也提供兼容接口。
    final compatibleBaseUrl = switch ((pid, npm)) {
      ('google', '@ai-sdk/google') =>
        'https://generativelanguage.googleapis.com/v1beta/openai',
      ('groq', '@ai-sdk/groq') => 'https://api.groq.com/openai/v1',
      ('xai', '@ai-sdk/xai') => 'https://api.x.ai/v1',
      _ => null,
    };

    final models = <LlmModelPreset>[];
    final rawModels = json['models'];
    if (rawModels is Map) {
      rawModels.forEach((k, v) {
        if (k is! String || v is! Map) return;
        final raw = v.cast<String, dynamic>();
        if (!_supportsTextChat(raw)) return;
        final override = raw['provider'];
        final modelNpm = override is Map ? _trimOr(override['npm'], npm) : npm;
        final route = _resolveRoute(
          npm: modelNpm,
          api: override is Map ? _trimOr(override['api'], baseUrl) : baseUrl,
          shape: override is Map ? _trimToNull(override['shape']) : null,
          allowsEmptyBaseUrl:
              modelNpm == npm && _officialEndpointNpm.contains(npm),
          compatibleBaseUrl: modelNpm == npm ? compatibleBaseUrl : null,
        );
        if (route == null) return;
        final m = LlmModelPreset.fromModelsDev(
          k,
          raw,
          protocol: route.protocol,
          baseUrl: route.baseUrl,
        );
        if (m != null) models.add(m);
      });
    }
    if (models.isEmpty) return null;

    models.sort((a, b) {
      if (a.deprecated != b.deprecated) return a.deprecated ? 1 : -1;
      if (a.toolCall != b.toolCall) return a.toolCall ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    return LlmProviderPreset(
      id: pid,
      name: _trimOr(json['name'], pid),
      docUrl: _trimToNull(json['doc']),
      env: switch (json['env']) {
        final List raw => raw.whereType<String>().toList(),
        _ => const <String>[],
      },
      logoUrl: 'https://models.dev/logos/$pid.svg',
      models: models,
    );
  }
}

bool _supportsTextChat(Map<String, dynamic> model) {
  final type = _trimToNull(model['type']);
  if (type != null && type != 'chat') return false;
  final modalities = model['modalities'];
  if (modalities is! Map) return true;
  final input = modalities['input'];
  final output = modalities['output'];
  return (input is! List || input.contains('text')) &&
      (output is! List || output.contains('text'));
}

({AssistantProviderType protocol, String baseUrl})? _resolveRoute({
  required String npm,
  required String api,
  required String? shape,
  required bool allowsEmptyBaseUrl,
  required String? compatibleBaseUrl,
}) {
  final configuredUrl = _normalizeBaseUrl(api);
  if (compatibleBaseUrl != null &&
      configuredUrl.isNotEmpty &&
      configuredUrl != compatibleBaseUrl) {
    return null;
  }
  final baseUrl = _trimOr(configuredUrl, compatibleBaseUrl ?? '');
  if (baseUrl.isEmpty && !allowsEmptyBaseUrl) return null;
  if (baseUrl.contains(r'${')) return null;
  if (_anthropicShapeNpm.contains(npm)) {
    return (protocol: .anthropicMessages, baseUrl: baseUrl);
  }
  if (compatibleBaseUrl == null && !_openAiShapeNpm.contains(npm)) return null;
  // models.dev v1 省略与 SDK 默认值相同的 shape。
  final protocol = switch (shape) {
    'responses' => AssistantProviderType.openaiResponses,
    'completions' => AssistantProviderType.openaiCompletions,
    _ when npm == '@ai-sdk/openai' || npm == '@ai-sdk/xai' =>
      AssistantProviderType.openaiResponses,
    _ => AssistantProviderType.openaiCompletions,
  };
  if (npm == '@ai-sdk/google' && protocol == .openaiResponses) return null;
  return (protocol: protocol, baseUrl: baseUrl);
}

String _normalizeBaseUrl(String raw) {
  var url = raw.trim();
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  const suffix = '/chat/completions';
  return url.endsWith(suffix)
      ? url.substring(0, url.length - suffix.length)
      : url;
}

String _trimOr(Object? v, String fallback) {
  final t = v is String ? v.trim() : '';
  return t.isEmpty ? fallback : t;
}

String? _trimToNull(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}
