#!/usr/bin/env node
"use strict";

const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const { TextDecoder } = require("node:util");

const UTF8_FATAL_DECODER = new TextDecoder("utf-8", { fatal: true });
const UTF16LE_FATAL_DECODER = new TextDecoder("utf-16le", { fatal: true });
const UTF16BE_FATAL_DECODER = new TextDecoder("utf-16be", { fatal: true });

const HELP_TEXT = `moonbit-pyemd CLI (Clean-Room Pure MoonBit PyEMD: EMD, EEMD, CEEMDAN & Hilbert-Huang Transform)

Usage:
  node tools/pyemd.cjs --help
  node tools/pyemd.cjs signals
  node tools/pyemd.cjs emd [--stdin | <input.csv|json|->] [--signal <name>] [options]
  node tools/pyemd.cjs eemd [--stdin | <input.csv|json|->] [--signal <name>] [options]
  node tools/pyemd.cjs ceemdan [--stdin | <input.csv|json|->] [--signal <name>] [options]
  node tools/pyemd.cjs hht [--method emd|eemd|ceemdan] [--stdin | <input.csv|json|->] [--signal <name>] [options]
  node tools/pyemd.cjs audit [--method emd|eemd|ceemdan] [--snapshot] [--stdin | <input>] [--signal <name>] [options]
  node tools/pyemd.cjs diff [--tol <float>] [--out <file> [--exclusive]] <baseline.json> <candidate.json>
  node tools/pyemd.cjs render-svg [--kind imf|hht] [--method emd|eemd|ceemdan] [--stdin | <input>] [--signal <name>] [options]
  node tools/pyemd.cjs render-html [--method emd|eemd|ceemdan] [--stdin | <input>] [--signal <name>] [options]

Options:
  --stdin               Read CSV/TSV/JSON input from standard input (equivalent to '-')
  --signal <name>       Use built-in synthetic signal (two_tone, chirp_combo, ecg_wander,
                        bearing_fault, mode_mixing, pure_cosine, monotonic_trend, seismic_packet)
  --sample-rate <hz>    Sample rate in Hz for --signal or 1-column CSV (default: 256)
  --samples <n>         Sample count for --signal (default: 512)
  --method <m>          Decomposition algorithm for hht/audit/render: emd|eemd|ceemdan (default: emd)
  --spline <k>          Envelope spline: not_a_knot|natural|akima|linear (default: not_a_knot)
  --boundary <b>        Extrema boundary: mirror|symmetric|clamped (default: mirror)
  --extrema <e>         Extrema detection: simple|parabol (default: simple)
  --max-imf <n>         Max number of IMFs (-1 for unlimited, default: -1)
  --rilling             Use Rilling (theta1=0.05, theta2=0.5, alpha=0.05) stopping criterion
  --s-number <n>        Use Huang S-number consecutive proto-IMF stopping criterion (default: 0)
  --fixe <n>            Fixed number of sifting iterations per IMF (default: 0)
  --trials <n>          Ensemble trials for eemd/ceemdan (default: 20)
  --noise-width <f>     Gaussian noise width for eemd (default: 0.05)
  --epsilon <f>         Adaptive noise epsilon for ceemdan (default: 0.005)
  --seed <uint64>       Deterministic SplitMix64 seed (default: 11400714819323198485)
  --freq-bins <n>       Frequency bins for HHT matrix & SVG (default: 64)
  --time-bins <n>       Time bins for HHT matrix & SVG (default: 64)
  --max-freq <hz>       Max frequency for HHT spectrum (0 = Nyquist, default: 0)
  --max-rec-err <f>     Audit gate max reconstruction error (default: 1e-11)
  --max-io <f>          Audit gate max Index of Orthogonality (default: 0.35)
  --allow-non-monotonic Disable residue monotonicity gate in audit
  --snapshot            Treat audit input as an existing DecomposeResult JSON snapshot
  --tol <f>             Diff gate absolute tolerance (default: 1e-9)
  --kind <imf|hht>      SVG chart type for render-svg (default: imf)
  --title <text>        Custom chart/report title
  --out <file>          Write output to <file>
  --exclusive           Atomic publish via sibling temp file + fsync + hard-link; fail if target exists

JSON Schema:
  All JSON responses include "schema": "moonbit.pyemd.v1".

Exit codes:
  0  Success / valid / audit certified / diff passed
  2  Usage, strict UTF-8 / file I/O, exclusive write collision, or fail-closed parse/config error
  3  Audit certification failed or diff regression gate failed
`;

