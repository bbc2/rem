#!/usr/bin/env bash
set -uo pipefail

pass=0
fail=0

ok()     { echo "  ok: $1"; ((pass+=1)); }
not_ok() { echo "FAIL: $1"; ((fail+=1)); }

check() {
    local desc="$1" expected="$2" actual="$3"
    if [ "$actual" = "$expected" ]; then
        ok "$desc"
    else
        not_ok "$desc"
        echo "       expected: $(printf '%s' "$expected" | cat -A | head -10)"
        echo "       got:      $(printf '%s' "$actual"   | cat -A | head -10)"
    fi
}

assert_exists() {
    local desc="$1" path="$2"
    [ -e "$path" ] && ok "$desc" || not_ok "$desc (missing: $path)"
}

assert_missing() {
    local desc="$1" path="$2"
    [ ! -e "$path" ] && ok "$desc" || not_ok "$desc (still exists: $path)"
}

assert_file_contains() {
    local desc="$1" expected="$2" path="$3"
    if [ ! -f "$path" ]; then
        not_ok "$desc (file does not exist: $path)"
    elif [ "$(cat "$path")" = "$expected" ]; then
        ok "$desc"
    else
        not_ok "$desc"
        echo "       expected content: $expected"
        echo "       got:              $(cat "$path")"
    fi
}

today=$(date +%Y-%m-%d)
usage_msg="Usage: rem <path>...
Safe delete: moves paths to \$HOME/trash/YYYY-MM-DD/"
T=""
TRASH=""

setup() {
    T=$(mktemp -d)
    TRASH="$T/trash/$today"
}
teardown() {
    rm -rf "$T"
    T=""
    TRASH=""
}
# Sets out= (stdout+stderr merged), rc= — for tests that don't need them split
rem() { out=$(env -i HOME="$T" ./rem "$@" 2>&1); rc=$?; }

# Sets out= (stdout only), err= (stderr only), rc= — single invocation
rem_split() {
    local tmp
    tmp=$(mktemp)
    out=$(env -i HOME="$T" ./rem "$@" 2>"$tmp"); rc=$?
    err=$(cat "$tmp")
    rm -f "$tmp"
}

trap 'rm -rf "$T"' EXIT

# ── tests ─────────────────────────────────────────────────────────────────────

test_no_args_prints_usage() {
    setup

    rem

    check "no args: exit 1"          "1"          "$rc"
    check "no args: usage on stderr" "$usage_msg" "$out"
    teardown
}

test_help_flag() {
    setup

    rem_split --help

    check "help: exit 0"            "0"          "$rc"
    check "help: usage on stdout"   "$usage_msg" "$out"
    check "help: nothing on stderr" ""           "$err"
    teardown
}

test_trash_dir_created() {
    setup
    echo "x" > "$T/file.txt"

    rem "$T/file.txt"

    assert_exists "trash dir created" "$TRASH"
    teardown
}

test_single_file() {
    setup
    src="$T/hello.txt"
    echo "content" > "$src"

    rem "$src"

    check          "single file: exit 0"             "0"                              "$rc"
    check          "single file: log"                "Done: $src → $TRASH/hello.txt" "$out"
    assert_missing "single file: source removed"     "$src"
    assert_exists  "single file: in trash"           "$TRASH/hello.txt"
    assert_file_contains "single file: content preserved" "content" "$TRASH/hello.txt"
    teardown
}

test_multiple_files() {
    setup
    echo "a" > "$T/a.txt"
    echo "b" > "$T/b.txt"
    echo "c" > "$T/c.txt"

    rem "$T/a.txt" "$T/b.txt" "$T/c.txt"

    check "multiple files: exit 0" "0" "$rc"
    check "multiple files: log" \
        "Done: $T/a.txt → $TRASH/a.txt
Done: $T/b.txt → $TRASH/b.txt
Done: $T/c.txt → $TRASH/c.txt" \
        "$out"
    for f in a.txt b.txt c.txt; do
        assert_missing "multiple files: $f removed"  "$T/$f"
        assert_exists  "multiple files: $f in trash" "$TRASH/$f"
    done
    teardown
}

