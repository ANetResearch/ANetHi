#!/bin/bash
# Run mac_shapes.py once per (variant:units) in its own process: an MPSGraph assertion in one combination
# (RangeDim on the GPU aborts the process) must not kill the others. Results land in lat-<variant>-<units>.json / .log; "done" lines in shapes.done.
# usage (on the Mac, in the directory that has mac_shapes.py and the shape packages):
#   ./mac_shapes.sh <shapes dir> <ids jsonl> variant:units [variant:units ...]
dir=$1; ids=$2; shift 2
for combo in "$@"; do
  v=${combo%%:*}; u=${combo##*:}
  ../venv/bin/python mac_shapes.py --dir "$dir" --ids "$ids" --pad-id 0 --out lat-$v-$u.json --variants $v --units $u > lat-$v-$u.log 2>&1
  echo "$v/$u rc=$?" >> shapes.done
done
