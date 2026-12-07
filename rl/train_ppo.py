"""Minimal PPO training script for Slider (curriculum: circle -> rule)."""

from __future__ import annotations

import argparse
from collections import deque
from pathlib import Path

from stable_baselines3 import PPO
from stable_baselines3.common.callbacks import BaseCallback
from stable_baselines3.common.vec_env import DummyVecEnv, SubprocVecEnv

from export_weights import export_ppo_to_json
from slider_env import SliderEnv


class WinRateCallback(BaseCallback):
    def __init__(self, log_every: int = 5000, window: int = 100) -> None:
        super().__init__()
        self.log_every = log_every
        self._outcomes: deque[str] = deque(maxlen=window)
        self._last_log = 0

    def _on_step(self) -> bool:
        infos = self.locals.get("infos", [])
        dones = self.locals.get("dones", [])
        for done, info in zip(dones, infos):
            if done and isinstance(info, dict):
                self._outcomes.append(str(info.get("outcome", "none")))

        if self.num_timesteps - self._last_log >= self.log_every and self._outcomes:
            self._last_log = self.num_timesteps
            n = len(self._outcomes)
            wins = sum(1 for o in self._outcomes if o == "win")
            losses = sum(1 for o in self._outcomes if o == "lose")
            timeouts = sum(1 for o in self._outcomes if o == "timeout")
            print(
                f"[step {self.num_timesteps:>7d}] recent {n} eps: "
                f"win={wins/n*100:5.1f}% lose={losses/n*100:5.1f}% timeout={timeouts/n*100:5.1f}%",
                flush=True,
            )
        return True


def make_env_fn(opponent: str, difficulty: str, step_frames: int, max_steps: int, powerups: bool):
    def _init() -> SliderEnv:
        return SliderEnv(
            opponent=opponent,
            difficulty=difficulty,
            step_frames=step_frames,
            max_steps=max_steps,
            powerups=powerups,
        )

    return _init


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--opponent", default="circle", choices=["circle", "rule"])
    parser.add_argument("--difficulty", default="normal")
    parser.add_argument("--timesteps", type=int, default=40000)
    parser.add_argument("--n-envs", type=int, default=4)
    parser.add_argument("--step-frames", type=int, default=3)
    parser.add_argument("--max-steps", type=int, default=300)
    parser.add_argument("--load", default="", help="Optional PPO .zip checkpoint to resume")
    parser.add_argument("--save", default="rl/checkpoints/ppo_slider")
    parser.add_argument("--export", default="scene/ai/weights/ppo_policy.json")
    parser.add_argument("--powerups", action="store_true")
    parser.add_argument("--device", default="cpu", help="cpu or cuda (cpu is often faster for 64x64 MLP)")
    args = parser.parse_args()

    env_fns = [
        make_env_fn(args.opponent, args.difficulty, args.step_frames, args.max_steps, args.powerups)
        for _ in range(args.n_envs)
    ]
    vec_env = SubprocVecEnv(env_fns) if args.n_envs > 1 else DummyVecEnv(env_fns)

    try:
        if args.load:
            print(f"[train] Resuming from {args.load} against {args.opponent}({args.difficulty})")
            model = PPO.load(args.load, env=vec_env, device=args.device)
        else:
            print(f"[train] New PPO (64x64) against {args.opponent}({args.difficulty}) x{args.n_envs} envs")
            model = PPO(
                "MlpPolicy",
                vec_env,
                learning_rate=3e-4,
                n_steps=512,
                batch_size=128,
                n_epochs=10,
                gamma=0.99,
                gae_lambda=0.95,
                ent_coef=0.01,
                policy_kwargs={"net_arch": [64, 64]},
                device=args.device,
                verbose=0,
            )

        model.learn(total_timesteps=args.timesteps, callback=WinRateCallback(log_every=4000))

        save_path = Path(args.save)
        save_path.parent.mkdir(parents=True, exist_ok=True)
        model.save(str(save_path))
        print(f"[train] Saved checkpoint to {save_path}.zip")

        if args.export:
            export_ppo_to_json(model, Path(args.export), use_powerups=args.powerups)
    finally:
        vec_env.close()


if __name__ == "__main__":
    main()
