#!/usr/bin/env python3
"""Build, verify, and execute a detached native Roc source kit."""
import gzip
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
INPUTS = [
    "LICENSE",
    "docs/native-exact-small.md",
    "docs/native-route-schedule.md",
    "docs/route_assignment.md",
    "scripts/verify-roc-package.py",
    "src/roc/Alns.roc",
    "src/roc/Construction.roc",
    "src/roc/Contraction.roc",
    "src/roc/DestroyOperators.roc",
    "src/roc/Dijkstra.roc",
    "src/roc/DynamicDispatch.roc",
    "src/roc/Engine.roc",
    "src/roc/ExactSmall.roc",
    "src/roc/Formatter.roc",
    "src/roc/Graph.roc",
    "src/roc/Json.roc",
    "src/roc/KdTree.roc",
    "src/roc/LocalSearch.roc",
    "src/roc/Metrics.roc",
    "src/roc/PriorityQueue.roc",
    "src/roc/Problem.roc",
    "src/roc/RepairOperators.roc",
    "src/roc/Solution.roc",
    "src/roc/Tests.roc",
    "src/roc/Types.roc"
]
RECEIPT = "roc-source-manifest.json"

def archive(root):
    discovered = sorted(p.relative_to(root).as_posix()
                        for p in (root / "src/roc").glob("*.roc"))
    assert discovered == [p for p in INPUTS if p.startswith("src/roc/")]
    data = {}
    for name in INPUTS:
        path = root / name
        assert path.is_file() and not path.is_symlink(), name
        data[name] = path.read_bytes()
    rows = [{"path": name, "bytes": len(value),
             "sha256": hashlib.sha256(value).hexdigest()}
            for name, value in sorted(data.items())]
    data[RECEIPT] = (json.dumps({"format": 1, "files": rows},
                               sort_keys=True, separators=(",", ":")) + "\n").encode()
    result = io.BytesIO()
    with gzip.GzipFile(filename="", fileobj=result, mode="wb", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w",
                          format=tarfile.USTAR_FORMAT) as tar:
            for name, value in sorted(data.items()):
                info = tarfile.TarInfo(name)
                info.size = len(value)
                info.mode = 0o644
                info.mtime = info.uid = info.gid = 0
                info.uname = info.gname = ""
                tar.addfile(info, io.BytesIO(value))
    return result.getvalue()

def verify(output):
    payload = archive(ROOT)
    assert payload == archive(ROOT)
    with tempfile.TemporaryDirectory(prefix="dray-roc-") as temporary:
        detached = Path(temporary)
        with tarfile.open(fileobj=io.BytesIO(payload), mode="r:gz") as tar:
            names = tar.getnames()
            assert names == sorted(INPUTS + [RECEIPT])
            assert len(names) == len(set(names))
            receipt = json.load(tar.extractfile(RECEIPT))
            assert receipt["format"] == 1
            assert [row["path"] for row in receipt["files"]] == INPUTS
            for row in receipt["files"]:
                member = tar.getmember(row["path"])
                assert member.isfile() and member.mode == 0o644
                assert member.mtime == member.uid == member.gid == 0
                value = tar.extractfile(member).read()
                assert value == (ROOT / row["path"]).read_bytes()
                assert len(value) == row["bytes"]
                assert hashlib.sha256(value).hexdigest() == row["sha256"]
                dest = detached / row["path"]
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(value)
        subprocess.run(["roc", "test", "src/roc/Tests.roc"], cwd=detached, check=True)
        assert archive(detached) == payload
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(payload)
    print(f"verified {len(INPUTS)} exact source inputs; detached native tests and repack")
    print(f"archive bytes={len(payload)} sha256={hashlib.sha256(payload).hexdigest()}")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: python3 scripts/verify-roc-package.py OUTPUT.tar.gz")
    verify(Path(sys.argv[1]))
