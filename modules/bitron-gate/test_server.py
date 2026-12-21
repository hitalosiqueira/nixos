"""Unit tests for the vault bitron-gate gateway daemon."""

from __future__ import annotations

from collections.abc import Awaitable, Callable
from datetime import UTC, datetime
from typing import Any

import pytest
from aiohttp import web
from server import (
    ButtonNotFoundError,
    GateConfig,
    GateService,
    IntercomOfflineError,
)


class FakeClock:
    def __init__(self, start: float = 1000.0) -> None:
        self.value = start

    def __call__(self) -> float:
        return self.value

    def advance(self, seconds: float) -> None:
        self.value += seconds


class FakeIntercomBackend:
    def __init__(self, *, connected: bool = True, buttons: set[str] | None = None) -> None:
        self._connected = connected
        self._device_name = "Bitron Gate Test"
        self._ringing = False
        self._buttons = (
            {"unlock_gate", "wake_and_unlock_gate", "pickup_and_unlock_gate", "wake_screen"}
            if buttons is None
            else buttons
        )
        self.triggered: list[str] = []
        self._on_ring_rising: Callable[[], Awaitable[None]] | None = None

    @property
    def connected(self) -> bool:
        return self._connected

    @connected.setter
    def connected(self, value: bool) -> None:
        self._connected = value

    @property
    def device_name(self) -> str:
        return self._device_name

    @property
    def ringing(self) -> bool:
        return self._ringing

    async def start(self, on_ring_rising: Callable[[], Awaitable[None]]) -> None:
        self._on_ring_rising = on_ring_rising

    async def stop(self) -> None:
        return None

    async def trigger_button(self, object_id: str) -> None:
        if not self._connected:
            raise IntercomOfflineError("ESP32 offline")
        if object_id not in self._buttons:
            raise ButtonNotFoundError(f"Missing {object_id}")
        self.triggered.append(object_id)

    async def simulate_ring(self) -> None:
        self._ringing = True
        if self._on_ring_rising is not None:
            await self._on_ring_rising()
        self._ringing = False


AUTH_HEADER = {"Authorization": "Bearer test-secret-token"}


async def _make_ntfy_sink(aiohttp_server: Any) -> tuple[str, list[dict[str, str]]]:
    received: list[dict[str, str]] = []

    async def handle_post(request: web.Request) -> web.Response:
        body = await request.text()
        received.append(
            {
                "title": request.headers.get("Title", ""),
                "priority": request.headers.get("Priority", ""),
                "tags": request.headers.get("Tags", ""),
                "body": body,
            }
        )
        return web.Response(text="ok")

    app = web.Application()
    app.router.add_post("/bitron", handle_post)
    srv = await aiohttp_server(app)
    return str(srv.make_url("/bitron")), received


async def _make_gate_client(
    aiohttp_client: Any,
    backend: FakeIntercomBackend,
    clock: FakeClock,
    *,
    ntfy_url: str | None = None,
    default_mode: str = "wake_unlock",
    cooldown_seconds: float = 3.0,
    ring_unlock_delay_ms: int = 0,
) -> tuple[Any, GateService]:
    service = GateService(
        GateConfig(
            api_token="test-secret-token",
            default_mode=default_mode,
            cooldown_seconds=cooldown_seconds,
            ring_unlock_delay_ms=ring_unlock_delay_ms,
            ring_notify_debounce_seconds=15.0,
            ntfy_url=ntfy_url,
        ),
        backend,
        monotonic=clock,
        now_utc=lambda: datetime(2026, 12, 21, 12, 0, 0, tzinfo=UTC),
    )
    await service.start()
    client = await aiohttp_client(service.build_app())
    return client, service


@pytest.mark.asyncio
async def test_healthz_and_auth_enforcement(aiohttp_client: Any) -> None:
    backend = FakeIntercomBackend()
    clock = FakeClock()
    client, service = await _make_gate_client(aiohttp_client, backend, clock)
    try:
        resp = await client.get("/healthz")
        assert resp.status == 200
        assert await resp.json() == {"status": "ok"}

        for method, path in [
            ("GET", "/api/v1/status"),
            ("POST", "/api/v1/unlock"),
            ("POST", "/api/v1/arm"),
            ("POST", "/api/v1/disarm"),
        ]:
            r_missing = await client.request(method, path)
            assert r_missing.status == 401
            r_wrong = await client.request(method, path, headers={"Authorization": "Bearer wrong"})
            assert r_wrong.status == 401
    finally:
        await service.stop()


