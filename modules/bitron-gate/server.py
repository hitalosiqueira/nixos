"""Bitron video intercom gateway daemon for vault.

Maintains a persistent Noise-encrypted ESPHome Native API connection to the
local ESP32 controller and exposes a localhost-only Bearer-authenticated JSON
REST API (proxied over Tailscale HTTPS by Caddy) plus ntfy ring notifications.
"""

from __future__ import annotations

import argparse
import asyncio
import hmac
import json
import logging
import os
import signal
import sys
import time
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, Protocol

import aioesphomeapi
from aiohttp import ClientError, ClientSession, ClientTimeout, web

LOG = logging.getLogger("bitron-gate")

MODE_TO_BUTTON: dict[str, str] = {
    "unlock": "unlock_gate",
    "wake_unlock": "wake_and_unlock_gate",
    "pickup_unlock": "pickup_and_unlock_gate",
    "wake": "wake_screen",
}

ARM_MODES: frozenset[str] = frozenset({"unlock", "wake_unlock", "pickup_unlock"})
DEFAULT_ARM_MODE = "pickup_unlock"
MIN_ARM_TTL_SECONDS = 30
MAX_ARM_TTL_SECONDS = 900
DEFAULT_ARM_TTL_SECONDS = 300


class IntercomOfflineError(RuntimeError):
    """Raised when an unlock action is requested while the ESP32 is offline."""


class ButtonNotFoundError(RuntimeError):
    """Raised when the ESP32 does not advertise the requested template button."""


class IntercomBackend(Protocol):
    """Abstract interface to the ESP32 intercom controller."""

    @property
    def connected(self) -> bool: ...

    @property
    def device_name(self) -> str: ...

    @property
    def ringing(self) -> bool: ...

    async def start(self, on_ring_rising: Callable[[], Awaitable[None]]) -> None: ...

    async def stop(self) -> None: ...

    async def trigger_button(self, object_id: str) -> None: ...


class ESPHomeIntercomBackend:
    """Noise-encrypted ESPHome Native API client with automatic reconnection."""

    def __init__(self, host: str, port: int, noise_psk: str) -> None:
        self._host = host
        self._port = port
        self._client = aioesphomeapi.APIClient(
            address=host,
            port=port,
            password="",
            noise_psk=noise_psk,
        )
        self._reconnect: aioesphomeapi.ReconnectLogic | None = None
        self._connected = False
        self._device_name = host
        self._ringing = False
        self._ring_key: int | None = None
        self._button_keys: dict[str, int] = {}
        self._on_ring_rising: Callable[[], Awaitable[None]] | None = None
        self._background_tasks: set[asyncio.Task[Any]] = set()

    @property
    def connected(self) -> bool:
        return self._connected

    @property
    def device_name(self) -> str:
        return self._device_name

    @property
    def ringing(self) -> bool:
        return self._ringing

    async def start(self, on_ring_rising: Callable[[], Awaitable[None]]) -> None:
        self._on_ring_rising = on_ring_rising
        self._reconnect = aioesphomeapi.ReconnectLogic(
            client=self._client,
            on_connect=self._on_connect,
            on_disconnect=self._on_disconnect,
            name=self._host,
            on_connect_error=self._on_connect_error,
        )
        await self._reconnect.start()

    async def stop(self) -> None:
        if self._reconnect is not None:
            await self._reconnect.stop()
            self._reconnect = None
        for task in list(self._background_tasks):
            task.cancel()
        if self._background_tasks:
            await asyncio.gather(*self._background_tasks, return_exceptions=True)
        self._background_tasks.clear()
        await self._client.disconnect()
        self._connected = False
        self._ringing = False

    async def _on_connect(self) -> None:
        info = await self._client.device_info()
        entities, _ = await self._client.list_entities_services()
        self._device_name = info.friendly_name or info.name or self._host
        self._button_keys = {
            entity.object_id: entity.key
            for entity in entities
            if isinstance(entity, aioesphomeapi.ButtonInfo)
        }
        self._ring_key = next(
            (
                entity.key
                for entity in entities
                if isinstance(entity, aioesphomeapi.BinarySensorInfo)
                and entity.object_id == "ringing"
            ),
            None,
        )
        self._ringing = False
        self._client.subscribe_states(self._on_state)
        self._connected = True
        LOG.info(
            "Connected to ESPHome device %s (%s:%d); buttons=%s ring_sensor=%s",
            self._device_name,
            self._host,
            self._port,
            sorted(self._button_keys),
            self._ring_key is not None,
        )

    async def _on_disconnect(self, expected_disconnect: bool) -> None:
        self._connected = False
        self._ringing = False
        level = logging.INFO if expected_disconnect else logging.WARNING
        LOG.log(
            level,
            "Disconnected from ESPHome device %s (expected=%s)",
            self._device_name,
            expected_disconnect,
        )

    async def _on_connect_error(self, err: Exception) -> None:
        LOG.warning("ESPHome connection attempt to %s:%d failed: %s", self._host, self._port, err)

    def _on_state(self, state: aioesphomeapi.EntityState) -> None:
        if not isinstance(state, aioesphomeapi.BinarySensorState):
            return
        if self._ring_key is None or state.key != self._ring_key:
            return
        previous = self._ringing
        current = bool(state.state)
        self._ringing = current
        if not previous and current and self._on_ring_rising is not None:
            task = asyncio.create_task(self._on_ring_rising())
            self._background_tasks.add(task)
            task.add_done_callback(self._background_tasks.discard)

    async def trigger_button(self, object_id: str) -> None:
        if not self._connected:
            raise IntercomOfflineError("ESP32 intercom controller is offline")
        key = self._button_keys.get(object_id)
        if key is None:
            raise ButtonNotFoundError(f"ESPHome button {object_id!r} not found on device")
        self._client.button_command(key)


