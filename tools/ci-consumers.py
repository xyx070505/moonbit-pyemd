#!/usr/bin/env python3
"""Production CLI subprocess contract & boundary test suite for tools/pyemd.cjs (27 checks)."""

from __future__ import annotations

import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "tools" / "pyemd.cjs"
EX = ROOT / "examples"


def run_cli(args, cwd: Path = ROOT, stdin_bytes: bytes | None = None):
    proc = subprocess.run(
        ["node", str(CLI), *args],
        cwd=str(cwd),
        input=stdin_bytes,
        capture_output=True,
    )
    return (
        proc.returncode,
        proc.stdout.decode("utf-8", errors="replace"),
        proc.stderr.decode("utf-8", errors="replace"),
    )


def main() -> int:
    checks = 0

    # 1. --help exits 0 documenting schema, --stdin, --exclusive, exit codes
    rc, out, _ = run_cli(["--help"])
    assert rc == 0 and "moonbit.pyemd.v1" in out and "--stdin" in out and "--exclusive" in out
    checks += 1

    # 2. signals lists all 8 built-in signals
    rc, out, _ = run_cli(["signals"])
    assert rc == 0
    sig_payload = json.loads(out)
    assert sig_payload["ok"] is True and sig_payload["schema"] == "moonbit.pyemd.v1"
    assert len(sig_payload["signals"]) == 8 and "chirp_combo" in sig_payload["signals"]
    checks += 1

    with tempfile.TemporaryDirectory(prefix="pyemd-cli-") as td:
        tdp = Path(td)

        # 3. emd on CSV file with --out + --exclusive atomic write
        snap1 = tdp / "chirp_emd.json"
        rc, out, _ = run_cli(["emd", str(EX / "chirp_combo.csv"), "--out", str(snap1), "--exclusive"])
        assert rc == 0 and snap1.is_file()
        j_emd = json.loads(out)
        assert j_emd["ok"] is True and j_emd["schema"] == "moonbit.pyemd.v1"
        assert j_emd["audit"]["certified"] is True
        assert j_emd["audit"]["max_abs_reconstruction_error"] < 1e-12
        assert len(j_emd["result"]["imfs"]) >= 2
        checks += 1

        # 4. --exclusive refuses overwrite on existing file (exit 2)
        rc2, _, err2 = run_cli(["emd", str(EX / "chirp_combo.csv"), "--out", str(snap1), "--exclusive"])
        assert rc2 == 2 and "exclusive publish" in err2
        checks += 1

        # 5. emd with --rilling stopping criterion and akima spline
        rc, out, _ = run_cli(["emd", "--signal", "two_tone", "--samples", "256", "--rilling", "--spline", "akima"])
        assert rc == 0
        j_ril = json.loads(out)
        assert j_ril["ok"] is True and j_ril["audit"]["max_abs_reconstruction_error"] < 1e-12
        checks += 1

        # 6. eemd deterministic with fixed seed (2 runs yield identical SHA-256)
        rc, out_e1, _ = run_cli(
            ["eemd", "--signal", "mode_mixing", "--samples", "256", "--trials", "8", "--seed", "424242", "--max-imf", "3"]
        )
        rc2, out_e2, _ = run_cli(
            ["eemd", "--signal", "mode_mixing", "--samples", "256", "--trials", "8", "--seed", "424242", "--max-imf", "3"]
        )
        assert rc == 0 and rc2 == 0
        je1, je2 = json.loads(out_e1), json.loads(out_e2)
        assert je1["audit"]["digest_sha256_hex"] == je2["audit"]["digest_sha256_hex"]
        assert je1["audit"]["max_abs_reconstruction_error"] < 1e-12
        checks += 1

        # 7. ceemdan on ecg_wander.csv with exact reconstruction
        rc, out, _ = run_cli(
            ["ceemdan", str(EX / "ecg_wander.csv"), "--trials", "6", "--epsilon", "0.015", "--max-imf", "4"]
        )
        assert rc == 0
        j_ce = json.loads(out)
        assert j_ce["ok"] is True and j_ce["audit"]["max_abs_reconstruction_error"] < 1e-12
        checks += 1

        # 8. hht on chirp_combo.csv computes instantaneous frequency & marginal spectrum
        rc, out, _ = run_cli(["hht", str(EX / "chirp_combo.csv"), "--freq-bins", "32", "--time-bins", "24"])
        assert rc == 0
        j_hht = json.loads(out)
        assert j_hht["ok"] is True and len(j_hht["spectrum"]["freq_bins_hz"]) == 32
        assert len(j_hht["spectrum"]["time_freq_matrix"]) == 32
        assert len(j_hht["spectrum"]["time_freq_matrix"][0]) == 24
        checks += 1

        # 9. audit pass (exit 0) on two_tone_ms.csv (verifying ms unit parsing!)
        rc, out, _ = run_cli(["audit", str(EX / "two_tone_ms.csv")])
        assert rc == 0
        j_aud = json.loads(out)
        assert j_aud["ok"] is True and j_aud["audit"]["certified"] is True
        checks += 1

        # 10. audit fail (exit 3) when --max-io gate is stricter than signal IO
        rc, out, _ = run_cli(["audit", str(EX / "two_tone_ms.csv"), "--max-io", "0.000001"])
        assert rc == 3
        j_af = json.loads(out)
        assert j_af["ok"] is True and j_af["audit"]["certified"] is False
        assert len(j_af["audit"]["failures"]) >= 1
        checks += 1

        # 11. audit --snapshot passes on valid snapshot (exit 0)
        rc, out, _ = run_cli(["audit", "--snapshot", str(snap1)])
        assert rc == 0 and json.loads(out)["audit"]["certified"] is True
        checks += 1

        # 12. audit --snapshot fails (exit 3) when snapshot residue is tampered
        tampered_obj = json.loads(snap1.read_text(encoding="utf-8"))
        tampered_obj["result"]["residue"][0] += 0.05
        snap_bad = tdp / "tampered.json"
        snap_bad.write_text(json.dumps(tampered_obj), encoding="utf-8")
        rc, out, _ = run_cli(["audit", "--snapshot", str(snap_bad)])
        assert rc == 3 and json.loads(out)["audit"]["certified"] is False
        checks += 1

        # 13. diff passes (exit 0) on identical snapshots
        rc, out, _ = run_cli(["diff", str(snap1), str(snap1), "--tol", "1e-12"])
        assert rc == 0 and json.loads(out)["diff"]["passed"] is True
        checks += 1

        # 14. diff fails (exit 3) on tampered snapshot
        rc, out, _ = run_cli(["diff", str(snap1), str(snap_bad), "--tol", "1e-6"])
        assert rc == 3 and json.loads(out)["diff"]["passed"] is False
        checks += 1

        # 15. diff with --out + --exclusive writes exact diff JSON
        diff_file = tdp / "diff_ok.json"
        rc, out, _ = run_cli(["diff", str(snap1), str(snap1), "--out", str(diff_file), "--exclusive"])
        assert rc == 0 and json.loads(diff_file.read_text(encoding="utf-8")) == json.loads(out)
        checks += 1

        # 16. render-svg (--kind imf) to file with --exclusive
        svg_imf = tdp / "imfs.svg"
        rc, _, _ = run_cli(["render-svg", str(EX / "bearing_fault.csv"), "--kind", "imf", "--out", str(svg_imf), "--exclusive"])
        assert rc == 0
        svg_txt = svg_imf.read_text(encoding="utf-8")
        assert svg_txt.startswith("<svg ") and "AUDIT CERTIFIED" in svg_txt and "</svg>" in svg_txt
        checks += 1

        # 17. render-svg (--kind hht) to stdout
        rc, out, _ = run_cli(["render-svg", "--signal", "chirp_combo", "--samples", "256", "--kind", "hht"])
        assert rc == 0 and out.startswith("<svg ") and "Marginal h(f)" in out
        checks += 1

        # 18. render-html offline report to file with --exclusive
        html_out = tdp / "report.html"
        rc, _, _ = run_cli(["render-html", str(EX / "chirp_combo.csv"), "--out", str(html_out), "--exclusive"])
        assert rc == 0
        html_txt = html_out.read_text(encoding="utf-8")
        assert html_txt.startswith("<!DOCTYPE html>") and "CERTIFIED" in html_txt and "<svg " in html_txt
        assert "https://" not in html_txt
        checks += 1

        # 19. --stdin with UTF-8 BOM + CRLF CSV input
        csv_bytes = (EX / "two_tone_ms.csv").read_bytes().replace(b"\n", b"\r\n")
        bom_csv = b"\xef\xbb\xbf" + csv_bytes
        rc, out, _ = run_cli(["emd", "--stdin"], stdin_bytes=bom_csv)
        assert rc == 0 and json.loads(out)["audit"]["certified"] is True
        checks += 1

        # 20. '-' stdin alias with JSON time-series input
        json_ts = json.dumps({"label": "stdin_json", "time_unit": "ms", "time": [0, 10, 20, 30, 40, 50, 60, 70], "values": [1, -1, 1, -1, 1, -1, 1, -1]}).encode("utf-8")
        rc, out, _ = run_cli(["emd", "-"], stdin_bytes=json_ts)
        assert rc == 0 and json.loads(out)["label"] == "stdin_json"
        checks += 1

        # 21. Empty stdin rejected with exit 2
        rc, _, err = run_cli(["emd", "--stdin"], stdin_bytes=b"")
        assert rc == 2 and "Empty input" in err
        checks += 1

        # 22. Strict invalid UTF-8 bytes rejected with exit 2 (never silently replaced)
        rc, _, err = run_cli(["emd", "--stdin"], stdin_bytes=b"\xff\xfe\x80\x81")
        assert rc == 2 and "Invalid UTF-8" in err
        checks += 1

        # 23. Fail-closed unknown semantic directive (# UNIT: ms) rejected with exit 2 + line 1
        bad_dir = b"# UNIT: ms\n0,1\n1,-1\n2,1\n3,-1\n"
        rc, out, _ = run_cli(["emd", "--stdin"], stdin_bytes=bad_dir)
        assert rc == 2
        j_err = json.loads(out)
        assert j_err["ok"] is False and j_err["schema"] == "moonbit.pyemd.v1"
        checks += 1

        # 24. Unicode / Chinese + space directory path and cross-CWD invocation
        uni_dir = tdp / "信号 测试"
        uni_dir.mkdir()
        uni_csv = uni_dir / "扫频 信号.csv"
        uni_csv.write_bytes((EX / "two_tone_ms.csv").read_bytes())
        uni_out = uni_dir / "分解 结果.json"
        rc, out, _ = run_cli(["emd", "扫频 信号.csv", "--out", "分解 结果.json", "--exclusive"], cwd=uni_dir)
        assert rc == 0 and uni_out.is_file() and json.loads(out)["audit"]["certified"] is True
        checks += 1

        # 25. Unknown signal name rejected with exit 2
        rc, out, _ = run_cli(["emd", "--signal", "nonexistent_wave"])
        assert rc == 2 and json.loads(out)["ok"] is False
        checks += 1

        # 26. Unknown SVG kind rejected with exit 2
        rc, _, err = run_cli(["render-svg", "--signal", "two_tone", "--kind", "bogus"])
        assert rc == 2 and json.loads(err)["ok"] is False
        checks += 1

        # 27. Unknown command, unknown flag, and missing file exit 2
        rc1, _, _ = run_cli(["bogus_cmd"])
        rc2, _, _ = run_cli(["emd", "--bogus-flag", str(EX / "two_tone_ms.csv")])
        rc3, _, _ = run_cli(["emd", str(tdp / "does_not_exist.csv")])
        assert rc1 == 2 and rc2 == 2 and rc3 == 2
        checks += 1

    print(f"PASS All {checks} CLI consumer contract & boundary checks passed!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
