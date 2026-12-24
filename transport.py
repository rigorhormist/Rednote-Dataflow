"""Authenticated local transport for xpzouying/xiaohongshu-mcp v2.8.0.

The caller owns confirmation and deduplication. A write is never retried here.
"""
from pathlib import Path
import asyncio
import base64
import binascii
import xhs_runtime
from dataclasses import dataclass
import json
import re

import httpx
from model import PRIVATE
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client


_BACKEND_PATH = PRIVATE / "backend-path"
_EXTERNAL = "http://127.0.0.1:18060"
# Method, fixed relative path, required nonempty strings, optional fields.
_ROUTES = {
    "status": ("GET", "login/status", (), ()),
    "loginCode": ("GET", "login/qrcode", (), ()),
    "search": ("POST", "feeds/search", ("keyword",), ("filters",)),
    "detail": ("POST", "feeds/detail", ("feed_id", "xsec_token"),
               ("load_all_comments", "comment_config")),
    "profile": ("POST", "user/profile", ("user_id", "xsec_token"), ("tab",)),
    "comment": ("POST", "feeds/comment", ("feed_id", "xsec_token", "content"), ()),
    "reply": ("POST", "feeds/comment/reply", ("feed_id", "xsec_token", "content"),
              ("comment_id", "user_id")),
}
_WRITES = {"comment", "reply"}


@dataclass
class _DetailRead:
    task: asyncio.Task
    users: int = 0


class SharedDetails:
    """Share one in-flight public note between analysis and its local reader.

    The two transports return the same detail envelope. Comment pagination
    requests have a different result and are never part of this pool.
    """
    def __init__(self):
        self.pending = {}

    async def get(self, nid, start):
        call = self.pending.get(nid)
        if call is None:
            call = self.pending[nid] = _DetailRead(asyncio.create_task(start()))
        call.users += 1
        try:
            return await asyncio.shield(call.task)
        finally:
            call.users -= 1
            if not call.users:
                del self.pending[nid]
                if not call.task.done():
                    call.task.cancel()
                    await asyncio.gather(call.task, return_exceptions=True)
                elif not call.task.cancelled():
                    call.task.exception()


def search_request(arguments):
    """Avoid opening the browser's filter panel just to exclude video cards.
    Only use this for ordinary ranking without scope/location/date restrictions.
    A missing type is never a positive match. Other filters still go upstream.
    """
    filters=arguments.get('filters',{})
    if (filters.get('note_type','不限') in ('不限','图文') and filters.get('sort_by','综合')=='综合'
            and all(value=='不限' for key,value in filters.items() if key not in ('note_type','sort_by'))):
        return {'keyword':arguments['keyword']},filters.get('note_type')=='图文'
    return arguments,False


async def read_tool(name: str, arguments: dict) -> dict:
    """The search assistant has exactly two read-only upstream capabilities."""
    if name not in ("search_feeds", "get_feed_detail"):
        raise XhsError("不支持这项查询。")
    if name!='search_feeds':
        return await _read_mcp(name,arguments)
    retried=False
    async def fetch(options):
        nonlocal retried
        try:
            return await _read_mcp(name,options)
        except EmptyResponse:
            if retried:raise
            # The original GET returned no bytes. Retry once with the exact
            # same search and account. Run.read owns the overall deadline.
            retried=True
            await asyncio.sleep(0.5)
            return await _read_mcp(name,options)
    query,local_kind=search_request(arguments)
    result=await fetch(query)
    def pictures(data):
        return [row for row in data.get('feeds',[]) if isinstance(row,dict)
                and row.get('modelType')=='note' and isinstance(row.get('noteCard'),dict)
                and row['noteCard'].get('type')=='normal']
    if local_kind and isinstance(result.get('feeds'),list):
        cards=pictures(result)
        if not cards and result['feeds']:
            # A page of only videos tells us nothing about the image ranking.
            # Ask for the exact requested ranking before returning no matches.
            result=await fetch(arguments)
            if not isinstance(result.get('feeds'),list):return result
            cards=pictures(result)
        result=dict(result,feeds=cards,count=len(cards))
    return result


