"""Offline guardrails for the cloud-sync migration. SQL behavior is checked in PostgreSQL."""

import re
import unittest
from pathlib import Path


class CloudSyncMigrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = (
            Path(__file__).resolve().parents[1]
            / "supabase/migrations/202612010001_cloud_sync_manual_entries.sql"
        )
        if not path.is_file():
            raise AssertionError("Cloud sync migration must exist")
        cls.sql = path.read_text(encoding="utf-8").lower()

    def test_tables_and_grants_stay_private(self):
        tables = re.findall(r"create table(?: if not exists)? ([\w.]+)", self.sql)
        self.assertIn("cloud_sync_private.manual_items", tables)
        self.assertTrue(all(name.startswith("cloud_sync_private.") for name in tables))
        self.assertNotRegex(self.sql, r"(?m)^grant (?!execute on function)")
        for kind in ("tables", "sequences", "functions"):
            self.assertRegex(
                self.sql,
                rf"revoke all on all {kind} in schema cloud_sync_private\s+"
                r"from public, anon, authenticated, service_role;",
            )
        public_functions = re.findall(r"create or replace function public\.(\w+)", self.sql)
        self.assertCountEqual(public_functions, ["cloud_sync_pull", "cloud_sync_push"])

    def test_rpc_executes_as_definer_with_empty_search_path_and_anon_grant(self):
        for name in ("cloud_sync_pull", "cloud_sync_push"):
            function = rf"public\.{name}\([^;]+?\)"
            self.assertRegex(
                self.sql, function + r"\s+returns jsonb[^;]+?security definer set search_path = ''"
            )
            self.assertRegex(
                self.sql, rf"revoke all on function {function}\s+from public, anon, authenticated, service_role;"
            )
            self.assertRegex(self.sql, rf"grant execute on function {function} to anon;")

    def test_proof_and_at_rest_and_request_limits(self):
        for token in (
            "x-sync-auth", "sha256(decode(proof, 'hex'))", "auth_hash bytea",
            "32768", "1000", "jsonb_array_length(p_ops) not between 1 and 50",
            "rate_events", "cf-connecting-ip", "retry-after", "pg_advisory_xact_lock",
        ):
            with self.subTest(token=token):
                self.assertIn(token, self.sql)
        self.assertNotRegex(self.sql, r"create table[^;]+\bauth_proof\b")


if __name__ == "__main__":
    unittest.main()