@dataclass(frozen=True)
class GateConfig:
    api_token: str
    default_mode: str = "wake_unlock"
    cooldown_seconds: float = 3.0
    ring_unlock_delay_ms: int = 800
    ring_notify_debounce_seconds: float = 15.0
    ntfy_url: str | None = None


class GateService:
    """Core state machine and HTTP API handlers for Bitron gate integration."""

    def __init__(
        self,
        config: GateConfig,
        backend: IntercomBackend,
        *,
        monotonic: Callable[[], float] = time.monotonic,
        now_utc: Callable[[], datetime] | None = None,
    ) -> None:
        if config.default_mode not in ARM_MODES:
            raise ValueError(f"Unsupported default_mode: {config.default_mode!r}")
        if not config.api_token:
            raise ValueError("api_token must not be empty")
        self._cfg = config
        self._backend = backend
        self._monotonic = monotonic
        self._now_utc = now_utc or (lambda: datetime.now(UTC))
        self._lock = asyncio.Lock()
        self._http_client: ClientSession | None = None

        self._last_unlock_mono: float | None = None
        self._last_unlock_at: str | None = None
        self._last_ring_at: str | None = None
        self._last_ring_notify_mono: float | None = None

        self._armed_until_mono: float | None = None
        self._armed_until_at: str | None = None
        self._armed_mode: str | None = None

    async def start(self) -> None:
        self._http_client = ClientSession(timeout=ClientTimeout(total=10))
        await self._backend.start(self.handle_ring_rising)

    async def stop(self) -> None:
        await self._backend.stop()
        if self._http_client is not None:
            await self._http_client.close()
            self._http_client = None

    def _refresh_arm_state(self) -> bool:
        if self._armed_until_mono is None:
            return False
        if self._monotonic() >= self._armed_until_mono:
            LOG.info("Ring-to-Open arm expired")
            self._armed_until_mono = None
            self._armed_until_at = None
            self._armed_mode = None
            return False
        return True

    def _cooldown_remaining(self) -> float:
        if self._last_unlock_mono is None:
            return 0.0
        elapsed = self._monotonic() - self._last_unlock_mono
        remaining = self._cfg.cooldown_seconds - elapsed
        return max(0.0, remaining)

    def _is_authorized(self, request: web.Request) -> bool:
        header = request.headers.get("Authorization", "")
        prefix = "Bearer "
        if not header.startswith(prefix):
            return False
        provided = header[len(prefix) :].strip()
        return hmac.compare_digest(provided, self._cfg.api_token)

    def _require_auth(self, request: web.Request) -> web.Response | None:
        if self._is_authorized(request):
            return None
        LOG.warning("Unauthorized API request: %s %s from %s", request.method, request.path, request.remote)
        return web.json_response({"error": "unauthorized"}, status=401)

    async def _send_ntfy(self, title: str, body: str, *, tags: str, priority: str = "high") -> None:
        if not self._cfg.ntfy_url or self._http_client is None:
            return
        headers = {
            "Title": title,
            "Priority": priority,
            "Tags": tags,
        }
        try:
            async with self._http_client.post(
                self._cfg.ntfy_url,
                data=body.encode("utf-8"),
                headers=headers,
            ) as resp:
                if resp.status >= 400:
                    LOG.warning("ntfy push returned HTTP %d", resp.status)
        except (ClientError, TimeoutError, OSError) as err:
            LOG.warning("Failed to send ntfy notification: %s", err)

    async def handle_ring_rising(self) -> None:
        now_dt = self._now_utc()
        now_mono = self._monotonic()
        armed_mode: str | None = None
        should_notify_ring = False

        async with self._lock:
            self._last_ring_at = now_dt.isoformat()
            LOG.info("Incoming Bitron intercom ring detected")
            if self._refresh_arm_state():
                armed_mode = self._armed_mode
                self._armed_until_mono = None
                self._armed_until_at = None
                self._armed_mode = None
            elif (
                self._last_ring_notify_mono is None
                or (now_mono - self._last_ring_notify_mono) >= self._cfg.ring_notify_debounce_seconds
            ):
                self._last_ring_notify_mono = now_mono
                should_notify_ring = True

        if armed_mode is not None:
            delay_s = self._cfg.ring_unlock_delay_ms / 1000.0
            if delay_s > 0:
                await asyncio.sleep(delay_s)
            button_id = MODE_TO_BUTTON[armed_mode]
            try:
                await self._backend.trigger_button(button_id)
                async with self._lock:
                    self._last_unlock_mono = self._monotonic()
                    self._last_unlock_at = self._now_utc().isoformat()
                LOG.info("Ring-to-Open triggered %s and disarmed", button_id)
                await self._send_ntfy(
                    "Front gate auto-unlocked",
                    f"Ring-to-Open triggered ({armed_mode}) at {self._last_unlock_at} and disarmed.",
                    tags="unlock,door",
                    priority="high",
                )
            except (IntercomOfflineError, ButtonNotFoundError) as err:
                LOG.error("Ring-to-Open auto-unlock failed: %s", err)
                await self._send_ntfy(
                    "Front gate ringing (auto-unlock failed)",
                    f"Ring detected while armed, but unlock failed: {err}",
                    tags="warning,bell",
                    priority="high",
                )
            return

        if should_notify_ring:
            await self._send_ntfy(
                "Front gate ringing",
                f"Incoming Bitron intercom call at {now_dt.isoformat()}.",
                tags="bell,door",
                priority="high",
            )

    async def handle_healthz(self, _request: web.Request) -> web.Response:
        return web.json_response({"status": "ok"})

    async def handle_status(self, request: web.Request) -> web.Response:
        if (err := self._require_auth(request)) is not None:
            return err
        async with self._lock:
            armed = self._refresh_arm_state()
            payload = {
                "esp_connected": self._backend.connected,
                "device_name": self._backend.device_name,
                "ringing": self._backend.ringing,
                "armed": armed,
                "armed_until": self._armed_until_at,
                "armed_mode": self._armed_mode,
                "last_ring_at": self._last_ring_at,
                "last_unlock_at": self._last_unlock_at,
                "default_mode": self._cfg.default_mode,
            }
        return web.json_response(payload)

    async def _read_optional_json(self, request: web.Request) -> tuple[dict[str, Any] | None, web.Response | None]:
        raw = await request.read()
        if not raw.strip():
            return {}, None
        try:
            data = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            return None, web.json_response({"error": "invalid_json"}, status=400)
        if not isinstance(data, dict):
            return None, web.json_response({"error": "invalid_json_object"}, status=400)
        return data, None

    async def handle_unlock(self, request: web.Request) -> web.Response:
        if (err := self._require_auth(request)) is not None:
            return err
        body, parse_err = await self._read_optional_json(request)
        if parse_err is not None or body is None:
            return parse_err or web.json_response({"error": "invalid_json"}, status=400)

        requested_mode = body.get("mode", "auto")
        if not isinstance(requested_mode, str):
            return web.json_response({"error": "invalid_mode"}, status=400)
        resolved_mode = self._cfg.default_mode if requested_mode == "auto" else requested_mode
        button_id = MODE_TO_BUTTON.get(resolved_mode)
        if button_id is None:
            return web.json_response(
                {"error": "invalid_mode", "allowed": ["auto", *sorted(MODE_TO_BUTTON)]},
                status=400,
            )

        async with self._lock:
            remaining = self._cooldown_remaining()
            if remaining > 0:
                return web.json_response(
                    {"error": "cooldown_active", "retry_after_seconds": round(remaining, 2)},
                    status=429,
                )
            try:
                await self._backend.trigger_button(button_id)
            except IntercomOfflineError:
                return web.json_response({"error": "intercom_offline"}, status=503)
            except ButtonNotFoundError as err:
                LOG.error("Button missing on ESPHome device: %s", err)
                return web.json_response({"error": "button_not_found", "detail": str(err)}, status=502)

            self._last_unlock_mono = self._monotonic()
            self._last_unlock_at = self._now_utc().isoformat()
            triggered_at = self._last_unlock_at
            LOG.info("Dispatched gate action mode=%s button=%s", resolved_mode, button_id)

        return web.json_response(
            {
                "ok": True,
                "mode": resolved_mode,
                "button": button_id,
                "triggered_at": triggered_at,
            }
        )

    async def handle_arm(self, request: web.Request) -> web.Response:
        if (err := self._require_auth(request)) is not None:
            return err
        body, parse_err = await self._read_optional_json(request)
        if parse_err is not None or body is None:
            return parse_err or web.json_response({"error": "invalid_json"}, status=400)

        raw_ttl = body.get("ttl_seconds", DEFAULT_ARM_TTL_SECONDS)
        if isinstance(raw_ttl, bool) or not isinstance(raw_ttl, int):
            return web.json_response({"error": "invalid_ttl_seconds"}, status=400)
        if raw_ttl < MIN_ARM_TTL_SECONDS or raw_ttl > MAX_ARM_TTL_SECONDS:
            return web.json_response(
                {
                    "error": "ttl_out_of_range",
                    "min_seconds": MIN_ARM_TTL_SECONDS,
                    "max_seconds": MAX_ARM_TTL_SECONDS,
                },
                status=400,
            )

        mode = body.get("mode", DEFAULT_ARM_MODE)
        if not isinstance(mode, str) or mode not in ARM_MODES:
            return web.json_response(
                {"error": "invalid_mode", "allowed": sorted(ARM_MODES)},
                status=400,
            )

        async with self._lock:
            now_mono = self._monotonic()
            now_dt = self._now_utc()
            self._armed_until_mono = now_mono + raw_ttl
            self._armed_until_at = (now_dt + timedelta(seconds=raw_ttl)).isoformat()
            self._armed_mode = mode
            armed_until = self._armed_until_at
            LOG.info("Armed Ring-to-Open mode=%s ttl=%ds until=%s", mode, raw_ttl, armed_until)

        return web.json_response(
            {
                "armed": True,
                "mode": mode,
                "ttl_seconds": raw_ttl,
                "armed_until": armed_until,
            }
        )

    async def handle_disarm(self, request: web.Request) -> web.Response:
        if (err := self._require_auth(request)) is not None:
            return err
        async with self._lock:
            was_armed = self._refresh_arm_state()
            self._armed_until_mono = None
            self._armed_until_at = None
            self._armed_mode = None
            if was_armed:
                LOG.info("Disarmed Ring-to-Open manually")
        return web.json_response({"armed": False})

    def build_app(self) -> web.Application:
        app = web.Application()
        app.router.add_get("/healthz", self.handle_healthz)
        app.router.add_get("/api/v1/status", self.handle_status)
        app.router.add_post("/api/v1/unlock", self.handle_unlock)
        app.router.add_post("/api/v1/arm", self.handle_arm)
        app.router.add_post("/api/v1/disarm", self.handle_disarm)
        return app


