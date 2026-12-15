#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
core="${1:-$repo/engine/build/photocore}"
test -x "$core"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
album="$temp/示例相册"
db="$temp/clean home/Projects/face-arcface.db"
out="$temp/clean home/Library/Application Support/相册小帮手/faces.json"
fixture="$repo/test/fixtures/face/astronaut.jpg"
mkdir -p "$album/旅行"
cp "$fixture" "$album/人物 01.jpg"
cp "$fixture" "$album/旅行/人物 02.jpg"
sips -s format png "$fixture" --out "$album/人物 03.png" >/dev/null
printf 'not an image\n' > "$album/damaged.jpg"
test ! -e "$(dirname "$db")"
test ! -e "$(dirname "$out")"

unset PHOTOCORE_PARENT_PID PHOTOCORE_MODELS
export PHOTOCORE_THREADS=4
run_face() { "$core" face --root "$album" --db "$db" --out "$out"; }
run_face | tee "$temp/first.log"
run_face | tee "$temp/again.log"
python3 - "$db" "$out" "$album" "$temp" <<'PY'
import json
import sqlite3
import sys
from pathlib import Path

db, output, album, temp = map(Path, sys.argv[1:])
expected = {'人物 01.jpg', '旅行/人物 02.jpg', '人物 03.png'}
with sqlite3.connect(db) as index:
    paths = index.execute('SELECT DISTINCT rel_path FROM faces').fetchall()
    assert {path for (path,) in paths} == expected | {'damaged.jpg'}, paths
    assert index.execute('SELECT COUNT(*) FROM faces').fetchone() == (4,)
clusters = json.loads(output.read_text())['clusters']
assert len(clusters) == 1, clusters
group = clusters[0]
assert group['count'] == 3, group
assert {str(Path(path).relative_to(album)) for path in group['files']} == expected, group
assert Path(group['cover']).stat().st_size > 0, group
assert (temp / 'first.log').read_text().splitlines()[0] == 'PROGRESS 0 4'
assert (temp / 'again.log').read_text().splitlines()[0] == 'PROGRESS 4 4'
PY

printf 'not a directory\n' > "$temp/blocked"
if "$core" face --root "$album" --db "$temp/blocked/test.db" --out "$out" >"$temp/failure.log"; then
  echo 'Expected a clear failure for an unusable database directory' >&2
  exit 1
fi
grep -q '^ERROR .*无法创建人脸索引目录' "$temp/failure.log"
if PHOTOCORE_MODELS="$temp/missing-models" "$core" face --root "$album" --db "$db" --out "$out" >"$temp/failure.log"; then
  echo 'Expected a clear failure for missing models' >&2
  exit 1
fi
grep -q '^ERROR .*人脸模型加载失败' "$temp/failure.log"
echo 'Face smoke test passed: fresh directory, real faces, corrupt input, cached rerun, failure reporting'
