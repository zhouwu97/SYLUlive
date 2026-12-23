"""群签到的真实 SDK 入口；网络与校园账号写入均使用夹具。"""
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from test_group_public_read import fixture
from astrbot_plugin_sylulive.client import IntegrationProblem
from astrbot_plugin_sylulive.main import PUBLIC_GROUP_TOOLS


def group_owner():
    plugin, event, _ = fixture(sender="owner")
    plugin.config["allow_checkin"] = True
    plugin.config["access_rules"] = [{
        "effect": "allow", "subjects": "everyone", "chat_types": ["group"],
        "group_ids": ["allowed-group"], "user_ids": [], "capabilities": ["checkin"],
    }]
    plugin.client = SimpleNamespace(
        generation=1,
        tokens={"scope": "checkin:write"},
        request_legal_consent=AsyncMock(return_value={"version": "fixture-v2", "nonce": "lc_fixture", "expires_in": 600,
            "base_required": True, "edu_required": False}),
        accept_legal_consent=AsyncMock(return_value={"version": "fixture-v2", "expires_in": 0,
            "base_required": False, "edu_required": False}),
        call=AsyncMock(return_value={"data": {
            "already": False, "streak_days": 2, "exp_earned": 5,
            "check_in_date": "2026-11-02",
        }}),
    )
    return plugin, event


@pytest.mark.asyncio
async def test_owner_explicit_group_checkin_stops_default_model():
    plugin, event = group_owner()
    replies = [r async for r in plugin.daily_checkin(event)]
    assert len(replies) == 1 and "签到成功" in str(replies[0])
    plugin.client.call.assert_awaited_once_with("POST", "/me/checkin")
    assert event.is_stopped() and event.call_llm is True
    assert not plugin.allowed(event), "群签到不能开放其他私人模型工具"
    assert "sylulive_checkin_status" not in PUBLIC_GROUP_TOOLS


@pytest.mark.asyncio
async def test_group_status_command_is_readonly_but_model_cannot_read_it():
    plugin, event = group_owner()
    plugin.client.call.return_value = {"data": {
        "checked_in": True, "streak_days": 2, "check_in_date": "2026-11-02",
        "user_id": 987654, "total_exp": 999999,
    }}
    assert "不能由群模型代读" in await plugin.checkin_status(event)
    plugin.client.call.assert_not_called()
    result = await plugin.checkin_result(event, submit=False)
    plugin.client.call.assert_awaited_once_with("GET", "/me/checkin")
    assert "今天已签到" in result and "987654" not in result and "999999" not in result


@pytest.mark.asyncio
@pytest.mark.parametrize("case", ["disabled", "unbound", "readonly", "timeout", "legal_update", "repeat"])
async def test_group_checkin_preserves_consent_and_truthful_outcomes(case):
    plugin, event = group_owner()
    if case == "disabled":
        plugin.config["allow_checkin"] = False
    elif case == "unbound":
        plugin.client.tokens = None
    elif case == "readonly":
        plugin.client.tokens = {"scope": "community:read"}
        plugin.client.refresh_scope = AsyncMock(return_value="community:read")
    elif case == "timeout":
        plugin.client.call.side_effect = IntegrationProblem("network_unavailable")
    elif case == "legal_update":
        plugin.client.call.side_effect = IntegrationProblem("legal_consent_required")
    else:
        plugin.client.call.return_value["data"].update(already=True, exp_earned=0)
    result = await plugin.checkin_result(event, submit=True)
    expected = {"disabled": "尚未启用", "unbound": "没有保存你的 SYLUlive 账号连接凭据", "readonly": "没有签到权限",
                "timeout": "未能确认", "legal_update": "协议已更新", "repeat": "不会重复领奖"}
    assert expected[case] in result and "签到成功" not in result
    if case == "legal_update":
        assert result.startswith("SYLUlive 协议已更新")
        for path in ("/terms", "/privacy"):
            assert plugin.origin + path in result
        assert "本人在当前会话回复“同意协议”" in result
        assert "未能确认" not in result and "/sylu-connect" not in result
    if case in {"disabled", "unbound", "readonly"}:
        plugin.client.call.assert_not_called()


