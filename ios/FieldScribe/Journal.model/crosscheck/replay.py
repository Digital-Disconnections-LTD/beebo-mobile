"""Compile Swift in a temporary directory, measure each real transition, and replay it in TLC."""
import argparse
import json
import os
from pathlib import Path
import random
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
from cases import generate, prepare, NAME  # noqa: E402

HERE = Path(__file__).resolve().parent
UNIT = HERE.parent
OWNER = UNIT.parent


def run(command, cwd, **options):
    return subprocess.run(command, check=True, cwd=cwd, text=True, stdout=subprocess.PIPE, **options).stdout


def record(tmp, commands):
    sources, arguments, targets = prepare(OWNER, tmp)
    binary = tmp / "Recorder"
    profile = tmp / "rows.profraw"
    sdk = run(["xcrun", "--sdk", "macosx", "--show-sdk-path"], tmp).strip()
    run(["xcrun", "swiftc", "-sdk", sdk, "-swift-version", "6", "-D", "DEBUG", "-parse-as-library",
         "-profile-generate", "-profile-coverage-mapping", *sources, HERE / "Host.swift",
         HERE / "BatchHost.swift", HERE / "RecoveryHost.swift", "-o", binary], tmp)
    env = dict(os.environ, TMPDIR=str(tmp), LLVM_PROFILE_FILE=str(profile))
    env.pop("BEEBO_TEST_NOTEBOOK", None)
    raw = run([binary, *arguments], tmp, input=json.dumps(commands), env=env)
    samples = json.loads(raw)
    if len(samples) != len(commands) or any(not sample for sample in samples):
        raise RuntimeError("Swift returned an incomplete trace set")
    merged = tmp / "rows.profdata"
    run(["xcrun", "llvm-profdata", "merge", "-sparse", profile, "-o", merged], tmp)
    report = json.loads(run(["xcrun", "llvm-cov", "export", binary, "-instr-profile", merged, "-summary-only"], tmp))
    measured = {Path(item["filename"]).name: item["summary"]["lines"] for item in report["data"][0]["files"]
                if Path(item["filename"]).name in targets}
    if set(measured) != set(targets):
        raise RuntimeError(f"Coverage targets differ: {measured} vs {targets}")
    return samples, measured


def tla(value):
    if isinstance(value, list):
        return "<<" + ",".join(map(tla, value)) + ">>"
    if isinstance(value, bool):
        return str(value).upper()
    return json.dumps(value)


def replay(tmp, samples):
    for f in [HERE / "Observe.tla", HERE / "Observe.cfg", UNIT / (NAME + ".tla")]:
        shutil.copyfile(f, tmp / f.name)
    (tmp / "Inputs.tla").write_text("---- MODULE Inputs ----\nSamples == <<\n"
                                    + ",\n".join(map(tla, samples)) + "\n>>\n====\n")
    home = Path(os.environ.get("PDD_KIT_TOOLS_HOME", Path.home() / ".pdd-kit/tools"))
    proc = subprocess.run([home / "temurin-jre/21.0.13.1+2/bin/java", "-XX:ActiveProcessorCount=1",
                           "-Xmx1100m", "-cp", home / "tla2tools/1.7.4/tla2tools.jar", "tlc2.TLC",
                           "-workers", "1", "-cleanup", "-config", "Observe.cfg", "Observe.tla"],
                          cwd=tmp, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    def count(pattern):
        result = re.search(pattern, proc.stdout)
        return int(result.group(1).replace(",", "")) if result else None

    starts = count(r"Finished computing initial states:\s*([\d,]+) distinct states? generated")
    visited = count(r"([\d,]+) distinct states found,\s*0 states left on queue")
    print(f"initial={starts}/{len(samples)} visited={visited}/{sum(map(len, samples))}", file=sys.stderr)
    # Each deterministic path has a distinct (trace,position). A terminal self-loop is the only
    # permitted stutter. A missed action deadlocks and a wrong observation violates Aligned.
    if proc.returncode or "Model checking completed. No error has been found." not in proc.stdout:
        # A full import trace can push the TLC verdict beyond the final few states.
        # Preserve the actual error, even when the trace itself needs truncation.
        tail = proc.stdout[-3400:]
        for line in proc.stdout.splitlines():
            if line.startswith("Error: ") and line not in tail:
                print(line, file=sys.stderr)
        print(tail, file=sys.stderr)
        if "Invariant Aligned is violated" in proc.stdout or "Deadlock reached" in proc.stdout:
            return False
        sys.exit(125)
    if starts is None or visited is None:
        sys.exit(125)
    return starts == len(samples) and visited == sum(map(len, samples))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--record", type=Path, help="Also save this trace set for inspecting or mutating the model")
    parser.add_argument("--frozen", type=Path, help="Only for a model mutation run. Replay the supplied observations")
    parser.add_argument("--coverage", action="store_true")
    parser.add_argument("--corrupt", action="store_true", help="Negative control. Invalidate a real observation")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        if args.frozen:
            if args.coverage or args.record:
                parser.error("Frozen traces cannot be measured or recorded again")
            data = json.loads(args.frozen.read_text())
        else:
            seed = os.environ.get("PDD_SEED", "20261229")
            count = int(os.environ.get("PDD_CASES", "100"))
            edges, generated = generate(random.Random(seed), count)
            commands = list(edges.values()) + generated
            if len(generated) != count or len(set(map(tuple, commands))) != len(commands):
                raise RuntimeError("Duplicate trace inputs or incorrect case count")
            samples, coverage = record(tmp, commands)
            data = dict(seed=seed, count=count, edges=list(edges), commands=commands, samples=samples, coverage=coverage)
            if args.coverage:
                print(json.dumps(coverage), file=sys.stderr)
                print(100 * sum(f["covered"] for f in coverage.values()) / sum(f["count"] for f in coverage.values()))
                return
            if args.record:
                args.record.write_text(json.dumps(data, separators=(",", ":")) + "\n")
        samples = data["samples"]
        if args.corrupt:
            samples[0][-1][1] = "invalid-observation"
        ok = replay(tmp, samples)
        print(json.dumps(dict(cases=data["count"], edge_cases=len(data["edges"]),
                              disagreements=0 if ok else 1, replayed=len(samples) if ok else 0, examples=[],
                              distinct_traces=len(set(map(str, samples))), observations=sum(map(len, samples)),
                              seed=data["seed"], frozen=bool(args.frozen))))
        sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
