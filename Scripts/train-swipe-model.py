#!/usr/bin/env python3
"""Build the on-device QWERTY gesture model. See Keyboard/Words.md for inputs."""

import argparse
import hashlib
import json
import re
from pathlib import Path

import numpy as np
import torch
from torch import nn
from torch.nn.utils.fusion import fuse_conv_bn_eval


TRAIN_SHA256 = "6e12f113459857e08f235ad7007af5519e6b3f01e0fdaaff39b988827e588365"
STEPS = 48
BATCH = 512
EPOCHS = 10
MAX_KEYS = 24
KEYS = {
    letter: (column + 0.5 + (10 - len(row)) / 2, i + 0.5)
    for i, row in enumerate(("qwertyuiop", "asdfghjkl", "zxcvbnm"))
    for column, letter in enumerate(row)
}
CENTERS = torch.tensor([KEYS[c] for c in sorted(KEYS)])


def path_keys(word):
    """Consecutive repeated letters and apostrophes need no extra motion."""
    return re.sub(r"(.)\1+", r"\1", word.lower().replace("'", ""))


def recordings(path):
    # Use only the published training split. Ignore the supplied similarity
    # score, prompt context and session metadata.
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for line in source:
            digest.update(line)
            row = json.loads(line)
            word = row["word"].lower().strip("!?.,:;\"()'")
            if not re.fullmatch("[a-z']+", word) or len(row["data"]) < 2:
                continue
            yield path_keys(word), [(p["x"] * 10, p["y"] * 3) for p in row["data"]]
    if digest.hexdigest() != TRAIN_SHA256:
        raise ValueError("Expected the pinned FUTO train.jsonl")


def synthetic():
    """Exercise the entire bundled vocabulary, including infrequent words."""
    rng = np.random.default_rng(191)
    vocabulary = Path(__file__).resolve().parents[1] / "Keyboard/English.txt"
    for entry in vocabulary.read_text(encoding="utf-8").splitlines():
        word = path_keys(entry)
        if not 2 <= len(word) <= MAX_KEYS:
            continue
        centers = np.array([KEYS[c] for c in word])
        for _ in range(4):
            gap = rng.choice([0.0, 0.0, 0.0, 1.5, 3.0, 5.0])
            path = centers.copy()
            right = (path[:, 0] > 5) | ((path[:, 0] == 5) & (rng.random() < 0.5))
            path[right, 0] += gap
            path += rng.normal(size=path.shape) * rng.uniform(0.07, 0.3)

            # Cut corners, sometimes hook away at lift, then collapse the
            # physical gap exactly as the decoder does for a real stroke.
            delta = (path[2:] + path[:-2]) / 2 - path[1:-1]
            norm = np.linalg.norm(delta, axis=1, keepdims=True)
            path[1:-1] += delta * np.minimum(rng.uniform(0.1, 0.35), rng.uniform(0, 0.65) / np.maximum(0.01, norm))
            if rng.random() < 0.2:
                path = np.vstack((path, path[-1] + rng.normal(size=2) * 0.35))
            if gap:
                segments = [np.linspace(a, b, 7, endpoint=False) for a, b in zip(path, path[1:])]
                path = np.concatenate(segments + [path[-1:]])
                path[:, 0] -= np.clip(path[:, 0] - 5, 0, gap)
            yield word, path


def samples(examples, measured):
    paths, targets = [], []
    for word, points in examples:
        if not 2 <= len(word) <= MAX_KEYS:
            continue
        xy = np.asarray(points)
        delta = np.diff(xy, axis=0)
        arc = np.hypot(delta[:, 0], delta[:, 1]).cumsum()
        if arc[-1] < 0.3:
            continue
        arc = np.insert(arc, 0, 0)
        positions = np.linspace(0, arc[-1], STEPS)
        indices = np.arange(STEPS)
        if measured:
            indices = np.interp(positions, arc, np.arange(len(xy))) * (STEPS - 1) / (len(xy) - 1)
        x = np.interp(positions, arc, xy[:, 0])
        y = np.interp(positions, arc, xy[:, 1])
        paths.append(np.stack([x, y, indices], -1).astype(np.float32))
        targets.append([ord(c) - 96 for c in word] + [0] * (MAX_KEYS - len(word)))
    return torch.from_numpy(np.array(paths)), torch.tensor(targets, dtype=torch.long)


