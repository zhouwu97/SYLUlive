"""原会话本人对已展示协议的确认；内存不保存聊天正文或凭据。"""
import time

from .client import IntegrationProblem
from .group_confirmations import identity, policy_stamp


class LegalConsents:
    def __init__(self, plugin, *, now=time.monotonic):
        self.plugin, self.now, self.rows = plugin, now, {}

    async def request(self, event, client, action):
        generation, stamp = client.generation, policy_stamp(self.plugin.config)
        try:
            challenge = await client.request_legal_consent()
        except IntegrationProblem as error:
            if error.code in {"connect_first", "authorization_pending", "authorization_changed"}:
                return self.plugin.problem(error)
            return self.plugin.problem(IntegrationProblem("legal_consent_required"))
        if (generation != client.generation or stamp != policy_stamp(self.plugin.config)
                or not self.plugin.permission(event, action).allowed):
            return "权限或账号连接已变化，请重新发起本人的操作。"
        if not challenge["base_required"] and not challenge["edu_required"]:
            self.rows.pop(identity(event), None)
            return "当前协议已确认，原连接保留。请重新发送刚才的命令。"
        self.rows = {key: row for key, row in self.rows.items() if row["expires"] > self.now()}
        if len(self.rows) >= 256 and identity(event) not in self.rows:
            return self.plugin.problem(IntegrationProblem("legal_consent_required"))
        agreement_type = "base" if challenge["base_required"] else "education"
        self.rows[identity(event)] = {"client": client, "action": action, "generation": generation,
            "stamp": stamp, "nonce": challenge["nonce"], "version": challenge["version"],
            "agreement_type": agreement_type, "expires": self.now() + challenge["expires_in"]}
        origin, version = self.plugin.origin, challenge["version"]
        if agreement_type == "base":
            return (f"SYLUlive 协议已更新（{version}），请本人阅读：\n"
                    f"用户协议：{origin}/terms\n隐私政策：{origin}/privacy\n"
                    "是否同意本次展示的用户协议与隐私政策？请本人在当前会话回复“同意协议”，不同意回复“不同意”。\n"
                    "10分钟内有效。现有连接已保留，无需重新绑定。")
        return (f"教务数据专项授权已更新（{version}），请本人单独阅读：\n"
                f"{origin}/privacy#edu-data-consent\n"
                "是否同意这项教务数据授权？请本人在当前会话回复“同意教务授权”，不同意回复“不同意”。\n"
                "10分钟内有效。本次只确认教务专项授权。")

    async def reply(self, event):
        from astrbot.core.message.components import Plain
        # 只读本条消息的文字，引用消息或转发节点中的“同意”不参与确认。
        text = "".join(component.text for component in event.get_messages() if isinstance(component, Plain)).strip().lstrip("/").rstrip("。！!")
        base = {"同意协议", "我同意协议"}
        education = {"同意教务授权", "我同意教务授权"}
        agreed = base | education | {"同意", "我同意"}
        declined = {"不同意", "不同意协议", "不同意教务授权", "拒绝", "取消"}
        row = self.rows.get(identity(event))
        if row is None:
            if text in base | education and event.is_at_or_wake_command:
                return "当前会话没有有效的待确认协议，请重新发送原命令，核对当前版本后再确认。"
            return None
        if text not in agreed | declined:
            return None
        if (text in base and row["agreement_type"] != "base") or (text in education and row["agreement_type"] != "education"):
            return "本次待确认的协议与回复不一致，请按上方提示确认。"
        self.rows.pop(identity(event))
        if row["expires"] <= self.now():
            return "这次协议确认已过期，请重新发送刚才的命令，核对当前版本。"
        if text in declined:
            return "未提交协议同意。相关功能保持暂停，现有连接保留。"
        client = row["client"]
        if (row["stamp"] != policy_stamp(self.plugin.config)
                or not self.plugin.permission(event, row["action"]).allowed):
            return "当前权限已变化，未提交协议同意，请重新发起本人的操作。"
        try:
            current, _ = self.plugin.subject_account(event, row["action"])
            if current is not client or row["generation"] != client.generation:
                return "账号连接已变化，未提交协议同意，请重新发起本人的操作。"
            result = await client.accept_legal_consent(row["nonce"], row["version"], row["agreement_type"], generation=row["generation"])
        except IntegrationProblem as error:
            if error.code == "network_unavailable":
                return "未能确认协议提交结果。请重新发送 /sylu-status 核实；本次不会自动重发确认。"
            return self.plugin.problem(error)
        if row["generation"] != client.generation or row["stamp"] != policy_stamp(self.plugin.config):
            return "本次协议确认已提交，但账号或权限已变化，请重新核对当前连接。"
        if result["base_required"] or result["edu_required"]:
            return "这项协议已确认。\n" + await self.request(event, client, row["action"])
        return f"已确认本次协议（{row['version']}），原连接可继续使用。请重新发送刚才的命令。"
