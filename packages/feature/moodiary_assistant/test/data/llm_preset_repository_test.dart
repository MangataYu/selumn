import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_assistant/src/data/llm_preset_repository.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_http/moodiary_http.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';

String _catalog(Map<String, dynamic> providers) => jsonEncode(providers);

const _anthropic = {
  'id': 'anthropic',
  'npm': '@ai-sdk/anthropic',
  'name': 'Anthropic',
  'doc': 'https://docs.anthropic.com/models',
  'env': ['ANTHROPIC_API_KEY'],
  'models': {
    'claude-opus-4-5': {
      'id': 'claude-opus-4-5',
      'name': 'Claude Opus 4.5',
      'tool_call': true,
      'reasoning': true,
      'attachment': true,
      'release_date': '2025-11-24',
      'limit': {'context': 200000, 'output': 64000},
      'cost': {'input': 5, 'output': 25, 'cache_read': 0.5},
    },
  },
};

const _deepseek = {
  'id': 'deepseek',
  'npm': '@ai-sdk/openai-compatible',
  'api': 'https://api.deepseek.com',
  'name': 'DeepSeek',
  'doc': 'https://api-docs.deepseek.com/pricing',
  'env': ['DEEPSEEK_API_KEY'],
  'models': {
    'deepseek-flash': {'name': 'DeepSeek Flash', 'tool_call': true},
    'deepseek-v4-pro': {'name': 'DeepSeek V4 Pro', 'tool_call': true},
    'deepseek-chat': {
      'id': 'deepseek-chat',
      'name': 'DeepSeek Chat',
      'tool_call': true,
      'limit': {'context': 128000},
      'cost': {'input': 0.14, 'output': 0.28},
    },
  },
};

const _google = {
  'id': 'google',
  'npm': '@ai-sdk/google',
  'name': 'Google',
  'models': {
    'gemini-2.5-pro': {'id': 'gemini-2.5-pro', 'tool_call': true},
    'gemini-4-hydrogen': {
      'tool_call': true,
      'modalities': {
        'input': ['text', 'image'],
        'output': ['text'],
      },
    },
    'gemini-image': {
      'modalities': {
        'input': ['text'],
        'output': ['image'],
      },
    },
  },
};

const _aggregator = {
  'id': 'requesty',
  'npm': '@ai-sdk/openai-compatible',
  'api': 'https://router.requesty.ai/v1',
  'name': 'Requesty',
  'models': {
    'grok-4': {'id': 'grok-4', 'name': 'Grok 4', 'tool_call': true},
  },
};

const _brokenNoModels = {
  'id': 'broken',
  'npm': '@ai-sdk/openai-compatible',
  'name': 'Broken',
  'models': <String, dynamic>{},
};

