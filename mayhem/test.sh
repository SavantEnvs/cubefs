#!/usr/bin/env bash
#
# mayhem/test.sh — BEHAVIORAL oracle for CubeFS's extent-key record codec. Runs the
# dynamically-linked KAT probe (/mayhem/cubefs_kat, built by build.sh) that encodes
# a fixed EKV2 record through the real codec, decodes it back, probes CRC-corruption
# detection, and prints the decoded fields; this script asserts the EXACT values.
#
# Why not `go test` alone (netnew §4): a Go test binary is statically linked, so the
# gate's LD_PRELOAD sabotage shim cannot neuter it — the suite would survive sabotage
# while proving nothing (the cosign/notary false-green). The KAT probe is cgo-linked
# (dynamic), so when the program is neutered to _exit(0) it prints nothing, every
# assertion below misses, and test.sh FAILS — which is the point (§6.3).
#
# Emits a CTRF summary; exits non-zero iff failed>0.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "${SRC:-/mayhem}"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-${SRC:-/mayhem}/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

PROBE=/mayhem/cubefs_kat
passed=0; failed=0

# Unconditional: a missing probe is a build.sh bug — FAIL loudly, never skip.
if [ ! -x "$PROBE" ]; then
  echo "FAIL: KAT probe $PROBE missing or not executable (build.sh should have produced it)" >&2
  emit_ctrf "cubefs-extentkey-kat" 0 1
  exit 1
fi

OUT="$("$PROBE" 2>/dev/null)"
echo "--- KAT probe output ---"; printf '%s\n' "$OUT"; echo "------------------------"

# Fixed input: ExtentKey{FileOffset:0x1122334455667788, PartitionId:0x0102030405060708,
# ExtentId:0x1111222233334444, ExtentOffset:0xff, Size:0xabcd, CRC:0xdeadbeef}
# marshaled as an EKV2 record then decoded back. Assert every field + the codec's
# own crc32 checksum + corruption detection against the known answer.
assert() { # <desc> <expected-line>
  if printf '%s\n' "$OUT" | grep -qxF "$2"; then
    echo "PASS: $1"; passed=$((passed+1))
  else
    echo "FAIL: $1 (expected exact line: $2)"; failed=$((failed+1))
  fi
}

assert "EKV2 record size is 48 bytes"           "KAT_RECORDSIZE=48"
assert "body crc32 checksum is 3440452080"      "KAT_CHECKSUM=3440452080"
assert "decoded FileOffset"                     "KAT_FILEOFFSET=1234605616436508552"
assert "decoded PartitionId"                    "KAT_PARTITIONID=72623859790382856"
assert "decoded ExtentId"                       "KAT_EXTENTID=1229801703532086340"
assert "decoded ExtentOffset is 255"            "KAT_EXTENTOFFSET=255"
assert "decoded Size is 43981"                  "KAT_SIZE=43981"
assert "decoded CRC is 3735928559"              "KAT_CRC=3735928559"
assert "CRC corruption is detected"             "KAT_CORRUPT=true"

emit_ctrf "cubefs-extentkey-kat" "$passed" "$failed"
