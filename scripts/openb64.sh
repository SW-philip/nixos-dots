#!/usr/bin/env bash
# Decode a base64 string; open URLs in firefox, print anything else.
# Usage: openb64 <base64-string>   (or pipe/clipboard if no arg given)
set -euo pipefail

if [ $# -gt 0 ]; then
  input="$1"
elif [ ! -t 0 ]; then
  input="$(cat)"
else
  input="$(wl-paste)"
fi

# strip whitespace/padding, convert base64url -> base64, restore padding
input="$(printf '%s' "$input" | tr -d '[:space:]=' | tr '_-' '/+')"
if [ -z "$input" ] || [[ "$input" == *[^A-Za-z0-9+/]* ]]; then
  echo "openb64: not valid base64" >&2
  exit 1
fi

padded="$input"
case $(( ${#input} % 4 )) in
  2) padded+="==" ;;
  3) padded+="=" ;;
esac

# a copy cut off mid-string leaves a partial last group that won't decode;
# drop it and open what's left rather than nothing
if ! decoded="$(printf '%s' "$padded" | base64 -d 2>/dev/null)"; then
  whole="${input:0:$(( ${#input} / 4 * 4 ))}"
  if [ -z "$whole" ] || ! decoded="$(printf '%s' "$whole" | base64 -d 2>/dev/null)"; then
    echo "openb64: not valid base64" >&2
    exit 1
  fi
  echo "openb64: input looks cut off; decoded the first ${#whole} of ${#input} chars" >&2
fi

case "$decoded" in
  http://*|https://*)
    exec firefox "$decoded"
    ;;
  *)
    printf '%s\n' "$decoded"
    ;;
esac
