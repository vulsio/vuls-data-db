#!/usr/bin/env bash
# Print the error a failed command printed as an `::error` workflow command.
# See action.yml.
#
# Usage: annotate.sh <output file> <title>
#
# vuls-data-update prints its error with `%+v`: the chain of messages from
# the cause outwards, each followed by its stack trace, a function on one
# line and its file, indented by a tab, on the next. The messages are the
# lines left once those pairs are taken out, after the last line the program
# logged (`2026/12/09 19:39:08 INFO ...`). An error printed on one line comes
# out of the same reading.
set -euo pipefail

file="$1"
title="$2"

# A message over 300 characters keeps its beginning and its end, where the
# value that was refused tends to be (`unexpected channel. expected: [...],
# actual: "..."`). It is cut here, by characters, not in awk: mawk counts
# bytes, and would cut a character of a vendor's text in two. `read` runs in
# the C locale: bash 5.2 drops a last line that ends in a broken character.
shorten() {
  local LC_ALL=C.UTF-8 line
  while LC_ALL=C IFS= read -r line; do
    if [ "${#line}" -gt 300 ]; then
      line="${line:0:180} ... ${line: -115}"
    fi
    printf '%s\n' "${line}"
  done
}

# `line` is the last line read, and `held` says that it is still waiting for
# the next one to say what it is: the function of a frame when the file of a
# frame follows, a message otherwise. Only the last mebibyte is read. In the
# usual text, 12 messages of 300 characters stay under the 4096 UTF-16 code
# units the runner cuts the message of an annotation at.
message="$(tail -c 1048576 -- "${file}" | awk '
  function keep() { if (held) { out[++n] = line }; held = 0 }
  { sub(/\r$/, "") }
  /^[0-9][0-9][0-9][0-9]\/[0-9][0-9]\/[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] (DEBUG|INFO|WARN|ERROR)([+-][0-9]+)? / { n = 0; held = 0; next }
  /^\t[^ \t]+:[0-9]+( \+0x[0-9a-f]+)?$/ { held = 0; next }
  { keep() }
  /^[ \t]*$/ || /^goroutine [0-9]+ \[/ { next }
  { line = $0; held = 1 }
  END { keep(); for (i = 1; i <= n && i <= 12; i++) print out[i] }
' | shorten)" || true
if [ -z "${message}" ]; then
  message="no error message was found in the output of the failed step; see its log"
fi

# A workflow command is one line, so `%`, CR and LF are escaped, and in the
# title `:` and `,` as well, which would end it. Nothing the output holds can
# then start a command of its own.
escape() {
  local s="${1//'%'/%25}"
  s="${s//$'\r'/%0D}"
  printf '%s' "${s//$'\n'/%0A}"
}
title="$(escape "${title}")"
title="${title//:/%3A}"
printf '::error title=%s::%s\n' "${title//,/%2C}" "$(escape "${message}")"
