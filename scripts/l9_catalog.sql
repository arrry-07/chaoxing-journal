-- Run the same SELECT in a read-only transaction on each side of the L9 comparison.
SELECT jsonb_build_object(
  'fingerprint_format', 'md5-crlf-to-lf-v1',
  'pg_version', current_setting('server_version'),
  'read_only', current_setting('transaction_read_only'),
  'search_path', current_setting('search_path'),
  'pgcrypto_schema', (SELECT n.nspname
    FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
    WHERE e.extname = 'pgcrypto'),
  'ledger', to_regclass('supabase_migrations.schema_migrations') IS NOT NULL,
  'objects', (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'name', n.nspname || '.' || p.proname,
      'args', pg_get_function_identity_arguments(p.oid),
      'md5', md5(replace(pg_get_functiondef(p.oid), E'\r\n', E'\n')),
      'source_md5', md5(replace(p.prosrc, E'\r\n', E'\n')),
      'has_crlf', strpos(p.prosrc, E'\r\n') > 0,
      'anon', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'service_role', has_function_privilege('service_role', p.oid, 'EXECUTE'),
      'public', EXISTS (
        SELECT FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) acl
        WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE')
    ) ORDER BY n.nspname, p.proname, pg_get_function_identity_arguments(p.oid)), '[]'::jsonb)
    FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'public' AND p.proname IN (
      'cloud_sync_pull', 'cloud_sync_push', 'cloud_sync_settings_pull', 'cloud_sync_settings_pull_v2',
      'cloud_sync_settings_push', 'feedback_claim_notification', 'feedback_finish_notification',
      'feedback_read_reports', 'keepalive_ping'))
    OR (n.nspname = 'feedback_private' AND p.proname IN (
      'enqueue_notification', 'guard_insert', 'has_recovery_code', 'has_sensitive_diagnostics',
      'has_sensitive_text', 'touch_updated_at'))
    OR (n.nspname = 'cloud_sync_private' AND p.proname IN (
      'pull_settings_page', 'reject_request', 'request_context'))
  ),
  'checks', (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'name', conname, 'definition', pg_get_constraintdef(oid), 'validated', convalidated
    ) ORDER BY conname COLLATE "C"), '[]'::jsonb)
    FROM pg_catalog.pg_constraint
    WHERE conrelid = to_regclass('cloud_sync_private.setting_items') AND contype = 'c'
  ),
  'recent_hashes', EXISTS (
    SELECT FROM pg_catalog.pg_attribute WHERE attrelid = to_regclass('cloud_sync_private.setting_items')
    AND attname = 'recent_hashes' AND NOT attisdropped)
) AS snapshot;
