#!/usr/bin/env python3
import argparse
import asyncio
import json
import logging
import os
import signal
import subprocess
from typing import Any, Dict, Iterable, List, Optional

from joycontrol import logging_default as log
from joycontrol.controller import Controller
from joycontrol.controller_state import button_press, button_release
from joycontrol.memory import FlashMemory
from joycontrol.protocol import controller_protocol_factory
from joycontrol.report import InputReport
from joycontrol.server import create_hid_server

LOGGER = logging.getLogger(__name__)

BUTTON_ALIASES = {
    "A": "a", "B": "b", "X": "x", "Y": "y",
    "L": "l", "R": "r", "ZL": "zl", "ZR": "zr",
    "HOME": "home", "PLUS": "plus", "MINUS": "minus", "CAPTURE": "capture",
    "DPAD_UP": "up", "DPAD_DOWN": "down", "DPAD_LEFT": "left", "DPAD_RIGHT": "right",
    "UP": "up", "DOWN": "down", "LEFT": "left", "RIGHT": "right",
    "L_STICK": "l_stick", "R_STICK": "r_stick",
}

STICK_TARGETS = {
    "LEFT": "l_stick_state",
    "RIGHT": "r_stick_state",
}

def normalize_button(name):
    key = str(name).strip().replace("-", "_").replace(" ", "_").upper()
    if not key:
        raise ValueError("Empty button name.")
    return BUTTON_ALIASES.get(key, key.lower())

def extract_buttons(step):
    raw = step.get("buttons")
    if raw is None and "button" in step:
        raw = [step["button"]]
    elif isinstance(raw, str):
        raw = [raw]
    elif raw is None:
        raw = []
    return [normalize_button(b) for b in raw]