def _read_secret_file(path: str | None, cred_name: str, *, required: bool) -> str | None:
    resolved: Path | None = None
    if path:
        resolved = Path(path)
    else:
        cred_dir = os.environ.get("CREDENTIALS_DIRECTORY")
        if cred_dir:
            candidate = Path(cred_dir) / cred_name
            if candidate.is_file():
                resolved = candidate
    if resolved is None:
        if required:
            raise SystemExit(f"Missing required secret {cred_name!r} (pass CLI flag or systemd LoadCredential)")
        return None
    value = resolved.read_text(encoding="utf-8").strip()
    if required and not value:
        raise SystemExit(f"Secret file {resolved} is empty")
    return value or None


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Bitron video intercom gateway daemon for vault")
    parser.add_argument("--listen-host", default="127.0.0.1")
    parser.add_argument("--listen-port", type=int, default=8090)
    parser.add_argument("--esp-host", required=True)
    parser.add_argument("--esp-port", type=int, default=6053)
    parser.add_argument("--default-mode", choices=sorted(ARM_MODES), default="wake_unlock")
    parser.add_argument("--cooldown-seconds", type=float, default=3.0)
    parser.add_argument("--ring-unlock-delay-ms", type=int, default=800)
    parser.add_argument("--ring-notify-debounce-seconds", type=float, default=15.0)
    parser.add_argument("--api-token-file", default=None)
    parser.add_argument("--esphome-psk-file", default=None)
    parser.add_argument("--ntfy-url-file", default=None)
    return parser.parse_args(argv)


