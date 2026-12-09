import asyncio
import uuid
from urllib.parse import parse_qs
import httpx
import pytest
from astrbot_plugin_sylulive.client import (
    BusinessClient,
    IntegrationProblem,
    checked_origin,
)


class Store:
    def __init__(self):
        self.value = None

    def load(self):
        return self.value

    def save(self, value):
        self.value = value

    def delete(self):
        self.value = None


@pytest.mark.asyncio
async def test_chat_legal_consent_uses_existing_refresh_and_explicit_version_without_rotating():
    calls = []
    challenge = {"version": "fixture-v2", "nonce": "lc_" + "a" * 32, "expires_in": 600,
                 "base_required": True, "edu_required": False}
    def respond(request):
        form = parse_qs(request.content.decode())
        calls.append((request.url.path, form))
        assert "Authorization" not in request.headers
        assert form["refresh_token"] == ["sr_synthetic"]
        if request.url.path.endswith("challenge"):
            return httpx.Response(200, json=challenge)
        assert form["accepted"] == ["true"] and form["version"] == ["fixture-v2"]
        assert form["nonce"] == [challenge["nonce"]] and form["agreement_type"] == ["base"]
        return httpx.Response(200, json={**challenge, "expires_in": 0, "base_required": False})
    store = Store()
    client = BusinessClient("https://fixture.invalid", store, transport=httpx.MockTransport(respond))
    client._save(tokens())
    client.tokens["expires_at"] = 0
    try:
        shown = await client.request_legal_consent()
        assert len(calls) == 1
        await client.accept_legal_consent(shown["nonce"], shown["version"], "base", generation=client.generation)
        assert client.tokens["refresh_token"] == "sr_synthetic" and len(calls) == 2
        client.generation += 1
        with pytest.raises(IntegrationProblem, match="authorization_changed"):
            await client.accept_legal_consent(shown["nonce"], shown["version"], "base", generation=0)
        assert len(calls) == 2
    finally:
        await client.close()


@pytest.mark.asyncio
@pytest.mark.parametrize("change", [{"version": "bad\nversion"}, {"nonce": "invalid"}, {"expires_in": 0}, {"base_required": "yes"}])
async def test_chat_legal_consent_rejects_invalid_network_challenge(change):
    body = {"version": "fixture-v2", "nonce": "lc_" + "a" * 32, "expires_in": 600,
            "base_required": True, "edu_required": False, **change}
    client = BusinessClient("https://fixture.invalid", Store(), transport=httpx.MockTransport(lambda request: httpx.Response(200, json=body)))
    client._save(tokens())
    try:
        with pytest.raises(IntegrationProblem, match="invalid_response"):
            await client.request_legal_consent()
        assert client.tokens
    finally:
        await client.close()


@pytest.mark.asyncio
async def test_updated_legal_consent_preserves_refresh_across_restart():
    accepted, requests = False, []

    def respond(request):
        requests.append(request)
        if request.url.path.endswith("/token"):
            if not accepted:
                return httpx.Response(403, json={"error": "legal_consent_required"})
            return httpx.Response(200, json=tokens())
        return httpx.Response(200, json={"ok": True})

    store = Store()
    client = BusinessClient("https://fixture.invalid", store, transport=httpx.MockTransport(respond))
    client._save(tokens())
    client.tokens["expires_at"] = 0
    try:
        with pytest.raises(IntegrationProblem, match="legal_consent_required"):
            await client.call("GET", "/binding")
        assert store.value["refresh_token"] == "sr_synthetic"
        assert len(requests) == 1
    finally:
        await client.close()
    accepted = True
    restarted = BusinessClient("https://fixture.invalid", store, transport=httpx.MockTransport(respond))
    try:
        assert await restarted.call("GET", "/binding") == {"ok": True}
        refreshes = [parse_qs(r.content.decode()) for r in requests if r.url.path.endswith("/token")]
        assert refreshes[0] == refreshes[1]
    finally:
        await restarted.close()


