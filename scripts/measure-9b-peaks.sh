#!/bin/sh
# Measures FLUX.2 Klein 9B's peak memory for every cell (kind × side) the catalog lists for a variant, one process per
# cell, as the engine spike measured Klein 4B, and prints a "peaks" array to paste into
# Sources/ImagenCore/Resources/catalog.json (then drop the variant's "provisionalPeaks").
#
#   scripts/measure-9b-peaks.sh flux2-klein-9b-q8
#   scripts/measure-9b-peaks.sh flux2-klein-9b-bf16
#
# Needs the variant installed (Settings → Models, signed in to Hugging Face); downloads nothing. IMAGEN_MODELS_ROOT
# overrides the models folder; IMAGEN_PEAK_LIMIT_GB and IMAGEN_PEAK_TIMEOUT the watchdog (see Klein9BPeakTests). A cell
# the watchdog stops is reported on stderr and left out. Quit other heavy apps first: the peak is this process's own,
# but free memory decides whether a big cell can run at all.
set -eu

variant="${1:?usage: scripts/measure-9b-peaks.sh flux2-klein-9b-q8|flux2-klein-9b-bf16}"
cd "$(dirname "$0")/.."
export IMAGEN_MLX_TESTS=1 IMAGEN_PEAK_VARIANT="$variant"

swift build --build-tests >&2
cells=$(swift test --skip-build --filter Klein9BPeakTests/testListCells 2>&1 | sed -n 's/^CELL //p')
if [ -z "$cells" ]; then
    echo "No cells to measure: is $variant installed and checked? Run the test by hand to see why it skipped." >&2
    exit 1
fi

results=$(mktemp -t imagen-9b-peaks)
trap 'rm -f "$results"' EXIT
echo "$cells" | while read -r kind side; do
    echo "measuring $variant $kind $side…" >&2
    output=$(IMAGEN_PEAK_KIND="$kind" IMAGEN_PEAK_SIDE="$side" \
        swift test --skip-build --filter Klein9BPeakTests/testMeasureOneCell 2>&1 || true)
    line=$(printf '%s\n' "$output" | sed -n 's/^PEAK \({.*}\) variant .*/\1/p')
    if [ -n "$line" ]; then
        printf '%s\n' "$output" | grep '^PEAK ' >&2
        printf '%s\n' "$line" >>"$results"
    else
        printf '%s\n' "$output" | grep -E '^PEAK-ABORT|error|skipped' >&2 || true
        echo "  no peak for $kind $side" >&2
    fi
done

echo '"peaks": ['
sed -e 's/^/  /' -e '$!s/$/,/' "$results"
echo ']'
