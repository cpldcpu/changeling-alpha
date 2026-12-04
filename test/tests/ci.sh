#!/bin/sh
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
# Regression for continuous integration. Runs four suites and compares their output with the expected
# output in tests/expected/<variant>/. Any difference fails.
#
#   sh test/tests/ci.sh [alpha|alpha-lite|all] [--update]
#
# Without a variant argument, auto-detects the active variant from info.yaml.
#
# Not included because of their run time: run_uart.sh, spii2c.sh, run_eth.sh, run_waitirq.sh, the stress
# tests and blocks/dual/tests/run_arb.sh.
cd "$(dirname "$0")/.."

VARIANT=""
UPDATE=0
for arg in "$@"; do
    case "$arg" in
        --update) UPDATE=1 ;;
        alpha|alpha-lite|all) VARIANT="$arg" ;;
        *) echo "usage: $0 [alpha|alpha-lite|all] [--update]" >&2; exit 2 ;;
    esac
done

if [ -z "$VARIANT" ]; then
    if grep -q 'rsingle\.v' ../info.yaml; then
        VARIANT="alpha-lite"
    else
        VARIANT="alpha"
    fi
fi

run_one() {
    v="$1"
    echo "### ci regression: $v"
    mkdir -p "build/ci/$v" "tests/expected/$v"
    run() { echo "== $1 ($v)"; sh "$2" > "build/ci/$v/$1.txt" 2>&1; echo "   exit status $?"; }
    run linecells blocks/linecells/tests/run_all.sh
    run dual      blocks/dual/tests/run_all.sh
    if [ "$v" = "alpha-lite" ]; then
        run models tests/run_models_lite.sh
        run fw     tests/run_fw_lite.sh
    else
        run models tests/run_models.sh
        run fw     tests/run_fw.sh
    fi
    if [ "$UPDATE" -eq 1 ]; then
        cp "build/ci/$v"/*.txt "tests/expected/$v/"
        echo "expected output updated for $v"
        return 0
    fi
    bad=0
    for s in linecells dual models fw; do
        if diff -u "tests/expected/$v/$s.txt" "build/ci/$v/$s.txt" > "build/ci/$v/$s.diff"; then
            echo "ok   $v/$s"
        else
            echo "FAIL $v/$s"
            head -40 "build/ci/$v/$s.diff"
            bad=1
        fi
    done
    return $bad
}

if [ "$VARIANT" = "all" ]; then
    res=0
    run_one alpha-lite || res=1
    run_one alpha      || res=1
    exit $res
else
    run_one "$VARIANT"
fi
