#!/bin/sh
# Measures Z-Image Turbo's peak memory for every Create side the catalog lists for it, twice per side and one process
# per run, and prints a "peaks" array to paste into Sources/ImagenCore/Resources/catalog.json (then drop the variant's
# "provisionalPeaks"). Each side's peak is the higher run plus the runs' difference, as Klein 9B's.
#
#   scripts/measure-zimage-peaks.sh
#
# Needs Z-Image installed (Settings -> Models with Adult content on); downloads nothing. IMAGEN_MODELS_ROOT overrides
# the models folder; IMAGEN_PEAK_LIMIT_GB and IMAGEN_PEAK_TIMEOUT the watchdog (see ZImageGPUTests). A side the
# watchdog stops is reported on stderr and left out. Quit other heavy apps first.
set -eu

cd "$(dirname "$0")/.."
export IMAGEN_MLX_TESTS=1

swift build --build-tests >&2
sides=$(swift test --skip-build --filter ZImageGPUTests/testListSides 2>&1 | sed -n 's/^SIDE //p')
if [ -z "${sides}" ]; then
    echo "No sides to measure: is Z-Image installed and checked? Run the test by hand to see why it skipped." >&2
    exit 1
fi

measure() {
    output=$(IMAGEN_PEAK_SIDE="$1" swift test --skip-build --filter ZImageGPUTests/testMeasureOneSide 2>&1 || true)
    printf '%s\n' "${output}" | grep -E '^PEAK' >&2 || printf '%s\n' "${output}" | grep -E 'error|skipped' >&2 || true
    printf '%s\n' "${output}" | sed -n 's/^PEAK {.*"bytes": \([0-9]*\)}.*/\1/p'
}

results=$(mktemp -t imagen-zimage-peaks)
trap 'rm -f "${results}"' EXIT
for side in ${sides}; do
    echo "measuring Z-Image create ${side} (two runs)..." >&2
    first=$(measure "${side}")
    second=$(measure "${side}")
    if [ -z "${first}" ] || [ -z "${second}" ]; then
        echo "  no peak for ${side}" >&2
        continue
    fi
    if [ "${first}" -gt "${second}" ]; then high=${first}; low=${second}; else high=${second}; low=${first}; fi
    bytes=$((high + high - low))
    echo "  ${side}: ${first} and ${second} -> ${bytes}" >&2
    printf '{"kind": "create", "side": %s, "bytes": %s}\n' "${side}" "${bytes}" >>"${results}"
done

echo '"peaks": ['
sed -e 's/^/  /' -e '$!s/$/,/' "${results}"
echo ']'
