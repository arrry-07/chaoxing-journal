import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/cloud_sync_state.dart';
import 'cloud_sync_crypto.dart';
import 'supabase_endpoint_config.dart';

const cloudSyncPullLimit = 100;
const cloudSyncPushLimit = 50;
const cloudSyncMaxExpectedVersion = 2147483646;

class CloudSyncRemoteItem {
  const CloudSyncRemoteItem({
    required this.entryId,
    required this.version,
    required this.seq,
    required this.deleted,
    required this.envelope,
  });

  final String entryId;
  final int version;
  final int seq;
  final bool deleted;
  final Object? envelope;

  factory CloudSyncRemoteItem._fromJson(Object? value) {
    if (value
        case {
          'entry_id': final String id,
          'version': final int version,
          'seq': final int seq,
          'deleted': final bool deleted,
          'envelope': final Map<String, Object?> envelope,
        } when isCloudSyncEntryId(id) && version > 0 && seq > 0) {
      return CloudSyncRemoteItem(
        entryId: id,
        version: version,
        seq: seq,
        deleted: deleted,
        envelope: envelope,
      );
    }
    throw _invalidResponse;
  }
}

class CloudSyncPullPage {
  const CloudSyncPullPage({
    required this.items,
    required this.nextSinceSeq,
    required this.hasMore,
  });

  final List<CloudSyncRemoteItem> items;
  final int nextSinceSeq;
  final bool hasMore;
}

class CloudSyncPushOperation {
  const CloudSyncPushOperation({
    required this.entryId,
    required this.expectedVersion,
    required this.deleted,
    required this.envelope,
  });

  final String entryId;
  final int expectedVersion;
  final bool deleted;
  final Map<String, Object?> envelope;

  Map<String, Object?> toJson() => {
        'entry_id': entryId,
        'expected_version': expectedVersion,
        'deleted': deleted,
        'envelope': envelope,
      };
}

class CloudSyncPushAck {
  const CloudSyncPushAck({
    required this.entryId,
    required this.version,
    required this.seq,
  });

  final String entryId;
  final int version;
  final int seq;
}

class CloudSyncPushConflict {
  const CloudSyncPushConflict({
    required this.entryId,
    required this.current,
    this.appliedEarlier = false,
  });

  final String entryId;
  final CloudSyncRemoteItem? current;
  final bool appliedEarlier;
}

class CloudSyncPushResult {
  const CloudSyncPushResult({required this.applied, required this.conflicts});

  final List<CloudSyncPushAck> applied;
  final List<CloudSyncPushConflict> conflicts;
}

/// A sanitized failure. Dio errors and server response bodies stay private.
class CloudSyncTransportException implements Exception {
  const CloudSyncTransportException(this.status) : courseworkCapacity = false;
  const CloudSyncTransportException.courseworkCapacity()
      : status = CloudSyncStatus.capacityExceeded,
        courseworkCapacity = true;

  final CloudSyncStatus status;
  final bool courseworkCapacity;

  @override
  String toString() => 'CloudSyncTransportException: ${status.name}';
}

const _invalidResponse =
    CloudSyncTransportException(CloudSyncStatus.invalidRemoteData);

abstract interface class CloudSyncTransport {
  bool get isConfigured;

  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  });

  Future<CloudSyncPushResult> push({
    required CloudSyncKeyMaterial keys,
    required List<CloudSyncPushOperation> operations,
  });
}

class SupabaseCloudSyncTransport implements CloudSyncTransport {
  SupabaseCloudSyncTransport({
    SupabaseEndpointConfig feedbackConfig = const SupabaseEndpointConfig(),
    String baseUrl =
        const String.fromEnvironment('CLOUD_SYNC_SUPABASE_BASE_URL'),
    String publishableKey =
        const String.fromEnvironment('CLOUD_SYNC_SUPABASE_PUBLISHABLE_KEY'),
    HttpClientAdapter? adapter,
  })  : _config = SupabaseEndpointConfig(
          baseUrl: baseUrl.isEmpty ? feedbackConfig.baseUrl : baseUrl,
          publishableKey: publishableKey.isEmpty
              ? feedbackConfig.publishableKey
              : publishableKey,
        ),
        _dio = SupabaseEndpointConfig.createDioClient(adapter: adapter);

  final SupabaseEndpointConfig _config;
  final Dio _dio;

  @override
  bool get isConfigured => _config.isConfigured;

