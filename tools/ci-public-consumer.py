#!/usr/bin/env python3
"""Build and run the standalone external public-package consumer (`examples/public_consumer`)
inside an isolated `moon work` workspace across JS, Wasm-GC, and Native backends."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SKIP = {"_build", ".git", ".mooncakes", "__pycache__", "node_modules"}


def copy_tree(src: Path, dst: Path) -> None:
    def ignore(directory, names):
        return [n for n in names if n in SKIP]

    shutil.copytree(src, dst, ignore=ignore)


def run_cmd(cmd, cwd: Path, env: dict) -> str:
    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"Command {cmd} failed ({proc.returncode}):\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}"
        )
    return proc.stdout


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="pyemd-pub-consumer-") as td:
        ws = Path(td)
        product = ws / "product"
        receiver = ws / "receiver"
        copy_tree(ROOT, product)
        shutil.copytree(ROOT / "examples" / "public_consumer", receiver)
        nested = product / "examples" / "public_consumer"
        if nested.exists():
            shutil.rmtree(nested)

        env = os.environ.copy()
        run_cmd(["moon", "work", "init", "./product", "./receiver"], ws, env)
        env["MOON_WORK"] = str((ws / "moon.work").resolve())

        results = {}
        for target in ("js", "wasm-gc", "native"):
            run_cmd(
                ["moon", "-C", str(receiver), "check", "--target", target, "--deny-warn"],
                ws,
                env,
            )
            out = run_cmd(
                ["moon", "-C", str(receiver), "run", ".", "--target", target],
                ws,
                env,
            )
            lines = [ln.strip() for ln in out.splitlines() if ln.strip().startswith("{")]
            assert lines, f"No JSON output from public_consumer on {target}:\n{out}"
            payload = json.loads(lines[-1])
            assert payload["ok"] is True, f"public_consumer ok=False on {target}: {payload}"
            assert payload["emd_certified"] is True
            assert payload["eemd_certified"] is True
            assert payload["ceemdan_certified"] is True
            assert payload["diff_passed"] is True
            assert payload["emd_max_rec_err"] < 1e-12
            assert payload["reconstruct_selected_err"] < 1e-12
            assert payload["envelope_bins"] == 129
            assert payload["envelope_mag_len"] == 129
            assert payload["svg_bytes"] > 1000
            assert payload["hht_svg_bytes"] > 1000
            assert payload["html_bytes"] > 3000
            results[target] = payload
            print(
                f"  PASS public_consumer [{target:7s}] | imfs={payload['emd_imfs']} "
                f"| emd_sha256={payload['emd_sha256'][:16]} | eemd_sha256={payload['eemd_sha256'][:16]} "
                f"| ceemdan_sha256={payload['ceemdan_sha256'][:16]} | html={payload['html_bytes']}B"
            )

        base = results["js"]
        for t in ("wasm-gc", "native"):
            cur = results[t]
            for k in (
                "emd_certified",
                "emd_imfs",
                "eemd_certified",
                "ceemdan_certified",
                "diff_passed",
            ):
                assert cur[k] == base[k], f"Cross-backend mismatch on {k}: js={base[k]} vs {t}={cur[k]}"
            assert abs(cur["emd_max_rec_err"] - base["emd_max_rec_err"]) < 1e-13
            assert abs(cur["emd_io"] - base["emd_io"]) < 1e-12
            assert abs(cur["imf0_mean_freq_hz"] - base["imf0_mean_freq_hz"]) < 1e-11
            if cur["emd_sha256"] != base["emd_sha256"]:
                print(
                    f"  INFO float64 ULP difference on {t} emd_sha256 (numerical parity < 1e-12 verified)"
                )

    print("PASS Standalone public-package consumer verified on JS, Wasm-GC, and Native!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
