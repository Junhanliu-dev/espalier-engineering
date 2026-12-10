"""parse-turn.py RESULT_JSON SESSION_FILE COST_LOG

Reads one `claude -p --output-format json` result. Saves the session id (the
next turn resumes it), appends the cost figure the turn reported, and prints
the reply text. Exits 1 when the turn reported an error.

COST_LOG gets one line per turn: "<session id>\t<total_cost_usd>", the figure
exactly as reported. It is NOT turned into a per-turn share here: whether a
resumed turn's `total_cost_usd` covers the whole session so far or only that
turn has not been checked against a live run, and subtracting the previous
figure would log 0 for every turn after the first if it is per turn. run.sh
reads the log both ways and prints the range.
"""
import json
import sys

result_path, session_path, cost_path = sys.argv[1:4]
data = json.load(open(result_path))
if data.get("is_error"):
    sys.exit(1)

total = float(data.get("total_cost_usd") or 0)
session_id = data.get("session_id", "")
open(cost_path, "a").write("%s\t%.4f\n" % (session_id or "-", total))

open(session_path, "w").write(session_id)
sys.stdout.write(data.get("result") or "")
