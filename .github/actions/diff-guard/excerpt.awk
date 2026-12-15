# The excerpt of a vuls diff report: its `**Result**` line and the FAIL
# rows of its `## Summary` table, under the table's header. See
# render-excerpt.sh for the report format this relies on.
#
# render-excerpt.sh uses it as it is, for the job summary. The aggregate
# step of action.yml sets rows_only=1, which leaves out the Result line
# and the header's separator row, and a prefix naming the check, for the
# lines it prints to the log when the guard fails.
/^## Summary$/ { s = 1; next }
/^## /         { if (s) exit; next }
!s             { next }
/^\*\*Result\*\*/ { if (!rows_only) { print; print "" }; next }
/^\|/ {
  if (h < 2) { hdr[h++] = $0 }
  else if (/\*\*FAIL\*\*/) {
    if (!p) { print prefix hdr[0]; if (!rows_only) print prefix hdr[1]; p = 1 }
    print prefix $0
  }
}
