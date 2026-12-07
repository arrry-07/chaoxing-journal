import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/feedback_submission_service.dart';

const _envelope = {
  'v': 1,
  'alg': 'AES-256-GCM',
  'n': 'test',
  'c': 'test',
  't': 'test',
};
const _item = {
  'entry_id': 'remote-item',
  'version': 3,
  'seq': 46,
  'deleted': true,
  'envelope': _envelope,
};

const _operation = CloudSyncPushOperation(
  entryId: 'new-item',
  expectedVersion: 0,
  deleted: false,
  envelope: _envelope,
);
const _remoteOperation = CloudSyncPushOperation(
  entryId: 'remote-item',
  expectedVersion: 2,
  deleted: false,
  envelope: _envelope,
);

const _feedback = FeedbackEndpointConfig(
  baseUrl: 'https://feedback.example',
  publishableKey: 'sb_publishable_fixture',
);

void main() {
  late CloudSyncKeyMaterial keys;
  setUpAll(() async {
    keys = await CloudSyncKeyMaterial.derive(
      masterKey: Uint8List(32),
      accountHash: List.filled(64, 'a').join(),
    );
  });

  test(
    'settings pull uses its RPC and rejects invalid IDs, deletes and cursors',
    () async {
      final row = {..._item, 'entry_id': 'pins-38', 'deleted': false};
      var reply = <String, Object?>{
        'items': [row],
        'next_since_seq': 46,
        'has_more': false,
      };
      final transport = SupabaseCloudSettingsTransport(
        feedbackConfig: _feedback,
        adapter: _Adapter((request) {
          expect(request.uri.path, '/rest/v1/rpc/cloud_sync_settings_pull_v2');
          return _json(200, reply);
        }),
      );
      addTearDown(transport.dispose);
      Future<CloudSyncPullPage> pull() =>
          transport.pull(keys: keys, sinceSeq: 42, limit: 100);
      expect((await pull()).items.single.entryId, 'pins-38');
      final coursework = keys.workEntryId('cx:work:1:2:3');
      reply['items'] = [
        {...row, 'entry_id': coursework},
      ];
      expect((await pull()).items.single.entryId, coursework);
      for (final malformed in [
        {
          'items': [
            {...row, 'entry_id': 'pins-39'},
          ],
        },
        {
          'items': [
            {...row, 'entry_id': 'manual-key'},
          ],
        },
        {
          'items': [
            {...row, 'deleted': true},
          ],
        },
        {'next_since_seq': 47},
        {'has_more': true},
      ]) {
        reply = {
          'items': [row],
          'next_since_seq': 46,
          'has_more': false,
          ...malformed,
        };
        await expectLater(
          pull(),
          throwsA(_failure(CloudSyncStatus.invalidRemoteData)),
        );
      }
    },
  );

  test('settings push requires comprehensive unique matching ACKs', () async {
    final id = keys.courseEntryId('1:1');
    final ack = {'entry_id': id, 'version': 1, 'seq': 46};
    var applied = [ack];
    final transport = SupabaseCloudSettingsTransport(
      feedbackConfig: _feedback,
      adapter: _Adapter((request) {
        expect(request.uri.path, '/rest/v1/rpc/cloud_sync_settings_push');
        return _json(200, {'applied': applied, 'conflicts': []});
      }),
    );
    addTearDown(transport.dispose);
    Future<CloudSyncPushResult> push() => transport.push(
      keys: keys,
      operations: [
        CloudSyncPushOperation(
          entryId: id,
          expectedVersion: 0,
          deleted: false,
          envelope: _envelope,
        ),
      ],
    );
    expect((await push()).applied.single.entryId, id);
    for (final invalid in [
      <Map<String, Object>>[],
      [ack, ack],
      [
        {...ack, 'version': 2},
      ],
      [
        {...ack, 'entry_id': keys.courseEntryId('1:2')},
      ],
    ]) {
      applied = invalid;
      await expectLater(
        push(),
        throwsA(_failure(CloudSyncStatus.invalidRemoteData)),
      );
    }
  });

  test(
    'settings accepts unknown outer and row fields from a newer server',
    () async {
      final id = keys.courseEntryId('1:1');
      final transport = SupabaseCloudSettingsTransport(
        feedbackConfig: _feedback,
        adapter: _Adapter(
          (_) => _json(409, {
            'applied': [],
            'conflicts': [
              {
                'entry_id': id,
                'futureReceiptField': 17,
                'applied_earlier': true,
                'current': {
                  ..._item,
                  'entry_id': id,
                  'deleted': false,
                  'futureRowField': 42,
                },
              },
            ],
          }),
        ),
      );
      addTearDown(transport.dispose);
      final result = await transport.push(
        keys: keys,
        operations: [
          CloudSyncPushOperation(
            entryId: id,
            expectedVersion: 0,
            deleted: false,
            envelope: _envelope,
          ),
        ],
      );
      expect(result.conflicts.single.current?.entryId, id);
      expect(result.conflicts.single.appliedEarlier, isTrue);
    },
  );

  test(
    'coursework partial 409 and capacity remain distinct from pins',
    () async {
      final accepted = keys.workEntryId('cx:work:1:2:3');
      final rejected = keys.workEntryId('cx:activity:1:2:4');
      var capacity = false;
      final transport = SupabaseCloudSettingsTransport(
        feedbackConfig: _feedback,
        adapter: _Adapter(
          (_) => capacity
              ? _json(422, {'error': 'cloud_sync_coursework_capacity'})
              : _json(409, {
                  'applied': [
                    {'entry_id': accepted, 'version': 1, 'seq': 45},
                  ],
                  'conflicts': [
                    {
                      'entry_id': rejected,
                      'current': null,
                      'applied_earlier': false,
                    },
                  ],
                }),
        ),
      );
      addTearDown(transport.dispose);
      Future<CloudSyncPushResult> push() => transport.push(
        keys: keys,
        operations: [
          for (final id in [accepted, rejected])
            CloudSyncPushOperation(
              entryId: id,
              expectedVersion: 0,
              deleted: false,
              envelope: _envelope,
            ),
        ],
      );
      expect((await push()).conflicts.single.appliedEarlier, isFalse);
      capacity = true;
      await expectLater(
        push(),
        throwsA(
          isA<CloudSyncTransportException>().having(
            (error) => error.courseworkCapacity,
            'coursework capacity',
            true,
          ),
        ),
      );
    },
  );

  test('pull posts the M4 parameters with only the two auth headers', () async {
    final transport = SupabaseCloudSyncTransport(
      feedbackConfig: _feedback,
      baseUrl: '',
      publishableKey: '',
      adapter: _Adapter((request) {
        expect(request.method, 'POST');
        expect(
          request.uri.toString(),
          'https://feedback.example/rest/v1/rpc/cloud_sync_pull',
        );
        expect(request.headers['apikey'], 'sb_publishable_fixture');
        expect(request.headers['x-sync-auth'], keys.authProof);
        expect(request.headers.containsKey('Authorization'), isFalse);
        expect(request.contentType, Headers.jsonContentType);
        expect(request.followRedirects, isFalse);
        expect(request.data, {
          'p_vault_id': keys.vaultId,
          'p_since_seq': 42,
          'p_limit': 100,
        });
        return _json(200, {
          'items': [_item],
          'next_since_seq': 46,
          'has_more': false,
        });
      }),
    );
    addTearDown(transport.dispose);
    final page = await transport.pull(keys: keys, sinceSeq: 42, limit: 100);
    expect(page.nextSinceSeq, 46);
    expect(page.hasMore, isFalse);
    expect(page.items.single.entryId, 'remote-item');
    expect(page.items.single.version, 3);
    expect(page.items.single.seq, 46);
    expect(page.items.single.deleted, isTrue);
    expect(page.items.single.envelope, _envelope);
  });

  test('409 decodes partial success with live and null current rows', () async {
    final transport = SupabaseCloudSyncTransport(
      feedbackConfig: _feedback,
      baseUrl: 'https://sync.example/',
      publishableKey: 'sb_publishable_override_fixture',
      adapter: _Adapter((request) {
        expect(
          request.uri.toString(),
          'https://sync.example/rest/v1/rpc/cloud_sync_push',
        );
        expect(request.headers['apikey'], 'sb_publishable_override_fixture');
        expect(request.headers['x-sync-auth'], keys.authProof);
        expect(request.headers.containsKey('Authorization'), isFalse);
        expect(request.data, {
          'p_vault_id': keys.vaultId,
          'p_ops': [
            {
              'entry_id': 'new-item',
              'expected_version': 0,
              'deleted': false,
              'envelope': _envelope,
            },
            {
              'entry_id': 'remote-item',
              'expected_version': 2,
              'deleted': false,
              'envelope': _envelope,
            },
            {
              'entry_id': 'missing-item',
              'expected_version': 1,
              'deleted': true,
              'envelope': _envelope,
            },
          ],
        });
        return _json(409, {
          'applied': [
            {'entry_id': 'new-item', 'version': 1, 'seq': 47},
          ],
          'conflicts': [
            {'entry_id': 'remote-item', 'current': _item},
            {'entry_id': 'missing-item', 'current': null},
          ],
        });
      }),
    );
    addTearDown(transport.dispose);
    final result = await transport.push(
      keys: keys,
      operations: [
        _operation,
        _remoteOperation,
        const CloudSyncPushOperation(
          entryId: 'missing-item',
          expectedVersion: 1,
          deleted: true,
          envelope: _envelope,
        ),
      ],
    );
    expect(result.applied.single.entryId, 'new-item');
    expect(result.applied.single.version, 1);
    expect(result.applied.single.seq, 47);
    expect(result.conflicts.first.current?.seq, 46);
    expect(result.conflicts.last.entryId, 'missing-item');
    expect(result.conflicts.last.current, isNull);
  });

  test('unconfigured service stops before opening an HTTP request', () async {
    final transport = SupabaseCloudSyncTransport(
      feedbackConfig: const FeedbackEndpointConfig(publishableKey: ''),
      baseUrl: '',
      publishableKey: '',
      adapter: _Adapter((_) => fail('unexpected HTTP request')),
    );
    addTearDown(transport.dispose);
    expect(transport.isConfigured, isFalse);
    await expectLater(
      transport.pull(keys: keys, sinceSeq: 0, limit: 100),
      throwsA(_failure(CloudSyncStatus.notConfigured)),
    );
  });

  for (final (code, status) in [
    (307, CloudSyncStatus.unavailable),
    (401, CloudSyncStatus.authenticationFailed),
    (413, CloudSyncStatus.invalidLocalData),
    (422, CloudSyncStatus.capacityExceeded),
    (429, CloudSyncStatus.rateLimited),
    (503, CloudSyncStatus.unavailable),
  ]) {
    test('HTTP $code returns a sanitized $status', () async {
      final transport = SupabaseCloudSyncTransport(
        feedbackConfig: _feedback,
        baseUrl: '',
        publishableKey: '',
        adapter: _Adapter((request) {
          expect(request.followRedirects, isFalse);
          return _json(code, {
            'error': 'cloud_sync_vault_capacity',
            'details': keys.authProof,
          });
        }),
      );
      addTearDown(transport.dispose);
      await expectLater(
        transport.push(keys: keys, operations: [_operation]),
        throwsA(
          _failure(status).having(
            (e) => e.toString().contains(keys.authProof),
            'contains auth proof',
            isFalse,
          ),
        ),
      );
    });
  }

  test('Dio timeout does not expose the request or response', () async {
    final transport = SupabaseCloudSyncTransport(
      feedbackConfig: _feedback,
      baseUrl: '',
      publishableKey: '',
      adapter: _Adapter(
        (request) => throw DioException.receiveTimeout(
          timeout: const Duration(seconds: 12),
          requestOptions: request,
          error: keys.authProof,
        ),
      ),
    );
    addTearDown(transport.dispose);
    await expectLater(
      transport.pull(keys: keys, sinceSeq: 0, limit: 100),
      throwsA(
        _failure(CloudSyncStatus.unavailable).having(
          (e) => e.toString().contains(keys.authProof),
          'contains auth proof',
          isFalse,
        ),
      ),
    );
  });

  test(
    'rejects wrong wire types and inconsistent conflict responses',
    () async {
      final responses = [
        _json(200, {
          'items': [_item],
          'next_since_seq': '46',
          'has_more': false,
        }),
        _json(200, {
          'applied': [],
          'conflicts': [
            {'entry_id': 'remote-item', 'current': _item},
          ],
        }),
        _json(409, {
          'applied': [],
          'conflicts': [
            {'entry_id': 'other-item', 'current': _item},
          ],
        }),
      ];
      final transport = SupabaseCloudSyncTransport(
        feedbackConfig: _feedback,
        baseUrl: '',
        publishableKey: '',
        adapter: _Adapter((_) => responses.removeAt(0)),
      );
      addTearDown(transport.dispose);
      await expectLater(
        transport.pull(keys: keys, sinceSeq: 0, limit: 100),
        throwsA(_failure(CloudSyncStatus.invalidRemoteData)),
      );
      for (var i = 0; i < 2; i++) {
        await expectLater(
          transport.push(keys: keys, operations: [_remoteOperation]),
          throwsA(_failure(CloudSyncStatus.invalidRemoteData)),
        );
      }
    },
  );
}

TypeMatcher<CloudSyncTransportException> _failure(CloudSyncStatus status) =>
    isA<CloudSyncTransportException>().having(
      (e) => e.status,
      'status',
      status,
    );

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final FutureOr<ResponseBody> Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);

  @override
  void close({bool force = false}) {}
}