@pytest.mark.asyncio
@pytest.mark.parametrize("text", ["同意协议", "同意", "我同意", "我同意协议"])
async def test_legal_reply_records_explicit_owner_consent_without_repeating_checkin(text):
    from astrbot.core.message.components import Plain, Reply
    plugin, event = group_owner()
    plugin.client.call.side_effect = IntegrationProblem("legal_consent_required")
    await plugin.checkin_result(event, submit=True)
    plugin.client.accept_legal_consent.assert_not_called()
    event.message_obj.message = [Reply(id="bot-prompt", message_str="协议已更新"), Plain(text)]
    replies = [r async for r in plugin.legal_consent_reply(event)]
    assert len(replies) == 1 and "已确认本次协议" in str(replies[0])
    assert event.is_stopped()
    plugin.client.accept_legal_consent.assert_awaited_once_with("lc_fixture", "fixture-v2", "base", generation=1)
    assert plugin.client.call.await_count == 1, "同意协议不能自动重发签到"
    assert [r async for r in plugin.legal_consent_reply(event)] == []


@pytest.mark.asyncio
@pytest.mark.parametrize("case", ["no_request", "other_user", "other_group", "other_bot", "other_platform", "quoted_only", "ordinary_text", "expired", "declined", "permission", "generation", "wrong_document"])
async def test_legal_reply_requires_the_current_person_context_and_request(case):
    from astrbot.core.message.components import Plain, Reply
    plugin, event = group_owner()
    if case != "no_request":
        await plugin.legal_consents.request(event, plugin.client, "checkin")
    event.message_obj.message = [Plain("同意协议")]
    if case == "other_user":
        event.message_obj.sender.user_id = "another-person"
    elif case == "other_group":
        event.message_obj.group_id = "another-group"
    elif case == "other_bot":
        event.message_obj.self_id = "another-bot"
    elif case == "other_platform":
        event.get_platform_id = lambda: "another-platform"
    elif case == "quoted_only":
        event.message_obj.message = [Reply(id="quote", message_str="同意协议", chain=[Plain("同意协议")])]
    elif case == "ordinary_text":
        event.message_obj.message = [Plain("他说同意协议是什么意思")]
    elif case == "expired":
        plugin.legal_consents.now = lambda: float("inf")
    elif case == "declined":
        event.message_obj.message = [Plain("不同意")]
    elif case == "permission":
        plugin.config["allow_checkin"] = False
    elif case == "generation":
        plugin.client.generation += 1
    elif case == "wrong_document":
        event.message_obj.message = [Plain("同意教务授权")]
    replies = [r async for r in plugin.legal_consent_reply(event)]
    plugin.client.accept_legal_consent.assert_not_called()
    assert "已确认本次协议" not in str(replies)


@pytest.mark.asyncio
async def test_legal_chat_confirmation_asks_separately_for_education_and_preserves_network_failure():
    from astrbot.core.message.components import Plain
    plugin, event = group_owner()
    plugin.client.accept_legal_consent.return_value.update(edu_required=True)
    await plugin.legal_consents.request(event, plugin.client, "checkin")
    plugin.client.request_legal_consent.return_value.update(base_required=False, edu_required=True)
    event.message_obj.message = [Plain("同意协议")]
    reply = await plugin.legal_consents.reply(event)
    assert "同意教务授权" in reply
    assert plugin.client.accept_legal_consent.await_args.args[2] == "base"
    plugin.client.accept_legal_consent.side_effect = IntegrationProblem("network_unavailable")
    event.message_obj.message = [Plain("同意教务授权")]
    reply = await plugin.legal_consents.reply(event)
    assert "未能确认协议提交结果" in reply
    assert plugin.client.tokens
    assert await plugin.legal_consents.reply(event) is None


@pytest.mark.asyncio
async def test_legal_chat_confirmation_falls_back_to_website_when_server_does_not_support_it():
    plugin, event = group_owner()
    plugin.client.request_legal_consent.side_effect = IntegrationProblem("service_unavailable")
    reply = await plugin.legal_consents.request(event, plugin.client, "checkin")
    assert plugin.origin + "/web/agreements" in reply
    assert not plugin.legal_consents.rows


@pytest.mark.asyncio
@pytest.mark.parametrize("woken,text,expected", [
    (True, "签到", 1), (True, "帮我签到", 1),
    (False, "签到", 0), (True, "帖子里有人说签到", 0),
    (True, "替其他人签到", 0),
])
async def test_group_shortcuts_require_explicit_self_request(woken, text, expected):
    plugin, event = group_owner()
    event.is_at_or_wake_command, event.message_str = woken, text
    replies = [r async for r in plugin.daily_shortcuts(event)]
    assert len(replies) == expected and plugin.client.call.await_count == expected