async def _read_mcp(name,arguments):
    endpoint, auth = await _connection()
    headers = {"Authorization": auth}
    try:
        async with httpx.AsyncClient(headers=headers, trust_env=False, timeout=55) as client:
            async with streamable_http_client(endpoint + "/mcp", http_client=client) as (r,w,_):
                async with ClientSession(r,w) as session:
                    info = await session.initialize()
                    if info.serverInfo.name != "xiaohongshu-mcp":
                        raise ValueError
                    result = await session.call_tool(name, arguments)
        if result.isError:
            raise _read_failure(getattr(result.content[0],'text','') if result.content else '')
        else:
            data = json.loads(result.content[0].text)
            if isinstance(data,dict):
                return data
    except (asyncio.CancelledError,XhsError):
        raise
    except Exception:
        pass  # SDK exceptions can contain upstream responses and credentials.
    raise XhsError("小红书未返回结果，请检查本机服务和登录状态。")


class XhsError(Exception):
    def __init__(self, message: str, uncertain: bool = False):
        super().__init__(message)
        self.uncertain = uncertain


class EmptyResponse(XhsError):
    """A transport failure confirmed by the browser. Never retry a platform response."""


class ReadRefused(XhsError):
    """Tell the current run to stop dispatching more account reads."""


def _read_failure(raw):
    # Only examine upstream *errors*. Never surface untrusted response text.
    text=raw[:4096].casefold() if isinstance(raw,str) else ''
    if re.search(r'\b401\b',text) or any(term in text for term in ('登录失效','未登录','请登录','重新登录','login required','unauthorized')):
        return ReadRefused('小红书登录已失效，请在本机服务重新登录。')
    if re.search(r'\b(?:403|429)\b',text) or any(term in text for term in ('频繁','限制','验证','拒绝','风控','访问异常','forbidden','rate limit','captcha')):
        return ReadRefused('小红书暂停了本次读取，请稍后再试。')
    if any(term in text for term in ('deadline exceeded','timed out','timeout','超时')):
        return XhsError('小红书响应超时，请稍后重试。')
    if re.search(r'\bnet::err_(?:empty_response|connection_closed|connection_reset|network_changed)\b',text):
        return EmptyResponse('连接已断开，小红书没有返回数据。')
    return XhsError('小红书未返回结果，请检查本机服务和登录状态。')


async def _connection(*, login=False):
    try:
        if xhs_runtime.external():
            return _EXTERNAL, _authorization()
        return await xhs_runtime.native.connect(login=login)
    except xhs_runtime.Unavailable as e:
        raise XhsError(str(e)) from None


def _authorization() -> str:
    try:
        root = Path(_BACKEND_PATH.read_text(encoding="utf-8").strip())
        if not root.is_absolute():
            raise ValueError
        config = (root / "private/auth.env").read_text(encoding="ascii").strip()
        match = re.fullmatch(r"AUTH_TOKEN=([0-9a-f]{64})", config)
        if match:
            return "Bearer " + match[1]
    except (OSError, ValueError):
        pass
    raise XhsError("本机小红书服务的路径或鉴权配置不可用。")


def _route(action: str, p: dict) -> tuple[str, str]:
    if not isinstance(action, str) or action not in _ROUTES or not isinstance(p, dict):
        raise XhsError("不支持的小红书操作。")
    method, path, required, optional = _ROUTES[action]
    if p.keys() - set(required + optional):
        raise XhsError("小红书请求包含不支持的参数。")
    fields = required
    if action == "reply":
        targets = tuple(k for k in optional if k in p)
        if not targets:
            raise XhsError("请先选择要回复的评论。")
        fields += targets
    if any(not isinstance(p.get(k), str) or not p[k].strip() for k in fields):
        raise XhsError("小红书请求缺少有效的内容或目标。")
    return method, path


def _unconfirmed(action: str) -> XhsError:
    if action in _WRITES:
        return XhsError("无法确认是否已提交，请先在小红书核对，避免重复发送。", uncertain=True)
    return XhsError("小红书未返回有效数据，请检查本机服务和登录状态。")