function loadCore() {
  const root = path.resolve(__dirname, "..");
  const candidates = [
    path.join(root, "_build", "js", "release", "build", "js", "js.js"),
    path.join(root, "_build", "js", "debug", "build", "js", "js.js"),
  ];
  for (const p of candidates) {
    if (fs.existsSync(p)) {
      return require(p);
    }
  }
  console.error(
    "Compiled MoonBit JS bundle not found. Run: moon build --target js --release"
  );
  process.exit(2);
}

function decodeStrictText(buf, sourceLabel) {
  if (buf.length === 0) {
    console.error(`Empty input from ${sourceLabel}`);
    process.exit(2);
  }
  // Support Windows UTF-16 LE/BE BOM strictly (reject odd lengths & lone surrogates)
  if (buf.length >= 2 && buf[0] === 0xff && buf[1] === 0xfe) {
    const body = buf.subarray(2);
    if (body.length % 2 !== 0) {
      console.error(`Invalid UTF-16LE byte length in ${sourceLabel}: odd byte count after BOM`);
      process.exit(2);
    }
    try {
      const text = UTF16LE_FATAL_DECODER.decode(body);
      if (text.includes("\uFFFD")) {
        console.error(`Invalid UTF-16LE replacement character in ${sourceLabel}`);
        process.exit(2);
      }
      return text;
    } catch (err) {
      console.error(`Invalid UTF-16LE byte sequence in ${sourceLabel}: ${err.message}`);
      process.exit(2);
    }
  }
  if (buf.length >= 2 && buf[0] === 0xfe && buf[1] === 0xff) {
    const body = buf.subarray(2);
    if (body.length % 2 !== 0) {
      console.error(`Invalid UTF-16BE byte length in ${sourceLabel}: odd byte count after BOM`);
      process.exit(2);
    }
    try {
      const text = UTF16BE_FATAL_DECODER.decode(body);
      if (text.includes("\uFFFD")) {
        console.error(`Invalid UTF-16BE replacement character in ${sourceLabel}`);
        process.exit(2);
      }
      return text;
    } catch (err) {
      console.error(`Invalid UTF-16BE byte sequence in ${sourceLabel}: ${err.message}`);
      process.exit(2);
    }
  }
  try {
    return UTF8_FATAL_DECODER.decode(buf);
  } catch (err) {
    console.error(`Invalid UTF-8 byte sequence in ${sourceLabel}: ${err.message}`);
    process.exit(2);
  }
}

function readTextInput(argPath) {
  let raw;
  const isStdin = argPath === "-" || argPath === "--stdin";
  if (isStdin) {
    try {
      raw = fs.readFileSync(0);
    } catch (err) {
      console.error(`Failed to read stdin: ${err.message}`);
      process.exit(2);
    }
    return decodeStrictText(raw, "stdin");
  }
  try {
    raw = fs.readFileSync(argPath);
  } catch (err) {
    console.error(`Failed to read file '${argPath}': ${err.message}`);
    process.exit(2);
  }
  return decodeStrictText(raw, `'${argPath}'`);
}

function writeFileOutput(destPath, content, exclusive) {
  const resolved = path.resolve(destPath);
  const parent = path.dirname(resolved);
  const buf = Buffer.isBuffer(content) ? content : Buffer.from(content, "utf8");
  if (!exclusive) {
    try {
      fs.writeFileSync(resolved, buf);
      return;
    } catch (err) {
      console.error(`Failed to write '${destPath}': ${err.message}`);
      process.exit(2);
    }
  }
  const tmpName = `.pyemd-tmp-${process.pid}-${crypto.randomBytes(6).toString("hex")}`;
  const tmpPath = path.join(parent, tmpName);
  let fd = null;
  let linked = false;
  try {
    fd = fs.openSync(tmpPath, "wx", 0o644);
    fs.writeFileSync(fd, buf);
    fs.fsyncSync(fd);
    fs.closeSync(fd);
    fd = null;
    fs.linkSync(tmpPath, resolved);
    linked = true;
  } catch (err) {
    if (fd !== null) {
      try {
        fs.closeSync(fd);
      } catch (_) {}
    }
    try {
      if (fs.existsSync(tmpPath)) {
        fs.unlinkSync(tmpPath);
      }
    } catch (_) {}
    console.error(`Failed exclusive publish to '${destPath}': ${err.message}`);
    process.exit(2);
  }
  try {
    fs.unlinkSync(tmpPath);
  } catch (err) {
    console.error(
      `Published '${destPath}' but failed cleaning temp '${tmpPath}': ${err.message}`
    );
    process.exit(2);
  }
  if (!linked) {
    process.exit(2);
  }
}

