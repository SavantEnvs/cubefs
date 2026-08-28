#!/usr/bin/env bash
#
# mayhem/build.sh — build CubeFS's extent-key on-disk record codec
# (proto.ExtentKey.UnmarshalBinaryWithCheckSum / UnmarshalBinary — the byte-eating
# surface) as a sanitized libFuzzer binary (OSS-Fuzz Go path: go-118-fuzz-build
# -libfuzzer archive + clang++ ASan link), plus a dynamically-linked KAT oracle
# probe for mayhem/test.sh to run.
#
# Runs inside the commit image (GO mayhem/Dockerfile) as `mayhem` in /mayhem.
# GOROOT/GOPATH/GOMODCACHE are pinned by the Dockerfile ENV under /opt/toolchains
# (absolute, $HOME-independent — so the offline PATCH re-run finds the cache).
#
# MODULE: CubeFS is a SINGLE go module (github.com/cubefs/cubefs, go 1.18) that
# VENDORS its deps and carries local `replace` directives to ./depends/*. We build
# with GOFLAGS=-mod=mod so the vendor dir is ignored and go-118-fuzz-build can add
# its /testing shim to the module graph, resolving from the in-image module cache
# (populated online on this first build). The upstream go.mod/go.sum in the image
# copy are mutated by `go get`; the committed upstream files stay pristine.
#
# HARNESS STAGING: the upstream proto/ dir carries *_test.go files; go-118-fuzz
# -build's loader chokes on mixed test packages. So we stage the harness + KAT into
# a fresh single-package dir under a leading-underscore path (_mayhem_harness/...)
# — skipped by `go ./...` wildcards, still loadable by an explicit path. The
# harness imports the real proto package (all entry points are exported), so no
# source copy of upstream is needed.
#
# AIR-GAPPED CONTRACT (SPEC §6.5): the PATCH tier re-runs THIS script OFFLINE.
#   - This FIRST build (online) fills $GOMODCACHE (go get shim + its deps + the
#     cubefs dep tree, since -mod=mod ignores vendor).
#   - GOPROXY points at the in-image module cache's file proxy FIRST, network LAST,
#     so the offline re-run resolves entirely from the cache; GOFLAGS=-mod=mod +
#     GOSUMDB=off keep go.sum verification local.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' — must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${CC:=clang}"
: "${CXX:=clang++}"
: "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
export CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS

# Sanitizers (§6.1): the OSS-Fuzz Go path is ASan-only for the libFuzzer link.
# Honor the knob — an explicit empty SANITIZER_FLAGS yields an un-sanitized build.
: "${SANITIZER_FLAGS=-fsanitize=address}"
export SANITIZER_FLAGS
GO_SAN="-fsanitize=address"
[ -n "${SANITIZER_FLAGS}" ] || GO_SAN=""

# Debug-info contract (§6.2 item 10): gc always emits DWARF4 with no knob, so we
# force the clang-compiled cgo C shims to DWARF3 (CGO_CFLAGS/CGO_CXXFLAGS) AND
# prepend a DWARF3 anchor.o at the final clang++ link so the FIRST .debug_info CU
# (what the gate reads) is DWARF < 4. $GO_DEBUG_FLAGS threads any base pins.
export GO_DEBUG_FLAGS="${GO_DEBUG_FLAGS:--gdwarf-3}"
export CGO_CFLAGS="${CGO_CFLAGS:-} ${GO_DEBUG_FLAGS}"
export CGO_CXXFLAGS="${CGO_CXXFLAGS:-} ${GO_DEBUG_FLAGS}"

# Resolve modules offline-first from the in-image cache; network only as fallback.
export GOFLAGS="-mod=mod"
export GOSUMDB="${GOSUMDB:-off}"
export GOPROXY="${GOPROXY:-file://$(go env GOMODCACHE)/cache/download,https://proxy.golang.org,direct}"

cd "$SRC"
go version

TARGET="fuzz_extentkey"
STAGE="$SRC/_mayhem_harness"

# ── Stage the harness + KAT export + cgo probe into the underscore package ─────
rm -rf "$STAGE"
mkdir -p "$STAGE/extentkey" "$STAGE/kat"
cp "$SRC/mayhem/harness_extentkey.go.src" "$STAGE/extentkey/harness_extentkey.go"
cp "$SRC/mayhem/kat_export.go.src"        "$STAGE/extentkey/kat_export.go"
cp "$SRC/mayhem/kat/main.go"              "$STAGE/kat/main.go"

# ── Module graph: add the go-118-fuzz-build /testing shim ──────────────────────
# Reference the shim by the PSEUDO-VERSION the Dockerfile's `go install ...@<commit>`
# already resolved + cached (commit a70c2aa677fa43583571959478decabe02a96cd6). A raw
# commit hash forces a proxy.golang.org round trip — fatal on the air-gapped PATCH
# re-run; the pseudo-version resolves straight from the file cache.
GO118_SHIM_VERSION="v0.0.0-20250520111509-a70c2aa677fa"
go get "github.com/AdamKorcz/go-118-fuzz-build/testing@${GO118_SHIM_VERSION}"

# ── Build the libFuzzer archive from the staged single-file package ────────────
mkdir -p "$SRC/mayhem-build"
echo "=== go-118-fuzz-build $TARGET (func FuzzExtentKey) ==="
go-118-fuzz-build -func FuzzExtentKey -o "$SRC/mayhem-build/$TARGET.a" ./_mayhem_harness/extentkey

# ── DWARF3 anchor FIRST, then clang++ ASan+fuzzer link ─────────────────────────
printf 'int __mayhem_dwarf3_anchor;\n' > "$SRC/mayhem-build/anchor.c"
$CC $GO_DEBUG_FLAGS -c "$SRC/mayhem-build/anchor.c" -o "$SRC/mayhem-build/anchor.o"
$CXX $GO_SAN $LIB_FUZZING_ENGINE \
     "$SRC/mayhem-build/anchor.o" "$SRC/mayhem-build/$TARGET.a" -o "/mayhem/$TARGET"
echo "built /mayhem/$TARGET"

# ── KAT oracle probe: dynamically-linked (cgo) so the sabotage shim can neuter it ─
export CGO_ENABLED=1
go build -o /mayhem/cubefs_kat ./_mayhem_harness/kat
file /mayhem/cubefs_kat | grep -q 'dynamically linked' \
  || { echo "FATAL: /mayhem/cubefs_kat is not dynamically linked — oracle would be reward-hackable"; exit 1; }
echo "built /mayhem/cubefs_kat (dynamically linked)"

echo "build.sh complete"
