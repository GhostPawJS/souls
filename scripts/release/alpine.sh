#!/bin/sh
# Starts a Linux binary on a bare Alpine, and checks that noon is noon in two time
# zones, without zone files: sh scripts/release/alpine.sh <binary> <target>
set -eu
binary=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
target=$2

noon_in() {
  docker run --rm --network none -v "$binary:/souls:ro" -e "TZ=$1" -e GHOSTPAW_SOULS_DB=/tmp/souls.db alpine:3 sh -euc '
    /souls --version
    /souls soul create Ada --essence e --description d
    /souls call trace_soul "{\"action\":\"record\",\"text\":\"t\",\"souls\":[{\"soul\":1,\"role\":\"owner\"}],\"dueAt\":\"2026-07-01T12:00\"}"
  ' </dev/null 2>&1
}

expect() {
  answer=$(noon_in "$1") || true
  for text in "(binary, $target)" "\"dueAt\": $2"; do
    case $answer in
      *"$text"*) ;;
      *)
        printf 'TZ=%s: no %s in\n%s\n' "$1" "$text" "$answer" >&2
        exit 1
        ;;
    esac
  done
}

expect Europe/Berlin 1782900000000
expect America/New_York 1782921600000
echo "Alpine starts it and knows its time zones"
