"""Offline tests of DataFlow's preview and delivery boundaries.

No application database, seeds, account, network, browser, or Codex process.
Run with .venv/bin/python -B -m unittest discover -s tests -p test_workspace.py
"""
import asyncio
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import AsyncMock, patch

# model.py normally creates a private directory and sets the process umask.
with patch("os.umask"), patch.object(Path, "mkdir"):
    import model

import transport


def isolated_server():
    """Load a private copy, substituting the global Store *before* module startup."""
    class StartupStore(model.Store):
        def __init__(self):
            super().__init__(":memory:")

        def seed(self):
            # Exercise recovery of an interrupted submission, never the user's seed files.
            self.save("insert into history values(?,?,?,?,?,?,?,?)",
                      "fixture", "reply", "ref", "author", "title", "body", "pending", 1)

    spec = importlib.util.spec_from_file_location("_test_dataflow", model.ROOT / "server.py")
    module = importlib.util.module_from_spec(spec)
    with patch.object(model, "Store", StartupStore):
        spec.loader.exec_module(module)
    return module


server = isolated_server()
NOTE = "1" * 24
FIRST, SECOND = "2" * 24, "3" * 24
REF = NOTE + "/" + SECOND
TOKEN = "synthetic-example-token"
BODY = "这个步骤可以再解释一下吗？"
DETAIL = {
    "note": {"noteId": NOTE, "title": "示例笔记", "desc": "模拟内容",
             "user": {"userId": "a" * 24, "nickname": "示例作者"}},
    "comments": {"list": [
        {"id": FIRST, "userInfo": {"userId": "b" * 24, "nickname": "甲"},
         "content": "第一条", "subComments": [
             {"id": SECOND, "userInfo": {"userId": "c" * 24, "nickname": "乙"},
              "content": "第二条"},
         ]},
    ]},
}


def tearDownModule():
    server.db.db.close()


class WorkspaceTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.store = model.Store(":memory:")
        self.addCleanup(self.store.db.close)
        self.store.cache(NOTE, TOKEN)
        self.store.details(NOTE, DETAIL)
        self.app = server.Workspace(self.store)
        self.handle = self.app.handle
        self.account = {"is_logged_in": True, "user_id": "d" * 24, "username": "测试账号"}
        self.writes = []
        self.outcome = {"status": "submitted"}
        self.network = AsyncMock(side_effect=self.fake_api)
        self.suggest = AsyncMock(return_value="模拟建议")
        for mock in (patch.object(server.transport, "call", self.network),
                     patch.object(server.writer, "suggest", self.suggest)):
            mock.start()
            self.addCleanup(mock.stop)

    async def fake_api(self, action, p):
        if action == "status":
            return dict(self.account)
        if action == "detail":
            return {"feed_id": NOTE, "data": DETAIL}
        if action in ("reply", "comment"):
            self.writes.append((action, p))
            if isinstance(self.outcome, Exception):
                raise self.outcome
            return self.outcome
        self.fail("Unexpected network operation " + action)

    async def preview(self, ref=REF, body=BODY):
        return await self.handle("preview", {"ref": ref, "body": body})

    async def send(self, preview):
        return await self.handle("send", {"ticket": preview["ticket"]})

    async def history(self):
        return (await self.handle("history", {}))["items"]

    async def test_recovery_isolated_from_user_database(self):
        self.assertEqual(server.db.one("pragma database_list")[2], "")
        self.assertEqual(server.db.one("select state from history")[0], "unknown")
        self.assertEqual(await self.history(), [])

    async def test_local_reader_and_link_resolution_do_not_wait_for_the_upstream(self):
        target = "c" * 24
        self.store.cache(target, TOKEN, {"displayTitle": "可立即显示的标题"})
        first = await self.handle("reader", {"id":target})
        self.assertEqual(first["title"], "可立即显示的标题")
        self.assertFalse(first["hasDetail"])
        self.assertTrue(first["link"].startswith("https://www.xiaohongshu.com/explore/"+target+"?"))
        brief = await self.handle("resolve", {"query":first["link"]})
        self.assertEqual(brief["id"],target)
        self.assertNotIn(TOKEN,str(brief))
        with self.assertRaises(ValueError):
            await self.handle("resolve", {"query":"https://example.com/explore/"+target})
        with self.assertRaises(ValueError):
            self.store.target(target)
        self.network.assert_not_awaited()

    async def test_reopen_joins_detail_after_the_first_view_closes(self):
        self.store.save("update notes set detail=NULL where id=?",NOTE)
        started, finish = asyncio.Event(), asyncio.Event()
        async def delay(action,params):
            self.assertEqual(action, "detail")
            self.assertFalse(params["load_all_comments"])
            started.set()
            await finish.wait()
            return {"data":DETAIL}
        self.network.side_effect=delay
        first=asyncio.create_task(self.app.open(NOTE))
        await asyncio.wait_for(started.wait(),2)
        first.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await first
        second=asyncio.create_task(self.app.open(NOTE))
        third=asyncio.create_task(self.app.open(NOTE))
        await asyncio.sleep(0)
        self.assertEqual(len(self.app.reads),1)
        finish.set()
        a,b=await asyncio.gather(second,third)
        self.assertEqual(a,b)
        self.assertEqual(await self.app.open(NOTE), a)
        self.network.assert_awaited_once()
        self.assertFalse(self.app.reads)

    async def test_failed_open_can_be_retried_and_cached(self):
        self.store.save("update notes set detail=NULL where id=?",NOTE)
        self.network.side_effect=[transport.XhsError("暂时不可用"),{"data":DETAIL}]
        with self.assertRaises(transport.XhsError):
            await self.app.open(NOTE)
        self.assertFalse(self.app.reads)
        self.assertTrue((await self.app.open(NOTE))["hasDetail"])
        self.assertEqual(self.network.await_count,2)

    async def test_open_and_target_validation(self):
        note = await self.handle("open", {"id": NOTE})
        self.assertEqual([(x["id"], x["depth"]) for x in note["comments"]],
                         [(FIRST, 0), (SECOND, 1)])
        for ref in ("bad", "4" * 24, NOTE + "/" + "5" * 24, "notice/unknown", NOTE + "/x/y"):
            with self.assertRaises(ValueError):
                await self.preview(ref)
        with self.assertRaises(ValueError):
            self.store.details(NOTE, {"note": {"noteId": "4" * 24}})
        with self.assertRaises(ValueError):
            await self.handle("preview", {"ref": NOTE, "body": BODY, "comment_id": FIRST})
        for body in (" ", "x" * 301, "a\x00b"):
            with self.assertRaises(ValueError):
                await self.preview(body=body)
        self.network.assert_not_awaited()
        await self.handle("open", {"id": NOTE, "refresh": True, "more": True})
        action, p = self.network.await_args.args
        self.assertEqual((action, p["feed_id"], p["xsec_token"]), ("detail", NOTE, TOKEN))
        self.assertTrue(p["load_all_comments"])
        self.assertGreater(p["comment_config"]["max_comment_items"], 0)

    async def test_preview_binds_nested_comment_and_single_use_ticket(self):
        await self.handle("draft", {"ref": REF, "body": BODY})
        preview = await self.preview()
        self.assertEqual((preview["account"], preview["mode"], preview["author"],
                          preview["quote"], preview["body"]),
                         ("测试账号", "reply", "乙", "第二条", BODY))
        self.assertNotIn(TOKEN, str(preview))
        self.assertEqual(self.writes, [])
        with self.assertRaises(ValueError):
            await self.handle("send", {"ticket": preview["ticket"], "body": "替换正文"})
        self.assertEqual(await self.send(preview), {"status": "submitted"})
        self.assertEqual(self.writes, [("reply", {"feed_id": NOTE, "xsec_token": TOKEN,
                                                  "comment_id": SECOND, "content": BODY})])
        self.assertEqual((await self.handle("drafts", {}))["items"], [])
        with self.assertRaises(ValueError):
            await self.send(preview)
        with self.assertRaises(ValueError):
            await self.preview()
        self.assertEqual(len(self.writes), 1)
        self.assertEqual([x["state"] for x in await self.history()], ["submitted"])

    async def test_different_or_updated_draft_survives_submission(self):
        preview = await self.preview()
        await self.handle("draft", {"ref": REF, "body": "另一份尚未提交的内容"})
        await self.send(preview)
        self.assertEqual((await self.handle("drafts", {}))["items"][0]["body"], "另一份尚未提交的内容")

    async def test_multiple_confirmations_and_in_flight_race(self):
        one, two, three = [await self.preview(NOTE) for _ in range(3)]
        self.assertNotEqual(one["ticket"], two["ticket"])
        entered, release = asyncio.Event(), asyncio.Event()

        async def holding(action, p):
            if action == "comment":
                entered.set()
                await release.wait()
            return await self.fake_api(action, p)

        self.network.side_effect = holding
        job = asyncio.create_task(self.send(one))
        try:
            await asyncio.wait_for(entered.wait(), timeout=2)
            self.assertEqual((await self.history())[0]["state"], "pending")
            with self.assertRaises(ValueError):
                await self.send(two)
        finally:
            release.set()
            await job
        with self.assertRaises(ValueError):
            await self.send(three)
        self.assertEqual(self.writes, [("comment", {"feed_id": NOTE, "xsec_token": TOKEN,
                                                   "content": BODY})])

    async def test_expiry_account_switch_and_changed_target(self):
        with patch.object(server, "now", return_value=10000):
            expired = await self.preview()
        with patch.object(server, "now", return_value=10121):
            with self.assertRaises(ValueError):
                await self.send(expired)
        preview = await self.preview()
        self.account["user_id"] = "e" * 24
        with self.assertRaises(ValueError):
            await self.send(preview)
        preview = await self.preview()
        self.store.details(NOTE, {**DETAIL, "comments": {"list": []}})
        with self.assertRaises(ValueError):
            await self.send(preview)
        self.account["is_logged_in"] = False
        await self.handle("status", {"refresh": True})
        with self.assertRaises(ValueError):
            await self.preview(NOTE)
        self.assertEqual(self.writes, [])
        self.assertEqual(await self.history(), [])

    async def test_retired_notifications_never_resolve_a_recipient_or_clear_unread(self):
        ref = "notice/" + "f" * 32
        archived = model.dump(dict(commentId=SECOND, canReply=True, title="原笔记", feedTitle="原笔记",
                                   text="原评论", author=dict(name="乙", id="c"*24, avatar="")))
        self.store.save("insert into notices values(?,?,?,?)", ref[7:], "mentions", archived, 1)
        for op, data in [("notifications", {"tab":"mentions","markRead":True}),
                         ("unread", {}), ("notification", {"comment_id":SECOND,"content":BODY}),
                         ("preview", {"ref":ref,"body":BODY}), ("suggest", {"ref":ref}),
                         ("draft", {"ref":ref,"body":BODY}), ("qr", {"ref":ref,"dm":True})]:
            with self.assertRaises(ValueError):
                await self.handle(op, data)
        self.assertEqual(self.store.one("select data from notices where id=?", ref[7:])[0], archived)
        self.assertFalse(self.app.pending)
        self.assertFalse((await self.handle("drafts", {}))["items"])
        self.network.assert_not_awaited()
        self.suggest.assert_not_awaited()

    async def test_old_notice_drafts_remain_local_editable_and_deletable(self):
        ref = "notice/" + "a" * 32
        for dm in (False, True):
            key = "dm/" + ref if dm else ref
            old = dict(key=key, ref=ref, mode="dm" if dm else "notification", dm=dm,
                       author=dict(name="乙", id="c"*24, avatar=""), title="原笔记",
                       quote="原留言", body=BODY, incoming="来信" if dm else "")
            self.store.save("insert into drafts values(?,?,?)",key,model.dump(old),10)
            self.assertEqual((await self.handle("drafts",{}))["items"],[{**old,"stamp":10}])
            data = dict(ref=ref,dm=dm,body="修改内容",incoming="修改来信",author="不能更换作者")
            self.assertEqual(await self.handle("draft",data),{"ok":True,"key":key})
            updated = (await self.handle("drafts",{}))["items"][0]
            updated.pop("stamp")
            self.assertEqual(updated,dict(old,body="修改内容",incoming="修改来信" if dm else ""))
            for op,payload in [("suggest", data),("preview",dict(ref=ref,body=BODY)),("qr",data),
                               ("draft",dict(data,dm=not dm)),("draft",dict(data,body=""))]:
                with self.assertRaises(ValueError):
                    await self.handle(op,payload)
            await self.handle("discard", {"key":key})
            with self.assertRaises(ValueError):
                await self.handle("draft",data)
        self.assertFalse((await self.handle("drafts",{}))["items"])
        self.network.assert_not_awaited()
        self.suggest.assert_not_awaited()

    async def test_past_notification_delivery_still_blocks_duplicate_comment(self):
        signature=model.digest(model.dump([self.account["user_id"],SECOND,BODY]))
        self.store.save("insert into history values(?,?,?,?,?,?,?,?)", signature, "notification",
                        "notice/old", "乙", "原笔记", BODY, "submitted", 10)
        with self.assertRaisesRegex(ValueError, "提交过"):
            await self.preview(REF)
        self.assertEqual(len(await self.history()), 1)
        self.assertFalse(self.app.pending)
        self.assertEqual(self.writes, [])

    async def test_dm_is_local_only(self):
        params = {"ref": REF, "dm": True, "body": BODY, "incoming": "模拟的对话"}
        saved = await self.handle("draft", params)
        self.assertEqual(saved["key"], "dm/" + REF)
        saved_draft = (await self.handle("drafts", {}))["items"][0]
        self.assertEqual((saved_draft["mode"], saved_draft["incoming"]), ("dm", "模拟的对话"))
        self.assertNotIn("ticket", saved_draft)
        self.assertEqual(await self.handle("suggest", params), {"body": "模拟建议"})
        self.assertEqual(self.suggest.await_args.args[0]["mode"], "dm")
        qr = await self.handle("qr", params)
        self.assertEqual(qr.media_type, "image/svg+xml")
        for op, data in [("preview", {"ref": REF, "body": BODY, "dm": True}),
                         ("preview", {"ref": saved["key"], "body": BODY}),
                         ("send", {"ticket": saved["key"]}), ("dm", params)]:
            with self.assertRaises(ValueError):
                await self.handle(op, data)
        self.network.assert_not_awaited()
        self.assertFalse(self.app.pending)
        self.assertEqual(await self.history(), [])

    async def test_mobile_conversation_draft_suggestion_and_discard(self):
        initial = {"name": " 手机联系人 ", "incoming": " 这一步如何处理？ "}
        conversation = await self.handle("conversation", initial)
        ref = conversation["ref"]
        self.assertRegex(ref, r"^mobile/[0-9a-f]{32}$")
        self.assertEqual(conversation["key"], "dm/" + ref)
        self.assertTrue(conversation["dm"])
        self.assertEqual(conversation["mode"], "dm")
        self.assertEqual(conversation["author"], {"name": "手机联系人", "id": "", "avatar": ""})
        self.assertEqual(conversation["incoming"], "这一步如何处理？")
        self.assertEqual(conversation["body"], "")
        self.assertNotIn("ticket", conversation)
        self.assertEqual(self.store.target(ref)["params"], {})

        params = {"ref": ref, "dm": True, "body": BODY, "incoming": "补充材料已整理。",
                  "instruction": "简短一点"}
        suggestion = await self.handle("suggest", params)
        self.assertEqual(suggestion, {"body": "模拟建议"})
        self.suggest.assert_awaited_once_with({
            "mode": "dm", "title": "手机私信", "description": "",
            "quote": params["incoming"], "current": BODY, "instruction": params["instruction"],
        })
        self.assertEqual((await self.handle("drafts", {}))["items"][0]["body"], "")
        saved = await self.handle("draft", {**params, "body": suggestion["body"]})
        self.assertEqual(saved, {"ok": True, "key": conversation["key"]})
        drafts = (await self.handle("drafts", {}))["items"]
        self.assertEqual(len(drafts), 1)
        self.assertEqual(drafts[0]["author"], conversation["author"])
        self.assertEqual(drafts[0]["incoming"], params["incoming"])
        self.assertEqual(drafts[0]["body"], "模拟建议")

        # A second pasted conversation can have the same name and text.
        other = await self.handle("conversation", initial)
        self.assertNotEqual(other["ref"], ref)
        self.assertEqual(await self.handle("discard", {"key": saved["key"]}), {"ok": True})
        remaining = (await self.handle("drafts", {}))["items"]
        self.assertEqual([d["key"] for d in remaining], [other["key"]])
        for op in ("suggest", "draft", "qr"):
            with self.assertRaises(ValueError):
                await self.handle(op, {**params, "copyText": True})
        self.suggest.assert_awaited_once()
        self.network.assert_not_awaited()
        self.assertEqual(await self.history(), [])

    async def test_mobile_qr_encodes_only_explicit_reply_text(self):
        item = await self.handle("conversation", {"name": "示例", "incoming": "私信原文"})
        params = {"ref": item["ref"], "dm": True, "body": BODY}
        for extra in ({}, {"copyText": 1}, {"copyText": True, "body": " "}):
            with self.assertRaises(ValueError):
                await self.handle("qr", {**params, **extra})
        with patch.object(server.qrcode, "make", wraps=server.qrcode.make) as make:
            response = await self.handle("qr", {**params, "copyText": True})
            make.assert_called_once()
            self.assertEqual(make.call_args.args, (BODY,))
        self.assertEqual(response.media_type, "image/svg+xml")
        self.assertIn(b"<svg", response.body)
        self.network.assert_not_awaited()
        self.suggest.assert_not_awaited()

    async def test_mobile_conversation_validation_and_public_send_block(self):
        for name, text in [(" ", "示例"), ("测试", ""), ("甲" * 51, "示例"),
                           ("测试", "乙" * 1201), ("测试", "含控制符\x00")]:
            with self.assertRaises(ValueError):
                await self.handle("conversation", {"name": name, "incoming": text})
        self.assertEqual((await self.handle("drafts", {}))["items"], [])
        item = await self.handle("conversation", {"name": "示例", "incoming": "模拟的私信"})
        params = {"ref": item["ref"], "body": BODY}
        for op in ("draft", "suggest", "qr"):
            with self.assertRaises(ValueError):
                await self.handle(op, {**params, "dm": False})
        for ref in (item["ref"], item["key"]):
            with self.assertRaises(ValueError):
                await self.preview(ref)
            with self.assertRaises(ValueError):
                await self.handle("send", {"ticket": ref})
        self.assertFalse(self.app.pending)
        self.assertEqual(await self.history(), [])
        self.network.assert_not_awaited()
        self.suggest.assert_not_awaited()

    async def test_profile_only_shows_distinct_public_notes_of_the_same_author(self):
        uid = DETAIL["note"]["user"]["userId"]

        def feed(nid, owner=uid, token="mock-note-token"):
            return {"id": nid, "xsecToken": token,
                    "noteCard": {"displayTitle": "文章" + nid[-2:], "user": {"userId": owner}}}

        valid = [f"{i:024x}" for i in range(1, 11)]
        self.store.cache(valid[0], "already-in-cache", {"displayTitle": "已缓存笔记"})
        bio = "公开简介" * 160
        self.network.side_effect = None
        self.network.return_value = {
            "userBasicInfo": {"desc": bio, "other": "不需显示"},
            "feeds": [feed(NOTE), feed("invalid"), feed("f" * 24, owner="b" * 24),
                      feed("e" * 24, token=""), feed(valid[0]), *map(feed, valid)],
        }
        result = await self.handle("profile", {"id": NOTE})
        self.network.assert_awaited_once_with(
            "profile", {"user_id": uid, "xsec_token": TOKEN, "tab": "note"})
        self.assertEqual(result["bio"], bio[:500])
        self.assertEqual([row["id"] for row in result["items"]], valid[:8])
        self.assertTrue(all(set(row) == {"id", "title"} for row in result["items"]))
        self.assertEqual(result["items"][0]["title"], "已缓存笔记")
        self.assertEqual(self.store.record(valid[0])["token"], "already-in-cache")
        self.assertEqual(self.store.record(valid[1])["token"], "mock-note-token")
        self.assertNotIn("mock-note-token", str(result))
        for rejected in ("f" * 24, "e" * 24):
            with self.assertRaises(ValueError):
                self.store.record(rejected)

    async def test_profile_requires_an_opened_note_with_an_author(self):
        unopened = "9" * 24
        self.store.cache(unopened, TOKEN)
        for invalid in ("bad", REF, "notice/unknown", "4" * 24, unopened):
            with self.assertRaises(ValueError):
                await self.handle("profile", {"id": invalid})
        self.store.details(NOTE, {"note": {"noteId": NOTE, "user": {"nickname": "示例"}}})
        with self.assertRaises(ValueError):
            await self.handle("profile", {"id": NOTE})
        self.network.assert_not_awaited()
        self.suggest.assert_not_awaited()

    async def test_uncertain_delivery_preserves_draft_and_blocks_resend(self):
        await self.handle("draft", {"ref": REF, "body": BODY})
        one, two = await self.preview(), await self.preview()
        self.outcome = transport.XhsError("模拟发送超时", uncertain=True)
        with self.assertRaises(transport.XhsError) as e:
            await self.send(one)
        self.assertTrue(e.exception.uncertain)
        self.assertEqual((await self.history())[0]["state"], "unknown")
        self.assertEqual((await self.handle("drafts", {}))["items"][0]["body"], BODY)
        with self.assertRaises(ValueError):
            await self.send(two)
        with self.assertRaises(ValueError):
            await self.preview()
        self.assertEqual(len(self.writes), 1)

    async def test_definite_failure_permits_a_new_preview(self):
        self.outcome = transport.XhsError("模拟连接失败", uncertain=False)
        one = await self.preview()
        with self.assertRaises(transport.XhsError):
            await self.send(one)
        self.assertEqual((await self.history())[0]["state"], "failed")
        with self.assertRaises(ValueError):
            await self.send(one)
        self.assertEqual(len(self.writes), 1)
        self.outcome = {"status": "submitted"}
        await self.send(await self.preview())
        self.assertEqual([x["state"] for x in await self.history()], ["submitted"])
        self.assertEqual(len(self.writes), 2)


if __name__ == "__main__":
    unittest.main()
