import contextlib
from email.message import Message
import io
import json
import os
import ssl
import unittest
from unittest.mock import patch
from urllib.error import HTTPError, URLError
from urllib.request import HTTPSHandler, ProxyHandler, Request, build_opener
from urllib.response import addinfourl

if __package__:
    from .read_feedback_reports import NoRedirect, main
else:
    from read_feedback_reports import NoRedirect, main


RECEIPT = "RPT-261130-7K3M5T8Q"
FIXTURE_KEY = "sb_secret_fixture"
DIAGNOSTICS = "同步结构摘要\n{}\n\n合成日志🙂"
TEST_SSL_CONTEXT = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
ENV = {
    "FEEDBACK_SUPABASE_BASE_URL": "https://fixture.supabase.co/",
    "FEEDBACK_SUPABASE_SECRET_KEY": FIXTURE_KEY,
}
REPORT = {
    "report_id": RECEIPT,
    "status": "new",
    "problem": "合成反馈",
    "diagnostics": DIAGNOSTICS,
    "diagnostics_length": len(DIAGNOSTICS),
    "contact": "fixture@example.test",
    "submission_key_hash": "internal fixture",
}


class ReadFeedbackReportsTest(unittest.TestCase):
    def setUp(self):
        self.build_opener = self.enterContext(patch("urllib.request.build_opener"))
        self.opener = self.build_opener.return_value
        self.opener.open.side_effect = lambda *_args, **_kwargs: io.BytesIO(
            json.dumps([REPORT]).encode("utf-8")
        )
        self.out = self.enterContext(contextlib.redirect_stdout(io.StringIO()))
        self.err = self.enterContext(contextlib.redirect_stderr(io.StringIO()))
        self.enterContext(patch.dict(os.environ, ENV, clear=True))

    def test_id_reads_full_diagnostics_through_one_rpc_request(self):
        self.assertEqual(main(["--id", RECEIPT]), 0)
        self.assertIn(DIAGNOSTICS, self.out.getvalue())
        self.assertNotIn(REPORT["contact"], self.out.getvalue())
        request, = self.opener.open.call_args.args
        self.assertEqual(request.full_url, "https://fixture.supabase.co/rest/v1/rpc/feedback_read_reports")
        self.assertEqual(request.get_method(), "POST")
        self.assertEqual(dict(request.header_items()), {
            "Apikey": FIXTURE_KEY,
            "Content-type": "application/json",
        })
        self.assertEqual(self.opener.open.call_args.kwargs, {"timeout": 12})
        self.assertIsInstance(self.build_opener.call_args.args[0], NoRedirect)
        self.assertEqual(json.loads(request.data), {
            "p_report_id": RECEIPT, "p_status": None, "p_limit": 1,
        })
        self.opener.open.assert_called_once()

    def test_list_default_is_compact_and_supports_status(self):
        self.assertEqual(main(["--status", "triaged"]), 0)
        request, = self.opener.open.call_args.args
        self.assertEqual(json.loads(request.data), {
            "p_report_id": None, "p_status": "triaged", "p_limit": 5,
        })
        self.assertIn(f"{len(DIAGNOSTICS)} 字符", self.out.getvalue())
        self.assertNotIn(DIAGNOSTICS, self.out.getvalue())

    def test_list_full_and_json_return_diagnostics_and_omit_private_fields(self):
        self.assertEqual(main(["--latest", "50", "--full"]), 0)
        request, = self.opener.open.call_args.args
        self.assertEqual(json.loads(request.data)["p_limit"], 50)
        self.assertIn(DIAGNOSTICS, self.out.getvalue())
        self.out.seek(0)
        self.out.truncate()
        self.assertEqual(main(["--json"]), 0)
        [row] = json.loads(self.out.getvalue())
        self.assertEqual(row["diagnostics"], DIAGNOSTICS)
        self.assertNotIn("contact", row)
        self.assertNotIn("submission_key_hash", row)

    def test_bad_arguments_fail_before_opening_the_network(self):
        for args in (
            ["--latest", "0"], ["--latest", "51"], ["--status", "unknown"],
            ["--id", "RPT-261130-IIIIIIII"], ["--id", RECEIPT + "\n"],
            ["--id", RECEIPT, "--latest", "5"],
        ):
            with self.subTest(args=args), self.assertRaises(SystemExit) as exit_status:
                main(args)
            self.assertEqual(exit_status.exception.code, 2)
        self.opener.open.assert_not_called()

    def test_invalid_key_or_host_never_reaches_the_network(self):
        for variable, value in (
            ("FEEDBACK_SUPABASE_SECRET_KEY", ""),
            ("FEEDBACK_SUPABASE_SECRET_KEY", FIXTURE_KEY + "\nnon_header"),
            ("FEEDBACK_SUPABASE_SECRET_KEY", "fixture_without_secret_prefix"),
            ("FEEDBACK_SUPABASE_BASE_URL", "https://fixture.supabase.co.invalid"),
            ("FEEDBACK_SUPABASE_BASE_URL", "https://fixture.supabase.co@other.invalid"),
            ("FEEDBACK_SUPABASE_BASE_URL", "https://fixture.supabase.co:443"),
            ("FEEDBACK_SUPABASE_BASE_URL", "http://fixture.supabase.co"),
        ):
            with self.subTest(variable=variable), patch.dict(os.environ, {variable: value}):
                self.assertEqual(main([]), 2)
        self.opener.open.assert_not_called()
        self.assertNotIn(FIXTURE_KEY, self.err.getvalue())

    def test_redirect_handler_refuses_to_construct_a_followup_request(self):
        requests = []

        class RedirectResponse(HTTPSHandler):
            def __init__(self):
                super().__init__(context=TEST_SSL_CONTEXT)

            def https_open(self, request):
                requests.append(request.full_url)
                headers = Message()
                headers["Location"] = "https://other.invalid"
                response = addinfourl(io.BytesIO(), headers, request.full_url, 302)
                response.msg = "redirect"
                return response

        opener = build_opener(ProxyHandler({}), NoRedirect(), RedirectResponse())
        origin = Request("https://fixture.supabase.co", headers={"apikey": FIXTURE_KEY})
        with self.assertRaises(HTTPError) as error:
            opener.open(origin)
        self.assertEqual(error.exception.code, 302)
        self.assertEqual(requests, [origin.full_url])

    def test_http_and_network_errors_do_not_leak_key_response_or_url(self):
        for error, message in (
            (HTTPError("https://fixture.supabase.co", 302, FIXTURE_KEY, {}, None), "重定向"),
            (HTTPError("https://fixture.supabase.co", 403, FIXTURE_KEY, {}, None), "拒绝授权"),
            (HTTPError("https://fixture.supabase.co", 422, FIXTURE_KEY, {}, None), "HTTP 422"),
            (URLError(FIXTURE_KEY), "无法读取"),
            (TimeoutError(FIXTURE_KEY), "无法读取"),
        ):
            with self.subTest(error=type(error).__name__, message=message):
                self.err.seek(0)
                self.err.truncate()
                self.opener.open.side_effect = error
                self.assertEqual(main([]), 1)
                self.assertIn(message, self.err.getvalue())
                self.assertNotIn(FIXTURE_KEY, self.err.getvalue())
                self.assertNotIn("fixture.supabase.co", self.err.getvalue())
        self.assertEqual(self.out.getvalue(), "")

    def test_empty_results_succeed_and_invalid_responses_report_a_generic_error(self):
        self.opener.open.side_effect = lambda *_args, **_kwargs: io.BytesIO(b"[]")
        self.assertEqual(main(["--id", RECEIPT]), 0)
        self.assertIn("没有匹配的反馈", self.out.getvalue())
        for body in (b"{}", b"[null]", b'[{"report_id":"wrong"}]', b"\xff", b"{"):
            with self.subTest(body=body):
                self.opener.open.side_effect = lambda *_args, **_kwargs: io.BytesIO(body)
                self.assertEqual(main([]), 1)
        self.assertIn("格式无效", self.err.getvalue())


if __name__ == "__main__":
    unittest.main()