@pytest.mark.asyncio
async def test_refresh_lost_response_reuses_saved_request_after_restart():
    seen = []
    def respond(request):
        seen.append(parse_qs(request.content.decode())["refresh_request_id"][0])
        if len(seen) == 1:
            raise httpx.ReadTimeout("synthetic lost response")
        return httpx.Response(200, json=tokens())
    store = Store()
    client = BusinessClient("https://fixture.invalid", store, transport=httpx.MockTransport(respond))
    client._save(tokens())
    client.tokens["expires_at"] = 0
    try:
        with pytest.raises(IntegrationProblem, match="network_unavailable"):
            await client._access()
    finally:
        await client.close()
    restarted = BusinessClient("https://fixture.invalid", store, transport=httpx.MockTransport(respond))
    try:
        await restarted._access()
        assert len(seen) == 2 and seen[0] == seen[1]
        assert "refresh_request_id" not in store.value
    finally:
        await restarted.close()


@pytest.mark.asyncio
async def test_refresh_old_server_rejects_extension_before_rotation():
    seen = []
    def respond(request):
        data = parse_qs(request.content.decode())
        seen.append(data)
        if "refresh_request_id" in data:
            return httpx.Response(400, json={"error": "invalid_request"})
        return httpx.Response(200, json=tokens())
    client = BusinessClient("https://fixture.invalid", Store(), transport=httpx.MockTransport(respond))
    try:
        client._save(tokens())
        client.tokens["expires_at"] = 0
        await client._access()
        assert len(seen) == 2
        assert "refresh_request_id" not in seen[1]
        assert client.tokens is not None
    finally:
        await client.close()


@pytest.mark.asyncio
@pytest.mark.parametrize("revoke", [False, True])
async def test_bot_upload_is_real_multipart_and_inflight_revoke_cannot_commit_result(revoke):
    requests = []
    client = None
    async def respond(request):
        requests.append(request)
        assert request.url.path == "/api/integrations/v1/bot/media"
        assert request.headers["Authorization"] == "Bearer sa_synthetic"
        assert "multipart/form-data; boundary=" in request.headers["content-type"]
        body = await request.aread()
        assert b'name="file"' in body and b"synthetic-approved-bytes" in body
        assert b"student_id" not in body and b"password" not in body
        if revoke:
            client.clear()
        return httpx.Response(200, json={"file_id": 71})
    client = BusinessClient("https://fixture.invalid", Store(), transport=httpx.MockTransport(respond))
    client._save(tokens())
    try:
        operation = client.call("POST", "/bot/media", files={"file": ("approved.png", b"synthetic-approved-bytes", "image/png")})
        if revoke:
            with pytest.raises(IntegrationProblem, match="authorization_changed"):
                await operation
            assert client.tokens is None
        else:
            assert await operation == {"file_id": 71}
            assert client.tokens["scope"] == "community:read", "upload cannot invent bot scopes"
        assert len(requests) == 1
    finally:
        await client.close()


def tokens():
    return {
        "access_token": "sa_synthetic",
        "refresh_token": "sr_synthetic",
        "expires_in": 600,
        "scope": "community:read",
    }


@pytest.mark.parametrize(
    "origin",
    [
        "http://remote.invalid",
        "https://host/a",
        "https://name:pass@host",
        "https://host?x=1",
        "https://host/#frag",
        "file:///tmp/x",
    ],
)
def test_origin_rejects_token_redirect_targets(origin):
    with pytest.raises(ValueError):
        checked_origin(origin)


@pytest.mark.asyncio
async def test_device_flow_and_no_secret_returned():
    requests = []

    def respond(request):
        requests.append(request)
        if request.url.path.endswith("device_authorization"):
            return httpx.Response(
                200,
                json={
                    "device_code": "sd_private",
                    "user_code": "ABCD-1234",
                    "expires_in": 600,
                    "interval": 5,
                    "verification_uri_complete": "https://fixture.invalid/web/connected-apps?user_code=ABCD-1234",
                },
            )
        if request.url.path.endswith("token"):
            return httpx.Response(200, json=tokens())
        return httpx.Response(200, json={"account": {"id": 1}})

    store = Store()
    client = BusinessClient(
        "https://fixture.invalid", store, transport=httpx.MockTransport(respond)
    )
    try:
        result = await client.begin(str(uuid.uuid4()), "测试安装", False)
        assert "sd_private" not in str(result)
        with pytest.raises(IntegrationProblem, match="poll_later"):
            await client.poll(wait=False)
        client.pending["next"] = 0
        await client.poll()
        assert client.pending is None and store.value["refresh_token"] == "sr_synthetic"
        assert (await client.call("GET", "/binding"))["account"]["id"] == 1
        assert requests[-1].headers["Authorization"] == "Bearer sa_synthetic"
    finally:
        await client.close()


