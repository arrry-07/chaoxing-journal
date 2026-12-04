"""Offline guardrails for all cloud-sync SQL migrations. SQL behavior is checked in PostgreSQL."""

import re
import unittest
from pathlib import Path


class CloudSyncMigrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        migrations_dir = Path(__file__).resolve().parents[1] / "supabase" / "migrations"
        manual_path = migrations_dir / "202612010001_cloud_sync_manual_entries.sql"
        settings_path = migrations_dir / "202612020001_cloud_sync_settings.sql"
        for path in (manual_path, settings_path):
            if not path.is_file():
                raise AssertionError(f"Cloud sync migration must exist: {path}")
        cls.manual_sql = manual_path.read_text(encoding="utf-8").lower()
        cls.settings_sql = settings_path.read_text(encoding="utf-8").lower()

    def test_manual_tables_and_grants_stay_private(self):
        tables = re.findall(r"create table(?: if not exists)? ([\w.]+)", self.manual_sql)
        self.assertIn("cloud_sync_private.manual_items", tables)
        self.assertTrue(all(name.startswith("cloud_sync_private.") for name in tables))
        self.assertNotRegex(self.manual_sql, r"(?m)^grant (?!execute on function)")
        for kind in ("tables", "sequences", "functions"):
            self.assertRegex(
                self.manual_sql,
                rf"revoke all on all {kind} in schema cloud_sync_private\s+"
                r"from public, anon, authenticated, service_role;",
            )
        public_functions = re.findall(
            r"create or replace function public\.(\w+)", self.manual_sql
        )
        self.assertCountEqual(public_functions, ["cloud_sync_pull", "cloud_sync_push"])

    def test_settings_tables_and_grants_stay_private(self):
        tables = re.findall(r"create table(?: if not exists)? ([\w.]+)", self.settings_sql)
        self.assertEqual(tables, ["cloud_sync_private.setting_items"])
        self.assertIn(
            "alter table cloud_sync_private.setting_items enable row level security;",
            self.settings_sql,
        )
        self.assertNotRegex(self.settings_sql, r"(?m)^grant (?!execute on function)")
        self.assertRegex(
            self.settings_sql,
            r"revoke all on table cloud_sync_private\.setting_items\s+"
            r"from public, anon, authenticated, service_role;",
        )
        self.assertRegex(
            self.settings_sql,
            r"revoke all on sequence cloud_sync_private\.setting_items_seq_seq\s+"
            r"from public, anon, authenticated, service_role;",
        )
        public_functions = re.findall(
            r"create or replace function public\.(\w+)", self.settings_sql
        )
        self.assertCountEqual(
            public_functions,
            ["cloud_sync_settings_pull", "cloud_sync_settings_push"],
        )

    def test_rpc_executes_as_definer_with_empty_search_path_and_anon_grant(self):
        for sql, names in (
            (self.manual_sql, ("cloud_sync_pull", "cloud_sync_push")),
            (self.settings_sql, ("cloud_sync_settings_pull", "cloud_sync_settings_push")),
        ):
            for name in names:
                function = rf"public\.{name}\([^;]+?\)"
                self.assertRegex(
                    sql,
                    function
                    + r"\s+returns jsonb[^;]+?security definer set search_path = ''",
                )
                self.assertRegex(
                    sql,
                    rf"revoke all on function {function}\s+"
                    r"from public, anon, authenticated, service_role;",
                )
                self.assertRegex(sql, rf"grant execute on function {function} to anon;")

    def test_proof_and_at_rest_and_request_limits(self):
        for token in (
            "x-sync-auth",
            "sha256(decode(proof, 'hex'))",
            "auth_hash bytea",
            "32768",
            "1000",
            "2147483646",
            "jsonb_array_length(p_ops) not between 1 and 50",
            "rate_events",
            "cf-connecting-ip",
            "retry-after",
            "pg_advisory_xact_lock",
        ):
            with self.subTest(migration="manual", token=token):
                self.assertIn(token, self.manual_sql)
        self.assertNotRegex(self.manual_sql, r"create table[^;]+\bauth_proof\b")

        for token in (
            "cloud_sync_private.request_context(p_vault_id)",
            "p_limit not between 1 and 100",
            "jsonb_array_length(p_ops) not between 1 and 50",
            "2147483646",
            "32768",
            "pin_count <> 39",
            "existing_count + new_count > 2000",
        ):
            with self.subTest(migration="settings", token=token):
                self.assertIn(token, self.settings_sql)
        self.assertNotRegex(self.settings_sql, r"create table[^;]+\bauth_proof\b")


if __name__ == "__main__":
    unittest.main()
