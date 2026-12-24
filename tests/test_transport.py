"""Offline contract tests. Never touch the actual service, account, or credentials."""
import json
from pathlib import Path
import unittest
from unittest.mock import patch

import httpx

import transport


_CLIENT = httpx.AsyncClient
_ROOT = Path("/example/not-a-real-deployment")
_FAKE_TOKEN = "1a" * 32
_FEED = {"feed_id": "note", "xsec_token": "synthetic"}
_COMMENT = {**_FEED, "content": "示例内容"}
_REPLY = {**_COMMENT, "comment_id": "comment"}
_NOTIFICATION = {"comment_id": "comment", "content": "示例内容"}


class TransportTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.requests = []
        self.reply = None
        self.files = {
            transport._BACKEND_PATH: str(_ROOT),
            _ROOT / "private/auth.env": "AUTH_TOKEN=" + _FAKE_TOKEN + "\n",
        }

        def read_text(path, **kwargs):
            return self.files[path]

        def handler(request):
            self.requests.append(request)
            self.assertEqual(request.headers.get("authorization"), "Bearer " + _FAKE_TOKEN)
            if isinstance(self.reply, Exception):
                raise self.reply
            self.assertIsNotNone(self.reply)
            return self.reply

        def client(**kwargs):
            self.assertIs(kwargs["trust_env"], False)
            self.assertIs(kwargs["follow_redirects"], False)
            return _CLIENT(transport=httpx.MockTransport(handler), **kwargs)

        for mock in (patch.object(transport.xhs_runtime, "external", return_value=True),
                     patch.object(Path, "read_text", read_text),
                     patch.object(transport.httpx, "AsyncClient", client)):
            mock.start()
            self.addCleanup(mock.stop)

    async def check(self, action, inputs, path, wire, expected, method="POST"):
        self.requests.clear()
        self.reply = httpx.Response(200, json={"success": True, "data": wire})
        self.assertEqual(await transport.call(action, inputs), expected)
        self.assertEqual(len(self.requests), 1)
        req = self.requests[0]
        self.assertEqual(str(req.url), "http://127.0.0.1:18060/api/v1/" + path)
        self.assertEqual(req.method, method)
        if method == "POST":
            self.assertEqual(json.loads(req.content), inputs)
        else:
            self.assertEqual(req.content, b"")

    async def test_reads(self):
        status = {"is_logged_in": False}
        search = {"feeds": [], "count": 0}
        detail = {"feed_id": "note", "data": {"note": {}, "comments": {"list": []}}}
        profile = {"userBasicInfo": {}, "interactions": [], "feeds": []}
        await self.check("status", {}, "login/status", status, status, "GET")
        await self.check("search", {"keyword": "示例", "filters": {"sort_by": "最新"}},
                         "feeds/search", search, search)
        await self.check("detail", {**_FEED, "load_all_comments": False},
                         "feeds/detail", detail, detail)
        await self.check("profile", {"user_id": "test", "xsec_token": "synthetic"},
                         "user/profile", {"data": profile}, profile)

    async def test_submitted(self):
        sent = {"status": "submitted"}
        receipt = {"success": True, "feed_id": "note"}
        await self.check("comment", _COMMENT, "feeds/comment", receipt, sent)
        await self.check("reply", _REPLY, "feeds/comment/reply",
                         {**receipt, "target_comment_id": "comment"}, sent)
        await self.check("reply", {**_COMMENT, "user_id": "test"}, "feeds/comment/reply",
                         {**receipt, "target_user_id": "test"}, sent)

    async def failure(self, action, data, uncertain, requests=1):
        self.requests.clear()
        with self.assertRaises(transport.XhsError) as caught:
            await transport.call(action, data)
        self.assertIs(caught.exception.uncertain, uncertain)
        self.assertEqual(len(self.requests), requests)
        self.assertNotIn(_FAKE_TOKEN, str(caught.exception))
        self.assertNotIn("示例内容", str(caught.exception))

    async def test_wrong_target_or_missing_receipt(self):
        receipt = {"success": True, "feed_id": "note"}
        for action, data, wire in [
            ("comment", _COMMENT, {**receipt, "feed_id": "other"}),
            ("comment", _COMMENT, {"success": False, "feed_id": "note"}),
            ("reply", _REPLY, receipt),
            ("reply", _REPLY, {**receipt, "target_comment_id": "other"}),
            ("reply", {**_REPLY, "user_id": "a"},
             {**receipt, "target_comment_id": "comment", "target_user_id": "b"}),
        ]:
            with self.subTest(action=action, wire=wire):
                self.reply = httpx.Response(200, json={"success": True, "data": wire})
                await self.failure(action, data, True)

    async def test_no_retry_no_redirect_and_redaction(self):
        for reply in [
            httpx.ReadTimeout(_FAKE_TOKEN),
            httpx.WriteError(_FAKE_TOKEN),
            httpx.Response(500, json={"details": _FAKE_TOKEN}),
            httpx.Response(307, headers={"Location": "https://invalid.example/"}),
            httpx.Response(200, content=b"bad response"),
            httpx.Response(200, json={"success": False, "error": _FAKE_TOKEN}),
        ]:
            self.reply = reply
            await self.failure("reply", _REPLY, True)
        for self.reply in [httpx.ConnectError(_FAKE_TOKEN),
                           httpx.Response(400, json={"error": _FAKE_TOKEN}),
                           httpx.Response(401, json={"error": _FAKE_TOKEN})]:
            await self.failure("comment", _COMMENT, False)
        self.reply = httpx.ReadError(_FAKE_TOKEN)
        await self.failure("status", {}, False)
        self.reply = httpx.Response(200, json={"success": True, "data": {}})
        await self.failure("profile", {"user_id": "test", "xsec_token": "synthetic"}, False)

    async def test_login_failure_is_bounded_redacted_and_never_retried(self):
        for failure in (httpx.ReadTimeout(_FAKE_TOKEN),
                        httpx.Response(500,json={"error":_FAKE_TOKEN})):
            self.reply=failure
            self.requests.clear()
            with self.assertRaisesRegex(transport.XhsError,"重新获取") as issue:
                await transport.call("loginCode",{})
            self.assertNotIn(_FAKE_TOKEN,str(issue.exception))
            self.assertEqual(len(self.requests),1)
            self.assertEqual(self.requests[0].extensions["timeout"]["read"],18)
            self.assertTrue(str(self.requests[0].url).endswith("/api/v1/login/qrcode"))

    async def test_account_errors_use_only_known_labels(self):
        for action,details,expected in [
            ("loginCode", "DF_LOGIN_NAVIGATION", "无法打开"),
            ("loginCode", "DF_LOGIN_WAIT", "未返回登录码"),
            ("status", {"error": _FAKE_TOKEN}, "无法确认登录状态"),
        ]:
            self.reply=httpx.Response(500,json={"details": details,"error":_FAKE_TOKEN})
            with self.assertRaisesRegex(transport.XhsError,expected) as issue:
                await transport.call(action,{})
            self.assertNotIn(_FAKE_TOKEN,str(issue.exception))

    async def test_reject_input_before_sending(self):
        await self.failure("publish", {}, False, 0)
        await self.failure("status", {"url": "https://invalid.example"}, False, 0)
        await self.failure("notification", _NOTIFICATION, False, 0)
        await self.failure("notifications", {"tab":"mentions","limit":25}, False, 0)
        await self.failure("unread", {}, False, 0)
        await self.failure("reply", _COMMENT, False, 0)
        await self.failure("comment", {**_COMMENT, "content": " "}, False, 0)
        self.files[_ROOT / "private/auth.env"] = "AUTH_TOKEN=bad"
        await self.failure("comment", _COMMENT, False, 0)
        self.files[transport._BACKEND_PATH] = "../path"
        await self.failure("status", {}, False, 0)


if __name__ == "__main__":
    unittest.main()
