"""parse-turn.py RESULT_JSON SESSION_FILE COST_LOG

Reads one `claude -p --output-format json` result. Saves the session id (the
next turn resumes it), appends this turn's cost, and prints the reply text.
Exits 1 when the turn reported an error.
"""
import json
import sys

result_path, session_path, cost_path = sys.argv[1:4]
data = json.load(open(result_path))
if data.get("is_error"):
    sys.exit(1)

# total_cost_usd is cumulative within one session; log the turn's own share.
total = float(data.get("total_cost_usd") or 0)
previous = 0.0
session_id = data.get("session_id", "")
try:
    for line in open(cost_path + ".cum"):
        sid, value = line.split()
        if sid == session_id:
            previous = float(value)
except FileNotFoundError:
    pass
open(cost_path + ".cum", "a").write("%s %s\n" % (session_id, total))
open(cost_path, "a").write("%.4f\n" % max(total - previous, 0))

open(session_path, "w").write(session_id)
sys.stdout.write(data.get("result") or "")