  @override
  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  }) async {
    final (_, body) = await _post('cloud_sync_pull', keys, {
      'p_since_seq': sinceSeq,
      'p_limit': limit,
    });
    if (body
        case {
          'items': final List<Object?> items,
          'next_since_seq': final int next,
          'has_more': final bool hasMore,
        }) {
      return CloudSyncPullPage(
        items: items.map(CloudSyncRemoteItem._fromJson).toList(),
        nextSinceSeq: next,
        hasMore: hasMore,
      );
    }
    throw _invalidResponse;
  }

  @override
  Future<CloudSyncPushResult> push({
    required CloudSyncKeyMaterial keys,
    required List<CloudSyncPushOperation> operations,
  }) async {
    final (status, body) = await _post(
        'cloud_sync_push',
        keys,
        {
          'p_ops': operations.map((op) => op.toJson()).toList(),
        },
        allowsConflict: true);
    if (body
        case {
          'applied': final List<Object?> applied,
          'conflicts': final List<Object?> conflicts,
        } when conflicts.isNotEmpty == (status == 409)) {
      final acks = <CloudSyncPushAck>[];
      final rejected = <CloudSyncPushConflict>[];
      for (final ack in applied) {
        if (ack
            case {
              'entry_id': final String id,
              'version': final int version,
              'seq': final int seq,
            } when isCloudSyncEntryId(id) && version > 0 && seq > 0) {
          acks.add(CloudSyncPushAck(entryId: id, version: version, seq: seq));
        } else {
          throw _invalidResponse;
        }
      }
      for (final conflict in conflicts) {
        if (conflict
            case {
              'entry_id': final String id,
              'current': final Object? raw,
            } when isCloudSyncEntryId(id)) {
          final current =
              raw == null ? null : CloudSyncRemoteItem._fromJson(raw);
          if (current != null && current.entryId != id) throw _invalidResponse;
          rejected.add(CloudSyncPushConflict(entryId: id, current: current));
        } else {
          throw _invalidResponse;
        }
      }
      return CloudSyncPushResult(applied: acks, conflicts: rejected);
    }
    throw _invalidResponse;
  }

  Future<(int, Object?)> _post(
    String rpc,
    CloudSyncKeyMaterial keys,
    Map<String, Object?> params, {
    bool allowsConflict = false,
  }) async {
    if (!isConfigured) {
      throw const CloudSyncTransportException(CloudSyncStatus.notConfigured);
    }
    final endpoint = _config.resolveEndpoint('/rest/v1/rpc/$rpc')!;
    final Response<String> response;
    try {
      response = await _dio.postUri<String>(
        endpoint,
        data: {'p_vault_id': keys.vaultId, ...params},
        options: Options(
          contentType: Headers.jsonContentType,
          headers: {
            'apikey': _config.publishableKey,
            'x-sync-auth': keys.authProof,
          },
        ),
      );
    } on DioException {
      throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
    }
    final status = response.statusCode;
    switch (status) {
      case 401 || 403:
        throw const CloudSyncTransportException(
            CloudSyncStatus.authenticationFailed);
      case 429:
        throw const CloudSyncTransportException(CloudSyncStatus.rateLimited);
      case 413:
        throw const CloudSyncTransportException(
            CloudSyncStatus.invalidLocalData);
      case 422:
        switch (_decodeResponse(response.data)) {
          case {'error': 'cloud_sync_vault_capacity'}:
            throw const CloudSyncTransportException(
                CloudSyncStatus.capacityExceeded);
          case {'error': 'cloud_sync_coursework_capacity'}
              when rpc == 'cloud_sync_settings_push':
            throw const CloudSyncTransportException.courseworkCapacity();
        }
        throw const CloudSyncTransportException(
            CloudSyncStatus.invalidLocalData);
      case 200:
      case 409 when allowsConflict:
        return (status!, _decodeResponse(response.data));
      default:
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
    }
  }

  static Object? _decodeResponse(String? raw) {
    if (raw == null) throw _invalidResponse;
    try {
      return jsonDecode(raw);
    } on FormatException {
      throw _invalidResponse;
    }
  }

  void dispose() => _dio.close(force: true);
}

const cloudSettingsPinShardCount = 39;
String cloudSettingsPinId(int slot) => slot == 0 ? 'pins' : 'pins-$slot';