@pytest.mark.asyncio
async def test_unlock_modes_cooldown_and_offline(aiohttp_client: Any) -> None:
    backend = FakeIntercomBackend()
    clock = FakeClock()
    client, service = await _make_gate_client(aiohttp_client, backend, clock, default_mode="wake_unlock")
    try:
        # Default mode dispatches wake_and_unlock_gate
        r1 = await client.post("/api/v1/unlock", headers=AUTH_HEADER)
        assert r1.status == 200
        data1 = await r1.json()
        assert data1["mode"] == "wake_unlock"
        assert data1["button"] == "wake_and_unlock_gate"
        assert backend.triggered == ["wake_and_unlock_gate"]

        # Immediate repeat hits cooldown (429)
        r2 = await client.post("/api/v1/unlock", headers=AUTH_HEADER)
        assert r2.status == 429
        assert (await r2.json())["error"] == "cooldown_active"

        # After cooldown, explicit unlock mode dispatches unlock_gate
        clock.advance(3.5)
        r3 = await client.post("/api/v1/unlock", headers=AUTH_HEADER, json={"mode": "unlock"})
        assert r3.status == 200
        assert backend.triggered == ["wake_and_unlock_gate", "unlock_gate"]

        # Explicit pickup_unlock mode dispatches pickup_and_unlock_gate (Gate 2)
        clock.advance(3.5)
        r4 = await client.post("/api/v1/unlock", headers=AUTH_HEADER, json={"mode": "pickup_unlock"})
        assert r4.status == 200
        assert backend.triggered == ["wake_and_unlock_gate", "unlock_gate", "pickup_and_unlock_gate"]

        # Invalid mode returns 400
        r_bad = await client.post("/api/v1/unlock", headers=AUTH_HEADER, json={"mode": "bogus"})
        assert r_bad.status == 400

        # Offline ESP32 returns 503
        clock.advance(4.0)
        backend.connected = False
        r_off = await client.post("/api/v1/unlock", headers=AUTH_HEADER)
        assert r_off.status == 503
        assert (await r_off.json())["error"] == "intercom_offline"
    finally:
        await service.stop()


@pytest.mark.asyncio
async def test_ring_to_open_auto_unlock_and_disarm(aiohttp_client: Any, aiohttp_server: Any) -> None:
    ntfy_url, notifications = await _make_ntfy_sink(aiohttp_server)
    backend = FakeIntercomBackend()
    clock = FakeClock()
    client, service = await _make_gate_client(aiohttp_client, backend, clock, ntfy_url=ntfy_url)
    try:
        r_arm = await client.post(
            "/api/v1/arm",
            headers=AUTH_HEADER,
            json={"ttl_seconds": 120},
        )
        assert r_arm.status == 200
        arm_body = await r_arm.json()
        assert arm_body["armed"] is True
        assert arm_body["mode"] == "pickup_unlock"

        r_stat = await client.get("/api/v1/status", headers=AUTH_HEADER)
        assert (await r_stat.json())["armed"] is True

        # Simulated ring fires pickup_and_unlock_gate once and disarms automatically
        await backend.simulate_ring()
        assert backend.triggered == ["pickup_and_unlock_gate"]
        assert len(notifications) == 1
        assert notifications[0]["title"] == "Front gate auto-unlocked"

        r_stat2 = await client.get("/api/v1/status", headers=AUTH_HEADER)
        assert (await r_stat2.json())["armed"] is False

        # Subsequent ring does NOT unlock again, and sends normal ring alert
        await backend.simulate_ring()
        assert backend.triggered == ["pickup_and_unlock_gate"]
        assert len(notifications) == 2
        assert notifications[1]["title"] == "Front gate ringing"

        # Ring notification debounce suppresses immediate repeat spam
        clock.advance(5.0)
        await backend.simulate_ring()
        assert len(notifications) == 2

        clock.advance(16.0)
        await backend.simulate_ring()
        assert len(notifications) == 3
    finally:
        await service.stop()


@pytest.mark.asyncio
async def test_arm_ttl_expiry_and_manual_disarm(aiohttp_client: Any) -> None:
    backend = FakeIntercomBackend()
    clock = FakeClock()
    client, service = await _make_gate_client(aiohttp_client, backend, clock)
    try:
        # Out-of-range TTL rejected
        r_bad = await client.post("/api/v1/arm", headers=AUTH_HEADER, json={"ttl_seconds": 10})
        assert r_bad.status == 400

        # Arm expires cleanly after TTL
        r_arm = await client.post("/api/v1/arm", headers=AUTH_HEADER, json={"ttl_seconds": 60})
        assert r_arm.status == 200
        clock.advance(61.0)
        await backend.simulate_ring()
        assert backend.triggered == []

        # Manual disarm prevents unlock
        await client.post("/api/v1/arm", headers=AUTH_HEADER, json={"ttl_seconds": 60})
        r_dis = await client.post("/api/v1/disarm", headers=AUTH_HEADER)
        assert r_dis.status == 200
        assert (await r_dis.json()) == {"armed": False}
        await backend.simulate_ring()
        assert backend.triggered == []
    finally:
        await service.stop()