@pytest.mark.asyncio
async def test_refresh_is_single_flight_and_network_failure_preserves_tokens():
    refreshes = 0

    async def respond(request):
        nonlocal refreshes
        if request.url.path.endswith("token"):
            refreshes += 1
            await asyncio.sleep(0.01)
            return httpx.Response(200, json=tokens())
        return httpx.Response(200, json={"ok": True})

    store = Store()
    client = BusinessClient(
        "https://fixture.invalid", store, transport=httpx.MockTransport(respond)
    )
    try:
        client._save(tokens())
        client.tokens["expires_at"] = 0
        await asyncio.gather(*[client.call("GET", "/binding") for _ in range(8)])
        assert refreshes == 1
        await client.http.aclose()

        def fail(request):
            raise httpx.ReadTimeout("synthetic")

        client.http = httpx.AsyncClient(
            base_url=client.origin, transport=httpx.MockTransport(fail)
        )
        client.tokens["expires_at"] = 0
        with pytest.raises(IntegrationProblem, match="network_unavailable"):
            await client.call("GET", "/binding")
        assert client.tokens is not None and store.value is not None
    finally:
        await client.close()


@pytest.mark.asyncio
async def test_no_redirect_and_no_remote_body_or_token_in_errors():
    for response in [
        httpx.Response(302, headers={"location": "https://other.invalid"}),
        httpx.Response(500, json={"error": "danger sa_secret with html"}),
    ]:
        client = BusinessClient(
            "https://fixture.invalid",
            Store(),
            transport=httpx.MockTransport(lambda req: response),
        )
        client._save(tokens())
        try:
            with pytest.raises(IntegrationProblem) as problem:
                await client.call("GET", "/binding")
            assert "sa_secret" not in str(problem.value) and "danger" not in str(
                problem.value
            )
        finally:
            await client.close()


@pytest.mark.asyncio
async def test_disconnect_failure_does_not_claim_revocation():
    client = BusinessClient(
        "https://fixture.invalid",
        Store(),
        transport=httpx.MockTransport(
            lambda r: httpx.Response(503, json={"error": "service_unavailable"})
        ),
    )
    client._save(tokens())
    try:
        with pytest.raises(IntegrationProblem):
            await client.disconnect()
        assert client.tokens is not None
    finally:
        await client.close()


@pytest.mark.asyncio
@pytest.mark.parametrize("old_status", [200, 401])
async def test_old_response_cannot_clear_or_return_data_after_reconnection(old_status):
    started, release = asyncio.Event(), asyncio.Event()

    async def respond(request):
        if request.url.path.endswith("/binding"):
            started.set()
            await release.wait()
            return httpx.Response(
                old_status, json={"code": "invalid_token", "account": "old"}
            )
        if request.url.path.endswith("device_authorization"):
            return httpx.Response(
                200,
                json={
                    "device_code": "sd_new",
                    "user_code": "NEW1-NEW2",
                    "expires_in": 600,
                    "interval": 5,
                    "verification_uri_complete": "https://fixture.invalid/web/connected-apps?user_code=NEW1-NEW2",
                },
            )
        if request.url.path.endswith("token"):
            return httpx.Response(
                200,
                json={**tokens(), "access_token": "sa_new", "refresh_token": "sr_new"},
            )
        return httpx.Response(200, json={})

    store = Store()
    client = BusinessClient(
        "https://fixture.invalid", store, transport=httpx.MockTransport(respond)
    )
    try:
        client._save(tokens())
        old = asyncio.create_task(client.call("GET", "/binding"))
        await started.wait()
        await client.disconnect()
        await client.begin(str(uuid.uuid4()), "新的合成安装", False)
        client.pending["next"] = 0
        await client.poll()
        release.set()
        with pytest.raises(IntegrationProblem):
            await old
        assert client.tokens is not None and client.tokens["access_token"] == "sa_new"
        assert store.value["refresh_token"] == "sr_new"
    finally:
        release.set()
        await client.close()