def _result(action: str, p: dict, response: httpx.Response) -> dict:
    if response.status_code in (401, 403):
        raise XhsError("小红书本机服务拒绝了请求，请检查服务鉴权配置。")
    if response.status_code in (400, 404, 405, 413, 415, 422, 429):
        raise XhsError("小红书本机服务拒绝了请求，请检查参数或稍后再试。")
    if response.status_code != 200:
        raise _unconfirmed(action)
    try:
        body = response.json()
    except (ValueError, RecursionError):
        raise _unconfirmed(action) from None
    if not isinstance(body, dict) or body.get("success") is not True:
        raise _unconfirmed(action)
    data = body.get("data")
    if action == "profile" and isinstance(data, dict):
        data = data.get("data")
    if not isinstance(data, dict):
        raise _unconfirmed(action)
    if action not in _WRITES:
        return data

    verified = data.get("success") is True and data.get("feed_id") == p["feed_id"]
    if action == "reply":
        verified = verified and all(
            data.get("target_" + field) == p[field]
            for field in ("comment_id", "user_id") if field in p
        )
    if not verified:
        raise _unconfirmed(action)
    return {"status": "submitted"}


async def call(action: str, p: dict) -> dict:
    method, path = _route(action, p)
    payload = dict(p)
    if action == "status" and not xhs_runtime.external() and not xhs_runtime.native.configured():
        return {"is_logged_in": False}
    endpoint, auth = await _connection(login=action == "loginCode")
    headers = {"Authorization": auth}
    # Only comment lookup needs the long scrolling budget. Limit each login
    # request separately, after local browser setup, without automatic retries.
    read_timeout = {"loginCode":18, "status":18}.get(action,330)
    timeout = httpx.Timeout(read_timeout, connect=4, write=10, pool=4)
    try:
        async with httpx.AsyncClient(trust_env=False, follow_redirects=False,
                                     timeout=timeout) as client:
            response = await client.request(method, endpoint + "/api/v1/" + path, headers=headers,
                                            json=payload if method == "POST" else None)
    except (httpx.ConnectError, httpx.ConnectTimeout, httpx.PoolTimeout):
        raise XhsError("无法连接本机小红书服务，请重新打开账号页并检查登录状态。") from None
    except httpx.ReadTimeout:
        if action == "loginCode":
            raise XhsError("取码超时，请重新获取。") from None
        if action == "status":
            raise XhsError("检查超时，请稍后重试。") from None
        raise _unconfirmed(action) from None
    except (httpx.HTTPError, OSError):
        raise _unconfirmed(action) from None
    except (ValueError, TypeError, RecursionError, OverflowError):
        raise XhsError("小红书请求参数格式无效。") from None
    if action in ("loginCode", "status") and response.status_code >= 500:
        # Only known labels from the bundled helper may affect the UI. Raw
        # service errors may contain private browser and connection details.
        try:
            failure = response.json()
        except (ValueError, RecursionError):
            failure = None
        reason = failure.get("details") if isinstance(failure, dict) else None
        if reason == "DF_LOGIN_NAVIGATION":
            raise XhsError("无法打开小红书，请检查网络。")
        if action == "loginCode":
            raise XhsError("小红书未返回登录码，请重新获取。")
        raise XhsError("暂时无法确认登录状态，请重试。")
    return _result(action, payload, response)


def login_code(result):
    """Only bounded, inline raster data and the relative timeout reach Swift."""
    if result.get("is_logged_in") is True:
        return {"logged": True}
    image = result.get("img")
    timeout = result.get("timeout")
    invalid = XhsError("未获得有效的登录码，请重新获取。")
    if not isinstance(image, str) or len(image) > 1024 * 1024 or not isinstance(timeout, str):
        raise invalid
    duration = re.fullmatch(r"(?:(\d{1,2})m)?(\d{1,3})s", timeout)
    if duration is None:
        raise invalid
    seconds = int(duration[1] or 0)*60 + int(duration[2])
    prefix, _, data = image.partition(",")
    signature = {"data:image/png;base64": b"\x89PNG\r\n\x1a\n",
                 "data:image/jpeg;base64": b"\xff\xd8\xff"}.get(prefix)
    if not signature or not 1 <= seconds <= 600:
        raise invalid
    try:
        if not base64.b64decode(data, validate=True).startswith(signature):
            raise invalid
    except (ValueError, binascii.Error):
        raise invalid from None
    return {"image":image, "expires":seconds}