final _settingsId =
    RegExp(r'^(?:pins(?:-[1-9]|-[12][0-9]|-3[0-8])?|[cw]-[0-9a-f]{40})$');
bool isCloudSettingsEntryId(String id) => _settingsId.hasMatch(id);

enum CloudSettingsEntryKind {
  pins,
  course,
  coursework;

  /// The caller validates the setting ID before dispatch.
  static CloudSettingsEntryKind of(String id) {
    if (id.startsWith('c-')) return course;
    if (id.startsWith('w-')) return coursework;
    return pins;
  }
}

/// Uses the same request settings and status mapping as the manual endpoint.
/// Settings rows and receipts use a separate, stricter wire contract.
class SupabaseCloudSettingsTransport extends SupabaseCloudSyncTransport {
  SupabaseCloudSettingsTransport({
    super.feedbackConfig,
    super.baseUrl,
    super.publishableKey,
    super.adapter,
  });

  static CloudSyncRemoteItem _readRow(Object? value) {
    if (value
        case {
          'entry_id': final String id,
          'version': final int version,
          'seq': final int seq,
          'deleted': false,
          'envelope': final Map<String, Object?> envelope,
        } when isCloudSettingsEntryId(id) && version > 0 && seq > 0) {
      return CloudSyncRemoteItem(
        entryId: id,
        version: version,
        seq: seq,
        deleted: false,
        envelope: envelope,
      );
    }
    throw _invalidResponse;
  }

  @override
  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  }) async {
    final (_, body) = await _post('cloud_sync_settings_pull_v2', keys, {
      'p_since_seq': sinceSeq,
      'p_limit': limit,
    });
    if (body
        case {
          'items': final List<Object?> items,
          'next_since_seq': final int next,
          'has_more': final bool hasMore,
        } when items.length <= limit && (!hasMore || items.length == limit)) {
      var cursor = sinceSeq;
      final ids = <String>{};
      final rows = <CloudSyncRemoteItem>[];
      for (final item in items) {
        final row = _readRow(item);
        if (row.seq <= cursor || !ids.add(row.entryId)) throw _invalidResponse;
        cursor = row.seq;
        rows.add(row);
      }
      if (next == cursor) {
        return CloudSyncPullPage(
            items: rows, nextSinceSeq: next, hasMore: hasMore);
      }
    }
    throw _invalidResponse;
  }

  @override
  Future<CloudSyncPushResult> push({
    required CloudSyncKeyMaterial keys,
    required List<CloudSyncPushOperation> operations,
  }) async {
    final (status, body) = await _post(
      'cloud_sync_settings_push',
      keys,
      {'p_ops': operations.map((op) => op.toJson()).toList()},
      allowsConflict: true,
    );
    if (body
        case {
          'applied': final List<Object?> applied,
          'conflicts': final List<Object?> conflicts,
        } when conflicts.isNotEmpty == (status == 409)) {
      final remaining = {
        for (final op in operations) op.entryId: op.expectedVersion
      };
      final acks = <CloudSyncPushAck>[];
      final rejected = <CloudSyncPushConflict>[];
      final sequences = <int>{};
      for (final ack in applied) {
        if (ack
            case {
              'entry_id': final String id,
              'version': final int version,
              'seq': final int seq,
            }
            when version > 0 &&
                remaining.remove(id) == version - 1 &&
                seq > 0 &&
                sequences.add(seq)) {
          acks.add(CloudSyncPushAck(entryId: id, version: version, seq: seq));
        } else {
          throw _invalidResponse;
        }
      }
      for (final conflict in conflicts) {
        if (conflict
            case {'entry_id': final String id, 'current': final Object? raw}
            when remaining.remove(id) != null) {
          final current = raw == null ? null : _readRow(raw);
          if (current != null && current.entryId != id) throw _invalidResponse;
          rejected.add(CloudSyncPushConflict(
            entryId: id,
            current: current,
            appliedEarlier: conflict['applied_earlier'] == true,
          ));
        } else {
          throw _invalidResponse;
        }
      }
      final pinBatch = operations.any(
        (op) =>
            CloudSettingsEntryKind.of(op.entryId) ==
            CloudSettingsEntryKind.pins,
      );
      if (remaining.isEmpty &&
          !(pinBatch && acks.isNotEmpty && rejected.isNotEmpty)) {
        return CloudSyncPushResult(applied: acks, conflicts: rejected);
      }
    }
    throw _invalidResponse;
  }
}