async def _run_server(args: argparse.Namespace) -> None:
    api_token = _read_secret_file(args.api_token_file, "api_token", required=True)
    esphome_psk = _read_secret_file(args.esphome_psk_file, "esphome_psk", required=True)
    ntfy_url = _read_secret_file(args.ntfy_url_file, "ntfy_url", required=False)
    assert api_token is not None and esphome_psk is not None

    backend = ESPHomeIntercomBackend(args.esp_host, args.esp_port, esphome_psk)
    service = GateService(
        GateConfig(
            api_token=api_token,
            default_mode=args.default_mode,
            cooldown_seconds=args.cooldown_seconds,
            ring_unlock_delay_ms=args.ring_unlock_delay_ms,
            ring_notify_debounce_seconds=args.ring_notify_debounce_seconds,
            ntfy_url=ntfy_url,
        ),
        backend,
    )

    app = service.build_app()
    runner = web.AppRunner(app, access_log=None)
    await runner.setup()
    site = web.TCPSite(runner, args.listen_host, args.listen_port)
    await site.start()
    await service.start()

    LOG.info(
        "bitron-gate listening on http://%s:%d (esp=%s:%d, default_mode=%s, ntfy=%s)",
        args.listen_host,
        args.listen_port,
        args.esp_host,
        args.esp_port,
        args.default_mode,
        "enabled" if ntfy_url else "disabled",
    )

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, stop_event.set)

    try:
        await stop_event.wait()
    finally:
        LOG.info("Shutting down bitron-gate")
        await service.stop()
        await runner.cleanup()


def main(argv: list[str] | None = None) -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(levelname)s %(name)s: %(message)s",
    )
    args = parse_args(sys.argv[1:] if argv is None else argv)
    asyncio.run(_run_server(args))


if __name__ == "__main__":
    main()
