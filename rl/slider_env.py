"""Gymnasium environment bridging Python RL to headless Godot (tests/rl_server.gd)."""

from __future__ import annotations

import json
import socket
import subprocess
import time
from pathlib import Path
from typing import Any

import gymnasium as gym
import numpy as np
from gymnasium import spaces

DEFAULT_GODOT_EXE = r"D:\Tools\GodotEngine\4.7.2\Godot_v4.7.2-stable_win64_console.exe"
PROJECT_ROOT = Path(__file__).resolve().parent.parent


def _find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class SliderEnv(gym.Env):
    metadata = {"render_modes": []}

    def __init__(
        self,
        opponent: str = "circle",
        difficulty: str = "normal",
        step_frames: int = 3,
        max_steps: int = 300,
        raw_thrust: bool = False,
        powerups: bool = False,
        pool_dir: str = "",
        godot_exe: str = DEFAULT_GODOT_EXE,
        port: int = 0,
    ) -> None:
        super().__init__()
        self.opponent = opponent
        self.difficulty = difficulty
        self.step_frames = step_frames
        self.max_steps = max_steps
        self.raw_thrust = raw_thrust
        self.powerups = powerups
        self.pool_dir = pool_dir
        self.godot_exe = godot_exe
        self.port = port if port > 0 else _find_free_port()

        self.observation_space = spaces.Box(
            low=-3.0, high=3.0, shape=(20,), dtype=np.float32
        )
        self.action_space = spaces.Discrete(18)

        self._proc: subprocess.Popen[str] | None = None
        self._sock: socket.socket | None = None
        self._rfile: Any = None
        self._episode_seed: int = -1

    def _ensure_connected(self) -> None:
        if self._sock is not None:
            return

        cmd = [
            self.godot_exe,
            "--headless",
            "--path",
            str(PROJECT_ROOT),
            "--script",
            "res://tests/rl_server.gd",
            "--",
            f"--port={self.port}",
            f"--opponent={self.opponent}",
            f"--difficulty={self.difficulty}",
            f"--step-frames={self.step_frames}",
            f"--max-steps={self.max_steps}",
        ]
        if self.raw_thrust:
            cmd.append("--raw-thrust")
        if self.powerups:
            cmd.append("--powerups")
        if self.pool_dir:
            cmd.append(f"--pool-dir={self.pool_dir}")

        self._proc = subprocess.Popen(
            cmd,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            text=True,
        )

        deadline = time.time() + 20.0
        last_err: Exception | None = None
        while time.time() < deadline:
            if self._proc.poll() is not None:
                raise RuntimeError(
                    f"Godot rl_server exited early with code {self._proc.returncode}"
                )
            try:
                sock = socket.create_connection(("127.0.0.1", self.port), timeout=1.0)
                sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                sock.settimeout(30.0)
                self._sock = sock
                self._rfile = sock.makefile("r", encoding="utf-8")
                return
            except OSError as exc:
                last_err = exc
                time.sleep(0.1)

        self.close()
        raise TimeoutError(f"Failed to connect to rl_server on port {self.port}: {last_err}")

    def _rpc(self, payload: dict[str, Any]) -> dict[str, Any]:
        self._ensure_connected()
        assert self._sock is not None and self._rfile is not None
        raw = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")
        self._sock.sendall(raw)
        line = self._rfile.readline()
        if not line:
            raise ConnectionError("rl_server closed connection unexpectedly")
        resp = json.loads(line)
        if "error" in resp:
            raise RuntimeError(f"rl_server error: {resp['error']}")
        return resp

    def reset(
        self,
        *,
        seed: int | None = None,
        options: dict[str, Any] | None = None,
    ) -> tuple[np.ndarray, dict[str, Any]]:
        super().reset(seed=seed)
        if seed is not None:
            self._episode_seed = int(seed)
        else:
            self._episode_seed = int(self.np_random.integers(0, 2**31 - 1))

        req: dict[str, Any] = {
            "cmd": "reset",
            "seed": self._episode_seed,
            "opponent": (options or {}).get("opponent", self.opponent),
            "difficulty": (options or {}).get("difficulty", self.difficulty),
        }
        resp = self._rpc(req)
        obs = np.asarray(resp["obs"], dtype=np.float32)
        return obs, resp.get("info", {})

    def step(
        self, action: int
    ) -> tuple[np.ndarray, float, bool, bool, dict[str, Any]]:
        resp = self._rpc({"cmd": "step", "action": int(action)})
        obs = np.asarray(resp["obs"], dtype=np.float32)
        return (
            obs,
            float(resp["reward"]),
            bool(resp["terminated"]),
            bool(resp["truncated"]),
            resp.get("info", {}),
        )

    def close(self) -> None:
        if self._sock is not None:
            try:
                self._sock.sendall(b'{"cmd":"close"}\n')
            except OSError:
                pass
            try:
                if self._rfile is not None:
                    self._rfile.close()
                self._sock.close()
            except OSError:
                pass
            self._sock = None
            self._rfile = None

        if self._proc is not None:
            try:
                self._proc.wait(timeout=3.0)
            except subprocess.TimeoutExpired:
                self._proc.kill()
            self._proc = None