class MacroBridge:
    def __init__(
        self,
        bind_host,
        port,
        reconnect_bt_addr=None,
        pair_switch_addr=None,
        auto_reconnect_on_disconnect=False,
    ):
        self.bind_host = bind_host
        self.port = port
        self.reconnect_bt_addr = reconnect_bt_addr
        self.pair_switch_addr = pair_switch_addr
        self.auto_reconnect_on_disconnect = auto_reconnect_on_disconnect
        self.stop_event = asyncio.Event()
        self.connected_event = asyncio.Event()
        self.execution_lock = asyncio.Lock()
        self.transport = None
        self.protocol = None
        self.controller_state = None
        self.server = None
        self._reconnect_handoff_started = False

    async def _send_pre_ready_buttons(self, buttons, duration_ms=80):
        if self.protocol is None or self.controller_state is None or self.protocol.transport is None:
            raise RuntimeError("Controller protocol is not ready.")

        for button in buttons:
            self.controller_state.button_state.set_button(button, pushed=True)
        press_report = InputReport()
        press_report.set_input_report_id(0x30)
        press_report.set_misc()
        press_report.set_vibrator_input()
        await self.protocol.write(press_report)

        if duration_ms > 0:
            await asyncio.sleep(duration_ms / 1000)

        for button in buttons:
            self.controller_state.button_state.set_button(button, pushed=False)
        release_report = InputReport()
        release_report.set_input_report_id(0x30)
        release_report.set_misc()
        release_report.set_vibrator_input()
        await self.protocol.write(release_report)

    async def start(self):
        loop = asyncio.get_running_loop()
        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                loop.add_signal_handler(sig, self.stop_event.set)
            except NotImplementedError:
                pass
        self.server = await asyncio.start_server(self._handle_client, self.bind_host, self.port)
        sockets = self.server.sockets or []
        listen_addrs = ", ".join(str(s.getsockname()) for s in sockets)
        LOGGER.info("Macro bridge listening on %s", listen_addrs or f"{self.bind_host}:{self.port}")
        controller_task = asyncio.create_task(self._run_controller())
        async with self.server:
            await self.stop_event.wait()
        controller_task.cancel()
        try:
            await controller_task
        except asyncio.CancelledError:
            pass
        if self.transport is not None:
            await self.transport.close()

    async def _run_controller(self):
        factory = controller_protocol_factory(Controller.PRO_CONTROLLER, spi_flash=FlashMemory())
        transport, protocol = await create_hid_server(factory, device_id=0, reconnect_bt_addr=self.reconnect_bt_addr)
        self.transport = transport
        self.protocol = protocol
        self.controller_state = protocol.get_controller_state()
        await self.controller_state.connect()
        self.connected_event.set()
        LOGGER.info("Macro bridge controller connected and ready.")
        while not self.stop_event.is_set() and self.protocol.transport is not None:
            await asyncio.sleep(1)
        self.connected_event.clear()
        self.transport = None
        LOGGER.info("Macro bridge controller disconnected.")
        await self._maybe_handoff_to_reconnect()

    async def _maybe_handoff_to_reconnect(self):
        if self._reconnect_handoff_started:
            return
        if self.reconnect_bt_addr is not None:
            return
        if not self.auto_reconnect_on_disconnect:
            return
        if not self.pair_switch_addr:
            return

        self._reconnect_handoff_started = True
        LOGGER.info("Pair session ended; handing off to reconnect mode for %s", self.pair_switch_addr)
        cmd = (
            "cd ~/joycontrol && "
            f"bluetoothctl trust {self.pair_switch_addr} >/dev/null 2>&1 || true; "
            f"MODE=reconnect ./run_macro_bridge_stack.sh {self.pair_switch_addr} "
            "> logs/reconnect_handoff.log 2>&1"
        )
        subprocess.Popen(
            ["/bin/sh", "-lc", cmd],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        self.stop_event.set()

    async def _handle_client(self, reader, writer):
        peer = writer.get_extra_info("peername")
        try:
            raw_data = await reader.read()
            if not raw_data:
                return
            request = json.loads(raw_data.decode("utf-8"))
            response = await self._handle_request(request)
        except Exception as exc:
            LOGGER.exception("Failed to handle macro request from %s", peer)
            response = {"ok": False, "error": str(exc)}
        writer.write((json.dumps(response, ensure_ascii=False) + "\\n").encode("utf-8"))
        await writer.drain()
        writer.close()
        await writer.wait_closed()

    async def _handle_request(self, request):
        command = str(request.get("command", "run_macro"))
        is_connected = self.connected_event.is_set() and self.protocol is not None and self.protocol.transport is not None
        if command == "ping":
            return {"ok": True, "connected": is_connected, "reconnect_bt_addr": self.reconnect_bt_addr}
        if command != "run_macro":
            raise ValueError(f"Unsupported command: {command}")
        allow_before_ready = bool(request.get("allow_before_ready"))
        if not allow_before_ready:
            await self.connected_event.wait()
        elif self.controller_state is None:
            raise ValueError("Controller transport is not ready yet.")
        steps = request.get("steps")
        if steps is None and isinstance(request.get("macro"), dict):
            steps = request["macro"].get("steps")
        if not isinstance(steps, list):
            raise ValueError("Request must include a steps array.")
        async with self.execution_lock:
            steps_executed = await self._run_steps(steps)
        return {"ok": True, "connected": self.connected_event.is_set() and self.protocol is not None and self.protocol.transport is not None, "steps_executed": steps_executed, "name": request.get("name")}

    async def _run_steps(self, steps):
        executed = 0
        for step_index, step in enumerate(steps, start=1):
            if not isinstance(step, dict):
                raise ValueError(f"Step {step_index} must be an object.")
            repeat = int(step.get("repeat", 1))
            if repeat < 1:
                continue
            for _ in range(repeat):
                await self._run_step(step, step_index)
                executed += 1
        return executed

    async def _run_step(self, step, step_index):
        duration_ms = max(0, int(step.get("duration_ms", 100)))
        wait_ms = max(0, int(step.get("wait_ms", 0)))
        if "stick" in step:
            await self._run_stick_step(step, duration_ms, wait_ms, step_index)
            return
        buttons = extract_buttons(step)
        if buttons:
            if not self.connected_event.is_set():
                await self._send_pre_ready_buttons(buttons, duration_ms=duration_ms)
                if wait_ms > 0:
                    await asyncio.sleep(wait_ms / 1000)
                return
            await button_press(self.controller_state, *buttons)
            if duration_ms > 0:
                await asyncio.sleep(duration_ms / 1000)
            await button_release(self.controller_state, *buttons)
        elif duration_ms > 0:
            await asyncio.sleep(duration_ms / 1000)
        if wait_ms > 0:
            await asyncio.sleep(wait_ms / 1000)

    async def _run_stick_step(self, step, duration_ms, wait_ms, step_index):
        stick_name = str(step.get("stick", "")).strip().upper()
        direction = str(step.get("direction", "")).strip().lower()

        if stick_name not in STICK_TARGETS:
            raise ValueError(f"Step {step_index} has unsupported stick target: {stick_name}")
        if direction not in {"up", "down", "left", "right", "up_left", "up_right", "down_left", "down_right", "center"}:
            raise ValueError(f"Step {step_index} has unsupported stick direction: {direction}")

        stick_state = getattr(self.controller_state, STICK_TARGETS[stick_name], None)
        if stick_state is None:
            raise ValueError(f"Stick state {stick_name} is unavailable.")

        if direction == "center":
            stick_state.set_center()
        else:
            if "up" in direction:
                stick_state.set_up()
            if "down" in direction:
                stick_state.set_down()
            if "left" in direction:
                stick_state.set_left()
            if "right" in direction:
                stick_state.set_right()
        await self.controller_state.send()
        if duration_ms > 0:
            await asyncio.sleep(duration_ms / 1000)
        stick_state.set_center()
        await self.controller_state.send()

        if wait_ms > 0:
            await asyncio.sleep(wait_ms / 1000)


async def async_main():
    parser = argparse.ArgumentParser(description="Headless joycontrol bridge server.")
    parser.add_argument("--bind-host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=18864)
    parser.add_argument("--reconnect-bt-addr", default=None)
    args = parser.parse_args()
    bridge = MacroBridge(
        bind_host=args.bind_host,
        port=args.port,
        reconnect_bt_addr=args.reconnect_bt_addr,
        pair_switch_addr=os.environ.get("PAIR_SWITCH_ADDR"),
        auto_reconnect_on_disconnect=os.environ.get("AUTO_RECONNECT_ON_DISCONNECT", "0") == "1",
    )
    await bridge.start()

def main():
    log.configure()
    asyncio.run(async_main())

if __name__ == "__main__":
    main()