test_duplicate_basenames() {
    setup
    mkdir -p "$T/dir1" "$T/dir2"
    echo "a" > "$T/dir1/same.txt"
    echo "b" > "$T/dir2/same.txt"

    rem "$T/dir1/same.txt" "$T/dir2/same.txt"

    check "duplicates: exit 0" "0" "$rc"
    check "duplicates: log" \
        "Done: $T/dir1/same.txt → $TRASH/same.txt
Done: $T/dir2/same.txt → $TRASH/same.txt_1" \
        "$out"
    assert_exists        "duplicates: first in trash"       "$TRASH/same.txt"
    assert_exists        "duplicates: second has _1 suffix" "$TRASH/same.txt_1"
    assert_file_contains "duplicates: first content ok"     "a" "$TRASH/same.txt"
    assert_file_contains "duplicates: second content ok"    "b" "$TRASH/same.txt_1"
    teardown
}

test_multi_dup() {
    setup
    mkdir -p "$T/d1" "$T/d2" "$T/d3"
    echo "a" > "$T/d1/f.txt"
    echo "b" > "$T/d2/f.txt"
    echo "c" > "$T/d3/f.txt"

    rem "$T/d1/f.txt" "$T/d2/f.txt" "$T/d3/f.txt"

    check "multi-dup: exit 0" "0" "$rc"
    check "multi-dup: log" \
        "Done: $T/d1/f.txt → $TRASH/f.txt
Done: $T/d2/f.txt → $TRASH/f.txt_1
Done: $T/d3/f.txt → $TRASH/f.txt_2" \
        "$out"
    assert_exists        "multi-dup: original in trash"    "$TRASH/f.txt"
    assert_exists        "multi-dup: _1 in trash"          "$TRASH/f.txt_1"
    assert_exists        "multi-dup: _2 in trash"          "$TRASH/f.txt_2"
    assert_file_contains "multi-dup: original content ok"  "a" "$TRASH/f.txt"
    assert_file_contains "multi-dup: _1 content ok"        "b" "$TRASH/f.txt_1"
    assert_file_contains "multi-dup: _2 content ok"        "c" "$TRASH/f.txt_2"
    teardown
}

test_missing_file() {
    setup
    missing="$T/does-not-exist.txt"

    rem "$missing"

    check "missing file: exit 1" "1" "$rc"
    check "missing file: error output" \
        "No file at $missing
Failed to remove 1 of 1 paths" \
        "$out"
    teardown
}

test_partial_failure() {
    setup
    echo "a" > "$T/exists1.txt"
    echo "b" > "$T/exists2.txt"

    rem "$T/exists1.txt" "$T/ghost.txt" "$T/exists2.txt"

    check "partial failure: exit 1" "1" "$rc"
    check "partial failure: output" \
        "Done: $T/exists1.txt → $TRASH/exists1.txt
No file at $T/ghost.txt
Done: $T/exists2.txt → $TRASH/exists2.txt
Failed to remove 1 of 3 paths" \
        "$out"
    assert_missing "partial failure: exists1 removed"  "$T/exists1.txt"
    assert_missing "partial failure: exists2 removed"  "$T/exists2.txt"
    assert_exists  "partial failure: exists1 in trash" "$TRASH/exists1.txt"
    assert_exists  "partial failure: exists2 in trash" "$TRASH/exists2.txt"
    teardown
}

test_directory() {
    setup
    mkdir -p "$T/mydir/subdir"
    echo "inner" > "$T/mydir/subdir/file.txt"

    rem "$T/mydir"

    check          "directory: exit 0"            "0"                              "$rc"
    check          "directory: log"               "Done: $T/mydir → $TRASH/mydir" "$out"
    assert_missing "directory: source removed"    "$T/mydir"
    assert_exists  "directory: in trash"          "$TRASH/mydir"
    assert_file_contains "directory: contents preserved" "inner" "$TRASH/mydir/subdir/file.txt"
    teardown
}

# ── runner ────────────────────────────────────────────────────────────────────

test_no_args_prints_usage
test_help_flag
test_trash_dir_created
test_single_file
test_multiple_files
test_duplicate_basenames
test_multi_dup
test_missing_file
test_partial_failure
test_directory

echo ""
echo "Results: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
