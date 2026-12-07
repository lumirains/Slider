"""Quick end-to-end smoke test for SliderEnv <-> Godot rl_server.gd."""

from __future__ import annotations

import time
from slider_env import SliderEnv


def run_check(opponent: str, steps: int = 100) -> None:
    env = SliderEnv(opponent=opponent, difficulty="normal")
    try:
        obs, info = env.reset(seed=42)
        assert obs.shape == (20,), f"Unexpected obs shape: {obs.shape}"
        t0 = time.perf_counter()
        episodes = 0
        for i in range(steps):
            action = env.action_space.sample()
            obs, reward, terminated, truncated, info = env.step(action)
            if terminated or truncated:
                episodes += 1
                obs, info = env.reset(seed=42 + episodes)
        dt = time.perf_counter() - t0
        print(
            f"[smoke] opponent={opponent:<6s} steps={steps} eps={episodes} "
            f"time={dt:.2f}s ({steps / dt:.1f} RL-steps/s)"
        )
    finally:
        env.close()


if __name__ == "__main__":
    run_check("circle", steps=120)
    run_check("rule", steps=120)
    print("RL-SMOKE PASS")
