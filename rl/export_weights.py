"""Export a Stable-Baselines3 PPO MlpPolicy to pure JSON for GDScript RlBrain."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

import numpy as np
import torch
import torch.nn as nn
from stable_baselines3 import PPO


def _activation_name(module: nn.Module) -> str:
    if isinstance(module, nn.Tanh):
        return "tanh"
    if isinstance(module, nn.ReLU):
        return "relu"
    raise ValueError(f"Unsupported activation for GDScript RlBrain: {type(module).__name__}")


def export_ppo_to_json(model: PPO, out_path: Path, use_powerups: bool = False) -> Path:
    policy = model.policy
    layers_data: list[dict[str, Any]] = []

    policy_net = list(policy.mlp_extractor.policy_net)
    i = 0
    while i < len(policy_net):
        mod = policy_net[i]
        if isinstance(mod, nn.Linear):
            act_name = "none"
            if i + 1 < len(policy_net) and not isinstance(policy_net[i + 1], nn.Linear):
                act_name = _activation_name(policy_net[i + 1])
                i += 1
            layers_data.append(
                {
                    "w": np.round(mod.weight.detach().cpu().numpy(), 6).tolist(),
                    "b": np.round(mod.bias.detach().cpu().numpy(), 6).tolist(),
                    "activation": act_name,
                }
            )
        i += 1

    action_net = policy.action_net
    assert isinstance(action_net, nn.Linear)
    layers_data.append(
        {
            "w": np.round(action_net.weight.detach().cpu().numpy(), 6).tolist(),
            "b": np.round(action_net.bias.detach().cpu().numpy(), 6).tolist(),
            "activation": "none",
        }
    )

    obs_dim = int(model.observation_space.shape[0])  # type: ignore[index]
    action_dim = int(model.action_space.n)  # type: ignore[attr-defined]
    payload = {
        "format": "slider_mlp_v1",
        "obs_dim": obs_dim,
        "action_dim": action_dim,
        "use_powerups": use_powerups,
        "layers": layers_data,
    }

    # Quick numerical verification against PyTorch raw action_net logits
    test_obs = np.linspace(-0.5, 0.5, obs_dim, dtype=np.float32)
    with torch.no_grad():
        obs_t = torch.as_tensor(test_obs, device=policy.device).unsqueeze(0)
        features = policy.extract_features(obs_t, policy.pi_features_extractor)
        latent_pi = policy.mlp_extractor.forward_actor(features)
        torch_logits = policy.action_net(latent_pi).squeeze(0).cpu().numpy()

    x = test_obs.astype(np.float64)
    for layer in layers_data:
        w = np.asarray(layer["w"], dtype=np.float64)
        b = np.asarray(layer["b"], dtype=np.float64)
        x = w @ x + b
        if layer["activation"] == "tanh":
            x = np.tanh(x)
        elif layer["activation"] == "relu":
            x = np.maximum(x, 0.0)

    max_err = float(np.max(np.abs(torch_logits - x)))
    if max_err > 1e-3:
        raise RuntimeError(f"Exported JSON logits mismatch PyTorch (max_err={max_err:.6f})")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(payload, separators=(",", ":")), encoding="utf-8")
    size_kb = out_path.stat().st_size / 1024.0
    print(f"[export] Saved {out_path} ({size_kb:.1f} KB, max_err={max_err:.2e})")
    return out_path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True, help="Path to SB3 PPO .zip checkpoint")
    parser.add_argument(
        "--out",
        default="scene/ai/weights/ppo_policy.json",
        help="Destination JSON weights path",
    )
    parser.add_argument("--powerups", action="store_true")
    args = parser.parse_args()
    model = PPO.load(args.model, device="cpu")
    export_ppo_to_json(model, Path(args.out), use_powerups=args.powerups)


if __name__ == "__main__":
    main()