def features(batch):
    # Match SwipeModel.predict. Add a small stroke-wide offset and mask
    # sampling density sometimes so sparse/coalesced touches still work.
    p = batch[:, :, :2] + torch.randn(len(batch), 1, 2) * 0.065
    dx = p[:, :, 0:1] - CENTERS[:, 0]
    dy = p[:, :, 1:2] - CENTERS[:, 1]
    proximity = torch.relu(1 - 0.65 * (dx * dx + dy * dy))
    d = p[:, 1:] - p[:, :-1]
    delta = torch.cat([d[:, 0:1], d], 1)
    density = torch.diff(batch[:, :, 2:3], dim=1).clamp(0.15, 6).log()
    density *= (torch.rand(len(batch), 1, 1) > 0.35).float()
    density = torch.cat([density[:, 0:1], density], 1)
    step = torch.linalg.norm(delta, dim=2, keepdim=True).mean(1, keepdim=True).expand(-1, STEPS, -1)
    position = (p - torch.tensor([5.0, 1.5])) * torch.tensor([0.2, 0.66])
    return torch.cat([proximity, position, delta * 3, density, step * 3], 2)


def train(paths, targets, device):
    torch.manual_seed(37)
    layers = []
    for i in range(8):
        layers.extend([
            nn.Conv1d(64 if i else 32, 64, 3, padding=1, bias=False),
            nn.BatchNorm1d(64),
            nn.ReLU(),
        ])
    layers.append(nn.Conv1d(64, 27, 1))
    model = nn.Sequential(*layers).to(device)
    with torch.no_grad():
        model[-1].bias[0] = 1  # CTC blank
    optimizer = torch.optim.AdamW(model.parameters(), lr=0.003)
    batches = len(paths) // BATCH
    schedule = torch.optim.lr_scheduler.OneCycleLR(
        optimizer, max_lr=0.003, epochs=EPOCHS, steps_per_epoch=batches, pct_start=0.08
    )
    lengths = (targets > 0).sum(dim=1)
    for epoch in range(EPOCHS):
        total = 0.0
        for indices in torch.randperm(len(paths))[:batches * BATCH].split(BATCH):
            x = features(paths[indices]).transpose(1, 2).contiguous()
            logits = model(x.to(device)).cpu().transpose(1, 2)
            loss = nn.functional.ctc_loss(logits.log_softmax(2).transpose(0, 1), targets[indices],
                                          torch.full((BATCH,), STEPS), lengths[indices])
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            optimizer.step()
            schedule.step()
            total += loss.item()
        print(f"Epoch {epoch + 1} loss {total / batches:.4f}", flush=True)
    return model.eval()


def export(model, path):
    # Fold batch normalization into each convolution. Store the kernels as
    # [time, input, output] for a single row-major multiply per layer.
    with path.open("wb") as output:
        output.write(b"MKS1")
        for i in range(0, len(model), 3):
            conv = model[i] if i == len(model) - 1 else fuse_conv_bn_eval(model[i], model[i + 1])
            conv.weight.detach().cpu().permute(2, 1, 0).numpy().astype("<f").tofile(output)
            conv.bias.detach().cpu().numpy().astype("<f").tofile(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("training", type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--device", choices=("cpu", "mps"), default="cpu")
    args = parser.parse_args()
    torch.set_num_threads(6)
    paths, targets = samples(recordings(args.training), measured=True)
    extra, labels = samples(synthetic(), measured=False)
    print(f"{len(paths)} recorded and {len(extra)} synthetic strokes", flush=True)
    model = train(torch.cat([paths, extra]), torch.cat([targets, labels]), args.device)
    export(model, args.output)


if __name__ == "__main__":
    main()