void main() {
  group('parseModelsDevCatalog', () {
    test('可用供应商按名称排序，忽略不支持协议或没有可用模型的供应商', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'deepseek': _deepseek,
          'anthropic': _anthropic,
          'google': _google,
          'requesty': _aggregator,
          'broken': _brokenNoModels,
        }),
      );
      expect(list.map((e) => e.id), [
        'anthropic',
        'deepseek',
        'google',
        'requesty',
      ]);
    });

    test('协议映射与 baseUrl 官方端点回退', () {
      final list = parseModelsDevCatalog(
        _catalog({'anthropic': _anthropic, 'deepseek': _deepseek}),
      );
      final anthropic = list.firstWhere((e) => e.id == 'anthropic');
      final deepseek = list.firstWhere((e) => e.id == 'deepseek');

      expect(
        anthropic.models.single.protocol,
        AssistantProviderType.anthropicMessages,
      );
      expect(anthropic.models.single.baseUrl, '');
      expect(anthropic.docUrl, 'https://docs.anthropic.com/models');
      expect(anthropic.env, ['ANTHROPIC_API_KEY']);
      expect(anthropic.logoUrl, 'https://models.dev/logos/anthropic.svg');

      expect(
        deepseek.models.first.protocol,
        AssistantProviderType.openaiCompletions,
      );
      expect(deepseek.models.first.baseUrl, 'https://api.deepseek.com');
    });

    test('模型元数据解析', () {
      final list = parseModelsDevCatalog(_catalog({'anthropic': _anthropic}));
      final model = list.single.models.single;
      expect(model.id, 'claude-opus-4-5');
      expect(model.name, 'Claude Opus 4.5');
      expect(model.toolCall, isTrue);
      expect(model.reasoning, isTrue);
      expect(model.contextLimit, 200000);
      expect(model.outputLimit, 64000);
      expect(model.inputCost, 5);
      expect(model.outputCost, 25);
      expect(model.cacheReadCost, 0.5);
      expect(model.releaseDate, '2025-11-24');
    });

    test('模型按 tool_call 优先排序', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'p': {
            'npm': '@ai-sdk/openai-compatible',
            'api': 'https://p.example/v1',
            'models': {
              'a-no-tools': {'tool_call': false},
              'b-tools': {'tool_call': true},
            },
          },
        }),
      );
      final models = list.single.models;
      expect(models.map((e) => e.id), ['b-tools', 'a-no-tools']);
    });

    test('过滤已下线模型，保留其他供应商提供的同名模型', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'deepseek': _deepseek,
          'gateway': {
            'npm': '@ai-sdk/openai-compatible',
            'api': 'https://gateway.example/v1',
            'models': {'deepseek-chat': <String, dynamic>{}},
          },
          'minimax-cn': {
            'npm': '@ai-sdk/openai-compatible',
            'api': 'https://api.minimaxi.com/v1',
            'models': {
              'MiniMax-M2.7': <String, dynamic>{},
              'MiniMax-M4': <String, dynamic>{},
            },
          },
          'only-retired': {
            'npm': '@ai-sdk/openai-compatible',
            'api': 'https://retired.example/v1',
            'models': {
              'm': {'status': 'deprecated'},
            },
          },
        }),
      );
      expect(
        {for (final p in list) p.id: p.models.map((m) => m.id).toList()},
        {
          'deepseek': ['deepseek-flash', 'deepseek-v4-pro'],
          'gateway': ['deepseek-chat'],
          'minimax-cn': ['MiniMax-M4'],
        },
      );
    });

    test('Gemini 官方目录使用兼容端点并跳过下线和非对话模型', () {
      final preset = parseModelsDevCatalog(_catalog({'google': _google}))
          .single;
      final model = preset.models.single;
      expect(model.id, 'gemini-4-hydrogen');
      expect(model.protocol, AssistantProviderType.openaiCompletions);
      expect(
        model.baseUrl,
        'https://generativelanguage.googleapis.com/v1beta/openai',
      );
      expect(model.acceptsImage, isTrue);
    });

    test('为百炼北京和新加坡补齐模型，优先使用目录已有条目', () {
      const china = 'https://dashscope.aliyuncs.com/compatible-mode/v1';
      const international =
          'https://dashscope-intl.aliyuncs.com/compatible-mode/v1';
      final presets = parseModelsDevCatalog(
        _catalog({
          'alibaba': {
            'npm': '@ai-sdk/openai-compatible',
            'api': international,
            'models': <String, dynamic>{},
          },
          'alibaba-cn': {
            'npm': '@ai-sdk/openai-compatible',
            'api': china,
            'models': {
              'qwen3.8-27b': {'name': 'From catalog'},
            },
          },
          'gateway': {
            'npm': '@ai-sdk/openai-compatible',
            'api': 'https://gateway.example/v1',
            'models': {'other': <String, dynamic>{}},
          },
        }),
      );
      final byId = {for (final p in presets) p.id: p.models};
      expect(byId['alibaba']!.map((m) => m.id), [
        'qwen3.8-2.4t-a95b',
        'qwen3.8-27b',
      ]);
      expect(
        byId['alibaba']!.map((m) => m.baseUrl),
        everyElement(international),
      );
      final vision = byId['alibaba']!.last;
      expect(vision.acceptsImage, isTrue);
      expect(vision.toolCall, isTrue);
      expect(vision.outputLimit, 131072);
      expect(byId['alibaba-cn']!.map((m) => m.baseUrl), everyElement(china));
      expect(byId['alibaba-cn']!.last.name, 'From catalog');
      expect(byId['gateway']!.single.id, 'other');
    });

    test('原生 SDK 的兼容端点限于已知官方供应商', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'unlisted': {
            'npm': '@ai-sdk/google',
            'models': {'m': <String, dynamic>{}},
          },
          'groq': {
            'npm': '@ai-sdk/groq',
            'models': {
              'qwen/qwen3.8-27b': <String, dynamic>{},
              'groq/compound': <String, dynamic>{},
            },
          },
          'xai': {
            'npm': '@ai-sdk/xai',
            'models': {'grok-4.7': <String, dynamic>{}},
          },
        }),
      );
      expect(list.map((p) => p.id), ['groq', 'xai']);
      final groq = list.first.models.single;
      expect(groq.id, 'qwen/qwen3.8-27b');
      expect(groq.protocol, AssistantProviderType.openaiCompletions);
      expect(groq.baseUrl, 'https://api.groq.com/openai/v1');
      final xai = list.last.models.single;
      expect(xai.id, 'grok-4.7');
      expect(xai.protocol, AssistantProviderType.openaiResponses);
      expect(xai.baseUrl, 'https://api.x.ai/v1');
    });

    test('OpenAI 省略 shape 时使用 Responses，保留显式 Completions', () {
      final preset = parseModelsDevCatalog(
        _catalog({
          'openai': {
            'npm': '@ai-sdk/openai',
            'models': {
              'gpt-6.2-sol': <String, dynamic>{},
              'completions-model': {
                'provider': {'shape': 'completions'},
              },
              'gpt-4': {'status': 'deprecated'},
            },
          },
        }),
      ).single;
      expect(
        {for (final m in preset.models) m.id: m.protocol},
        {
          'completions-model': AssistantProviderType.openaiCompletions,
          'gpt-6.2-sol': AssistantProviderType.openaiResponses,
        },
      );
    });
  });

  group('模型级路由覆盖（models.*.provider）', () {
    const gateway = {
      'id': 'gateway',
      'npm': '@ai-sdk/openai-compatible',
      'api': 'https://gw.example/api/v1',
      'name': 'Gateway',
      'doc': 'https://gw.example/docs',
      'models': {
        'claude': {
          'id': 'claude',
          'name': 'Claude',
          'tool_call': true,
          'provider': {
            'npm': '@ai-sdk/anthropic',
            'api': 'https://gw.example/api/anthropic/v1',
          },
        },
        'gpt': {
          'id': 'gpt',
          'name': 'GPT',
          'tool_call': true,
          'provider': {'npm': '@ai-sdk/openai', 'shape': 'responses'},
        },
        'plain': {'id': 'plain', 'name': 'Plain', 'tool_call': true},
        'gemini': {
          'id': 'gemini',
          'name': 'Gemini',
          'tool_call': true,
          'provider': {'npm': '@ai-sdk/google'},
        },
      },
    };

    test('协议与 baseUrl 按模型解析，而不是按供应商', () {
      final preset = parseModelsDevCatalog(_catalog({'gateway': gateway}))
          .single;
      LlmModelPreset model(String id) =>
          preset.models.firstWhere((m) => m.id == id);

      expect(model('claude').protocol, AssistantProviderType.anthropicMessages);
      expect(model('claude').baseUrl, 'https://gw.example/api/anthropic/v1');

      expect(model('gpt').protocol, AssistantProviderType.openaiResponses);
      expect(model('gpt').baseUrl, 'https://gw.example/api/v1');

      expect(model('plain').protocol, AssistantProviderType.openaiCompletions);
      expect(model('plain').baseUrl, 'https://gw.example/api/v1');
    });

    test('协议不支持的模型被剔除，不留给用户去撞墙', () {
      final preset = parseModelsDevCatalog(_catalog({'gateway': gateway}))
          .single;
      expect(preset.models.map((e) => e.id), isNot(contains('gemini')));
    });
  });

  group('白名单与 baseUrl 归一', () {
    test('openrouter / merge-gateway 在名单内（schema 允许它们带 api）', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'openrouter': {
            'id': 'openrouter',
            'npm': '@openrouter/ai-sdk-provider',
            'api': 'https://openrouter.ai/api/v1',
            'name': 'OpenRouter',
            'doc': 'https://openrouter.ai/docs',
            'models': {
              'x': {'id': 'x', 'name': 'X', 'tool_call': true},
            },
          },
        }),
      );
      expect(
        list.single.models.single.protocol,
        AssistantProviderType.openaiCompletions,
      );
      expect(list.single.models.single.baseUrl, 'https://openrouter.ai/api/v1');
    });

    test('openai-compatible 缺 api 整条丢弃，绝不能落空回退官方端点', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'noapi': {
            'id': 'noapi',
            'npm': '@ai-sdk/openai-compatible',
            'name': 'No API',
            'doc': 'https://example.com',
            'models': {
              'm': {'id': 'm', 'name': 'M', 'tool_call': true},
            },
          },
        }),
      );
      expect(list, isEmpty);
    });

    test('模型覆盖成 anthropic 但没给 api 时同样丢弃', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'gw': {
            'id': 'gw',
            'npm': 'ai-gateway-provider',
            'name': 'Gateway',
            'doc': 'https://example.com',
            'models': {
              'claude': {
                'id': 'claude',
                'name': 'Claude',
                'tool_call': true,
                'provider': {'npm': '@ai-sdk/anthropic'},
              },
            },
          },
        }),
      );
      expect(list, isEmpty);
    });

    test('baseUrl 带 \${VAR} 占位符的模型剔掉——用户没有地方替换它', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'neon': {
            'id': 'neon',
            'npm': '@ai-sdk/openai-compatible',
            'api': r'${NEON_BASE}/v1',
            'name': 'Neon',
            'doc': 'https://example.com',
            'models': {
              'm': {'id': 'm', 'name': 'M', 'tool_call': true},
            },
          },
        }),
      );
      expect(list, isEmpty);
    });

    test('供应商 npm 不在名单，但模型覆盖给全了 npm + api 则放行', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'azure': {
            'id': 'azure',
            'npm': '@ai-sdk/azure',
            'name': 'Azure',
            'doc': 'https://example.com',
            'models': {
              'kimi': {
                'id': 'kimi',
                'name': 'Kimi',
                'tool_call': true,
                'provider': {
                  'npm': '@ai-sdk/openai-compatible',
                  'api': 'https://x.services.ai.azure.com/models',
                  'shape': 'completions',
                },
              },
            },
          },
        }),
      );
      final model = list.single.models.single;
      expect(model.protocol, AssistantProviderType.openaiCompletions);
      expect(model.baseUrl, 'https://x.services.ai.azure.com/models');
    });

    test('api 误写成完整端点时削掉尾巴（bailing 那种）', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'bailing': {
            'id': 'bailing',
            'npm': '@ai-sdk/openai-compatible',
            'api': 'https://api.tbox.cn/api/llm/v1/chat/completions',
            'name': 'Bailing',
            'doc': 'https://example.com',
            'models': {
              'm': {'id': 'm', 'name': 'M', 'tool_call': true},
            },
          },
        }),
      );
      expect(
        list.single.models.single.baseUrl,
        'https://api.tbox.cn/api/llm/v1',
      );
    });
  });

  group('目录字段取全', () {
    test('reasoning_options / modalities / interleaved / status 都解析出来', () {
      final list = parseModelsDevCatalog(
        _catalog({
          'p': {
            'id': 'p',
            'npm': '@ai-sdk/openai-compatible',
            'api': 'https://p.example/v1',
            'name': 'P',
            'doc': 'https://p.example',
            'models': {
              'm': {
                'id': 'm',
                'name': 'M',
                'tool_call': true,
                'reasoning': true,
                'reasoning_options': [
                  {
                    'type': 'effort',
                    'values': ['low', 'medium', 'high'],
                  },
                  {'type': 'budget_tokens', 'min': 1024},
                ],
                'modalities': {
                  'input': ['text', 'image', 'pdf'],
                  'output': ['text'],
                },
                'interleaved': {'field': 'reasoning_content'},
                'status': 'beta',
                'temperature': false,
                'structured_output': true,
                'limit': {'context': 200000, 'input': 180000, 'output': 32000},
                'cost': {
                  'input': 1,
                  'output': 2,
                  'cache_read': 0.1,
                  'cache_write': 1.25,
                },
              },
            },
          },
        }),
      );
      final m = list.single.models.single;
      expect(m.reasoningOptions, hasLength(2));
      expect(m.reasoningOptions!.first.type, ReasoningControlType.effort);
      expect(m.reasoningOptions!.first.values, ['low', 'medium', 'high']);
      expect(m.reasoningOptions!.last.type, ReasoningControlType.budgetTokens);
      expect(m.reasoningOptions!.last.min, 1024);
      expect(m.inputModalities, ['text', 'image', 'pdf']);
      expect(m.acceptsImage, isTrue);
      expect(m.interleavedField, 'reasoning_content');
      expect(m.status, 'beta');
      expect(m.temperature, isFalse);
      expect(m.structuredOutput, isTrue);
      expect(m.inputLimit, 180000);
      expect(m.cacheWriteCost, 1.25);
    });
  });

  group('目录缓存和刷新', () {
    late MemoryKVStorage kv;

    setUp(() {
      kv = MemoryKVStorage();
      getIt.pushNewScope(init: (gi) => gi.registerSingleton<IKVStorage>(kv));
    });

    tearDown(() => getIt.popScope());

    void warmCache() {
      MoodiaryKVs.llmPresetCache.set(
        jsonEncode(
          parseModelsDevCatalog(_catalog({'anthropic': _anthropic}))
              .map((e) => e.toJson())
              .toList(),
        ),
      );
    }

    test('刷新失败时如实抛错，不拿旧缓存冒充成功', () async {
      warmCache();
      final repo = LlmPresetRepository(
        _StubHttp(() => throw const HttpException(.connection, 'offline')),
      );
      await expectLater(repo.refresh(), throwsA(isA<HttpException>()));
    });

    test('load 命中未过期的新缓存时不发请求', () async {
      final http = _StubHttp(() async => _catalog({'anthropic': _anthropic}));
      final repo = LlmPresetRepository(http);
      await repo.refresh();
      final presets = await repo.load();
      expect(presets.single.id, 'anthropic');
      expect(http.calls, 1);
    });

    test('旧格式缓存即使刚下载过也会刷新一次', () async {
      warmCache();
      MoodiaryKVs.llmPresetCacheAt.set(DateTime.now().millisecondsSinceEpoch);
      final http = _StubHttp(() async => _catalog({'deepseek': _deepseek}));
      final repo = LlmPresetRepository(http);
      final presets = await repo.load();
      expect(presets.single.id, 'deepseek');
      await repo.load();
      expect(http.calls, 1);
    });

    test('过期缓存自动更新，刷新失败时沿用上次结果和时间', () async {
      var response = _catalog({'anthropic': _anthropic});
      final http = _StubHttp(() async {
        if (response.isEmpty) throw const HttpException(.connection, 'offline');
        return response;
      });
      final repo = LlmPresetRepository(http);
      await repo.refresh();
      final expired = DateTime.now()
          .subtract(const Duration(days: 2))
          .millisecondsSinceEpoch;
      MoodiaryKVs.llmPresetCacheAt.set(expired);

      response = '';
      expect((await repo.load()).single.id, 'anthropic');
      expect(repo.cachedAt, expired);

      response = _catalog({'deepseek': _deepseek});
      expect((await repo.load()).single.id, 'deepseek');
      expect(repo.cachedAt, greaterThan(expired));
      expect(http.calls, 3);
    });

    test('旧缓存也立即隐藏下线模型', () {
      final models = LlmProviderPreset.fromModelsDev('deepseek', _deepseek)!;
      MoodiaryKVs.llmPresetCache.set(jsonEncode([models.toJson()]));
      final http = _StubHttp(
        () => throw StateError('unexpected network request'),
      );
      final repo = LlmPresetRepository(http);
      expect(repo.cachedPresets().single.models.map((m) => m.id), [
        'deepseek-flash',
        'deepseek-v4-pro',
      ]);
      expect(http.calls, 0);
    });

    test('空目录刷新失败并保留旧缓存', () async {
      warmCache();
      final repo = LlmPresetRepository(_StubHttp(() async => '{}'));
      await expectLater(repo.refresh(), throwsFormatException);
      expect(repo.cachedPresets().single.id, 'anthropic');
    });

    test('缓存为空时 load 把网络错误透出去', () async {
      final repo = LlmPresetRepository(
        _StubHttp(() => throw const HttpException(.timeout, 'slow')),
      );
      await expectLater(repo.load(), throwsA(isA<HttpException>()));
    });

    test('在途的刷新会被合并成一次请求', () async {
      final http = _StubHttp(() async => _catalog({'anthropic': _anthropic}));
      final repo = LlmPresetRepository(http);
      final results = await Future.wait([repo.refresh(), repo.refresh()]);
      expect(http.calls, 1);
      expect(results.first.single.id, 'anthropic');
      expect(results.last.single.id, 'anthropic');
      await repo.refresh();
      expect(http.calls, 2);
    });
  });
}