function writeStdoutAndExit(text, exitCode) {
  process.stdout.on("error", (err) => {
    console.error(`stdout: ${err.message}`);
    process.exit(2);
  });
  process.stdout.write(text, () => {
    process.exit(exitCode);
  });
}

function parseIntOpt(name, raw) {
  if (!/^-?\d+$/.test(raw)) {
    console.error(`${name} must be an integer, got '${raw}'`);
    process.exit(2);
  }
  const n = Number(raw);
  if (!Number.isSafeInteger(n)) {
    console.error(`${name} out of safe integer range: '${raw}'`);
    process.exit(2);
  }
  return n;
}

function parseFloatOpt(name, raw) {
  const n = Number(raw);
  if (!Number.isFinite(n)) {
    console.error(`${name} must be a finite number, got '${raw}'`);
    process.exit(2);
  }
  return n;
}

function parseFlags(args) {
  const opts = {
    stdin: false,
    exclusive: false,
    outPath: null,
    signalName: null,
    sampleRate: 256.0,
    samples: 512,
    method: "emd",
    spline: "not_a_knot",
    boundary: "mirror",
    extrema: "simple",
    maxImf: -1,
    rilling: false,
    sNumber: 0,
    fixe: 0,
    trials: 20,
    noiseWidth: 0.05,
    epsilon: 0.005,
    seed: "11400714819323198485",
    freqBins: 64,
    timeBins: 64,
    maxFreq: 0.0,
    maxRecErr: 1e-11,
    maxIo: 0.35,
    requireMonotonic: true,
    snapshot: false,
    tol: 1e-9,
    kind: "imf",
    title: null,
    positional: [],
  };

  const needVal = (tok, i) => {
    if (i + 1 >= args.length) {
      console.error(`${tok} requires a value`);
      process.exit(2);
    }
    return args[i + 1];
  };

  for (let i = 0; i < args.length; i++) {
    const tok = args[i];
    if (tok === "--stdin") {
      opts.stdin = true;
    } else if (tok === "--exclusive") {
      opts.exclusive = true;
    } else if (tok === "--rilling") {
      opts.rilling = true;
    } else if (tok === "--allow-non-monotonic") {
      opts.requireMonotonic = false;
    } else if (tok === "--snapshot") {
      opts.snapshot = true;
    } else if (tok === "--out") {
      opts.outPath = needVal(tok, i++);
    } else if (tok === "--signal") {
      opts.signalName = needVal(tok, i++);
    } else if (tok === "--sample-rate") {
      opts.sampleRate = parseFloatOpt(tok, needVal(tok, i++));
    } else if (tok === "--samples") {
      opts.samples = parseIntOpt(tok, needVal(tok, i++));
    } else if (tok === "--method") {
      opts.method = needVal(tok, i++);
    } else if (tok === "--spline") {
      opts.spline = needVal(tok, i++);
    } else if (tok === "--boundary") {
      opts.boundary = needVal(tok, i++);
    } else if (tok === "--extrema") {
      opts.extrema = needVal(tok, i++);
    } else if (tok === "--max-imf") {
      opts.maxImf = parseIntOpt(tok, needVal(tok, i++));
    } else if (tok === "--s-number") {
      opts.sNumber = parseIntOpt(tok, needVal(tok, i++));
    } else if (tok === "--fixe") {
      opts.fixe = parseIntOpt(tok, needVal(tok, i++));
    } else if (tok === "--trials") {
      opts.trials = parseIntOpt(tok, needVal(tok, i++));
    } else if (tok === "--noise-width") {
      opts.noiseWidth = parseFloatOpt(tok, needVal(tok, i++));
    } else if (tok === "--epsilon") {
      opts.epsilon = parseFloatOpt(tok, needVal(tok, i++));
    } else if (tok === "--seed") {
      opts.seed = needVal(tok, i++);
    } else if (tok === "--freq-bins") {
      opts.freqBins = parseIntOpt(tok, needVal(tok, i++));
    } else if (tok === "--time-bins") {
      opts.timeBins = parseIntOpt(tok, needVal(tok, i++));
    } else if (tok === "--max-freq") {
      opts.maxFreq = parseFloatOpt(tok, needVal(tok, i++));
    } else if (tok === "--max-rec-err") {
      opts.maxRecErr = parseFloatOpt(tok, needVal(tok, i++));
    } else if (tok === "--max-io") {
      opts.maxIo = parseFloatOpt(tok, needVal(tok, i++));
    } else if (tok === "--tol") {
      opts.tol = parseFloatOpt(tok, needVal(tok, i++));
    } else if (tok === "--kind") {
      opts.kind = needVal(tok, i++);
    } else if (tok === "--title") {
      opts.title = needVal(tok, i++);
    } else if (tok.startsWith("--")) {
      console.error(`Unknown option '${tok}'. Use --help.`);
      process.exit(2);
    } else {
      opts.positional.push(tok);
    }
  }
  return opts;
}

