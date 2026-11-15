#!/usr/bin/env bash
# Build a PCOS 2.0f system disk with TWINTEST, the RS-232 port test.
#
#   scripts/make_twintest_disk.sh <pcos20f.img> [out]
#     pcos20f.img  your PCOS 2.0f system disk, 286,720 bytes with track 0
#     out          default: twintest.img
#   M20=<path>       the m20 floppy tool (Christian Groessler's m20-floppy-tools);
#                    otherwise it is built from M20_TOOLS
#   M20_TOOLS=<dir>  its source, default ~/git/olivetti_m20/reference/emulators/m20-floppy-tools
#
# The copy gets sw/twintest/twintest.cmd as twintest.cmd; the input is not changed.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
src="${1:?usage: make_twintest_disk.sh <pcos20f.img> [out]}"
out="${2:-twintest.img}"
cmd="${here}/sw/twintest/twintest.cmd"

size=$(stat -c %s "${src}")
if [ "${size}" -ne 286720 ]; then
  echo "make_twintest_disk: ${src} is ${size} bytes, not 286720" >&2; exit 1
fi
if ! head -c 4096 "${src}" | tr -d '\0' | grep -q .; then
  echo "make_twintest_disk: ${src} has no track 0; ROM 2.x needs a PCOS 2.x track 0" >&2; exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT
m20="${M20:-}"
if [ -z "${m20}" ]; then
  tools="${M20_TOOLS:-${HOME}/git/olivetti_m20/reference/emulators/m20-floppy-tools}"
  cp -r "${tools}" "${tmp}/tools"
  make -s -C "${tmp}/tools" >/dev/null 2>&1 || { echo "make_twintest_disk: cannot build ${tools}" >&2; exit 1; }
  m20="${tmp}/tools/m20"
fi

cp "${src}" "${tmp}/disk.img"
if "${m20}" "${tmp}/disk.img" ls | grep -qx 'twintest.cmd'; then
  "${m20}" "${tmp}/disk.img" rm twintest.cmd >/dev/null
fi
"${m20}" "${tmp}/disk.img" put "${cmd}" twintest.cmd >/dev/null
(cd "${tmp}" && "${m20}" disk.img get twintest.cmd back.cmd >/dev/null)
cmp -s "${cmd}" "${tmp}/back.cmd" || { echo "make_twintest_disk: read-back differs" >&2; exit 1; }
cp "${tmp}/disk.img" "${out}"
echo "${out}: PCOS disk with twintest.cmd ($(stat -c %s "${cmd}") bytes)"