class _StubHttp extends IHttpClient {
  _StubHttp(this._responder);

  final Future<String> Function() _responder;

  int calls = 0;

  @override
  Future<HttpResponse<T>> request<T>(
    HttpMethod method,
    String url, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? headers,
    HttpBody? body,
    Duration? timeout,
    bool silent = false,
    bool plainText = false,
  }) async {
    calls++;
    return HttpResponse<T>(statusCode: 200, data: await _responder() as T);
  }

  @override
  Future<HttpResponse<Uint8List>> requestBytes(
    HttpMethod method,
    String url, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? headers,
    HttpBody? body,
    Duration? timeout,
    bool silent = false,
    bool? throwOnStatus,
  }) => throw UnimplementedError();

  @override
  Future<void> downloadFile(
    String url,
    String destPath, {
    Map<String, dynamic>? headers,
    void Function(int received, int total)? onProgress,
    Duration? timeout,
    bool silent = false,
    CancelToken? cancel,
  }) => throw UnimplementedError();

  @override
  Future<HttpResponse<Uint8List>> uploadFile(
    String url, {
    required String filePath,
    HttpMethod method = .post,
    Map<String, dynamic>? headers,
    void Function(int sent, int total)? onProgress,
    Duration? timeout,
    bool silent = false,
    bool? throwOnStatus,
    CancelToken? cancel,
  }) => throw UnimplementedError();
}