function resolveSingleInput(opts, cmdName) {
  if (opts.signalName !== null) {
    return { isSignal: true, text: null, sourceName: opts.signalName };
  }
  if (opts.stdin) {
    return { isSignal: false, text: readTextInput("-"), sourceName: "stdin" };
  }
  if (opts.positional.length < 1) {
    console.error(`Usage: ${cmdName} [--stdin | <input> | --signal <name>]`);
    process.exit(2);
  }
  const src = opts.positional[0];
  return {
    isSignal: false,
    text: readTextInput(src),
    sourceName: src === "-" ? "stdin" : path.basename(src),
  };
}

function main() {
  const argv = process.argv.slice(2);
  if (
    argv.length === 0 ||
    (argv.length === 1 && (argv[0] === "--help" || argv[0] === "-h"))
  ) {
    writeStdoutAndExit(HELP_TEXT, 0);
    return;
  }

  const cmd = argv[0];
  const opts = parseFlags(argv.slice(1));
  const core = loadCore();

  if (cmd === "signals") {
    const resStr = core.list_signals_json();
    if (opts.outPath) {
      writeFileOutput(opts.outPath, resStr + "\n", opts.exclusive);
    }
    writeStdoutAndExit(resStr + "\n", 0);
  } else if (cmd === "emd" || cmd === "eemd" || cmd === "ceemdan") {
    const inp = resolveSingleInput(opts, cmd);
    const resStr = inp.isSignal
      ? core.run_decompose_signal_json(
          cmd,
          opts.signalName,
          opts.sampleRate,
          opts.samples,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema
        )
      : core.run_decompose_csv_json(
          cmd,
          inp.text,
          opts.sampleRate,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema
        );
    const parsed = JSON.parse(resStr);
    if (!parsed.ok) {
      writeStdoutAndExit(resStr + "\n", 2);
      return;
    }
    if (opts.outPath) {
      writeFileOutput(opts.outPath, resStr + "\n", opts.exclusive);
    }
    writeStdoutAndExit(resStr + "\n", 0);
  } else if (cmd === "hht") {
    const inp = resolveSingleInput(opts, "hht");
    const resStr = inp.isSignal
      ? core.run_hht_signal_json(
          opts.method,
          opts.signalName,
          opts.sampleRate,
          opts.samples,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema,
          opts.freqBins,
          opts.timeBins,
          opts.maxFreq
        )
      : core.run_hht_csv_json(
          opts.method,
          inp.text,
          opts.sampleRate,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema,
          opts.freqBins,
          opts.timeBins,
          opts.maxFreq
        );
    const parsed = JSON.parse(resStr);
    if (!parsed.ok) {
      writeStdoutAndExit(resStr + "\n", 2);
      return;
    }
    if (opts.outPath) {
      writeFileOutput(opts.outPath, resStr + "\n", opts.exclusive);
    }
    writeStdoutAndExit(resStr + "\n", 0);
  } else if (cmd === "audit") {
    let resStr;
    if (opts.snapshot) {
      const src = opts.stdin ? "-" : opts.positional[0];
      if (!src) {
        console.error("Usage: audit --snapshot [--stdin | <snapshot.json>]");
        process.exit(2);
      }
      const snapText = readTextInput(src);
      resStr = core.audit_snapshot_json(
        snapText,
        opts.maxRecErr,
        opts.maxIo,
        opts.requireMonotonic
      );
    } else {
      const inp = resolveSingleInput(opts, "audit");
      const reqMono =
        opts.requireMonotonic &&
        opts.method === "emd" &&
        opts.maxImf < 0 &&
        opts.fixe === 0;
      resStr = inp.isSignal
        ? core.audit_signal_json(
            opts.method,
            opts.signalName,
            opts.sampleRate,
            opts.samples,
            opts.spline,
            opts.boundary,
            opts.maxImf,
            opts.trials,
            opts.noiseWidth,
            opts.epsilon,
            opts.seed,
            opts.rilling,
            opts.sNumber,
            opts.fixe,
            opts.extrema,
            opts.maxRecErr,
            opts.maxIo,
            reqMono
          )
        : core.audit_csv_json(
            opts.method,
            inp.text,
            opts.sampleRate,
            opts.spline,
            opts.boundary,
            opts.maxImf,
            opts.trials,
            opts.noiseWidth,
            opts.epsilon,
            opts.seed,
            opts.rilling,
            opts.sNumber,
            opts.fixe,
            opts.extrema,
            opts.maxRecErr,
            opts.maxIo,
            reqMono
          );
    }
    const parsed = JSON.parse(resStr);
    const code = !parsed.ok ? 2 : parsed.audit.certified ? 0 : 3;
    if (opts.outPath && parsed.ok) {
      writeFileOutput(opts.outPath, resStr + "\n", opts.exclusive);
    }
    writeStdoutAndExit(resStr + "\n", code);
  } else if (cmd === "diff") {
    if (opts.positional.length < 2) {
      console.error("Usage: diff [--tol <float>] <baseline.json> <candidate.json>");
      process.exit(2);
    }
    const baseText = readTextInput(opts.positional[0]);
    const candText = readTextInput(opts.positional[1]);
    const resStr = core.diff_snapshots_json(baseText, candText, opts.tol);
    const parsed = JSON.parse(resStr);
    const code = !parsed.ok ? 2 : parsed.diff.passed ? 0 : 3;
    if (opts.outPath && parsed.ok) {
      writeFileOutput(opts.outPath, resStr + "\n", opts.exclusive);
    }
    writeStdoutAndExit(resStr + "\n", code);
  } else if (cmd === "render-svg") {
    const inp = resolveSingleInput(opts, "render-svg");
    const title = opts.title || `MoonBit PyEMD — ${inp.sourceName}`;
    const out = inp.isSignal
      ? core.render_svg_signal(
          opts.method,
          opts.signalName,
          opts.sampleRate,
          opts.samples,
          opts.kind,
          title,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema,
          opts.freqBins,
          opts.timeBins,
          opts.maxFreq
        )
      : core.render_svg_csv(
          opts.method,
          inp.text,
          opts.sampleRate,
          opts.kind,
          title,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema,
          opts.freqBins,
          opts.timeBins,
          opts.maxFreq
        );
    if (!out.startsWith("<svg")) {
      process.stderr.write(out + "\n");
      process.exit(2);
    }
    if (opts.outPath) {
      writeFileOutput(opts.outPath, out, opts.exclusive);
      process.exit(0);
    } else {
      writeStdoutAndExit(out, 0);
    }
  } else if (cmd === "render-html") {
    const inp = resolveSingleInput(opts, "render-html");
    const title = opts.title || `MoonBit PyEMD Report — ${inp.sourceName}`;
    const out = inp.isSignal
      ? core.render_html_signal(
          opts.method,
          opts.signalName,
          opts.sampleRate,
          opts.samples,
          title,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema,
          opts.freqBins,
          opts.timeBins,
          opts.maxFreq
        )
      : core.render_html_csv(
          opts.method,
          inp.text,
          opts.sampleRate,
          title,
          opts.spline,
          opts.boundary,
          opts.maxImf,
          opts.trials,
          opts.noiseWidth,
          opts.epsilon,
          opts.seed,
          opts.rilling,
          opts.sNumber,
          opts.fixe,
          opts.extrema,
          opts.freqBins,
          opts.timeBins,
          opts.maxFreq
        );
    if (!out.startsWith("<!DOCTYPE html>")) {
      process.stderr.write(out + "\n");
      process.exit(2);
    }
    if (opts.outPath) {
      writeFileOutput(opts.outPath, out, opts.exclusive);
      process.exit(0);
    } else {
      writeStdoutAndExit(out, 0);
    }
  } else {
    console.error(`Unknown command '${cmd}'. Use --help.`);
    process.exit(2);
  }
}

main();