@pytest.mark.asyncio
async def test_old_access_error_after_refresh_preserves_current_credentials():
    started, release = asyncio.Event(), asyncio.Event()

    async def respond(request):
        if request.url.path.endswith("/token"):
            return httpx.Response(
                200,
                json={
                    **tokens(),
                    "access_token": "sa_refreshed",
                    "refresh_token": "sr_refreshed",
                },
            )
        if request.headers.get("Authorization") == "Bearer sa_synthetic":
            started.set()
            await release.wait()
            return httpx.Response(401, json={"code": "invalid_token"})
        return httpx.Response(200, json={"ok": True})

    store = Store()
    client = BusinessClient(
        "https://fixture.invalid", store, transport=httpx.MockTransport(respond)
    )
    try:
        client._save(tokens())
        old = asyncio.create_task(client.call("GET", "/binding"))
        await started.wait()
        client.tokens["expires_at"] = 0
        assert (await client.call("GET", "/binding"))["ok"]
        release.set()
        with pytest.raises(IntegrationProblem):
            await old
        assert (
            client.tokens is not None
            and client.tokens["access_token"] == "sa_refreshed"
        )
        assert store.value["refresh_token"] == "sr_refreshed"
    finally:
        release.set()
        await client.close()


@pytest.mark.asyncio
async def test_waiting_old_call_does_not_read_new_authorization():
    requests = []

    def respond(request):
        requests.append(request)
        return httpx.Response(200, json={"account": "new"})

    client = BusinessClient(
        "https://fixture.invalid", Store(), transport=httpx.MockTransport(respond)
    )
    try:
        client._save(tokens())
        await client.lock.acquire()
        old = asyncio.create_task(client.call("GET", "/binding"))
        await asyncio.sleep(0)
        client.clear()
        client._save({**tokens(), "access_token": "sa_new", "refresh_token": "sr_new"})
        client.lock.release()
        with pytest.raises(IntegrationProblem, match="authorization_changed"):
            await old
        assert not requests
        assert client.tokens["access_token"] == "sa_new"
    finally:
        await client.close()


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "code,clears",
    [
        ("invalid_token", True),
        ("authorization_changed", True),
        ("academic_verification_required", True),
        ("account_unavailable", True),
        ("insufficient_scope", False),
    ],
)
async def test_current_authorization_errors_still_clear_only_when_required(
    code, clears
):
    store = Store()
    client = BusinessClient(
        "https://fixture.invalid",
        store,
        transport=httpx.MockTransport(
            lambda r: httpx.Response(403, json={"code": code})
        ),
    )
    try:
        client._save(tokens())
        with pytest.raises(IntegrationProblem, match=code):
            await client.call("GET", "/binding")
        assert (client.tokens is None) == clears
        assert (store.value is None) == clears
    finally:
        await client.close()


@pytest.mark.asyncio
async def test_refresh_scope_reads_permissions_changed_on_website_without_reconnect():
    async def respond(request):
        assert request.url.path.endswith("/token")
        return httpx.Response(
            200,
            json={**tokens(), "access_token": "sa_widened", "refresh_token": "sr_widened", "scope": "checkin:write community:read"},
        )

    store = Store()
    client = BusinessClient("https://fixture.invalid", store, transport=httpx.MockTransport(respond))
    try:
        client._save(tokens())
        generation = client.generation
        assert "checkin:write" in (await client.refresh_scope()).split()
        assert client.generation == generation, "原地改权限不能被当成换绑"
        assert store.value["scope"] == "checkin:write community:read"
    finally:
        await client.close()
