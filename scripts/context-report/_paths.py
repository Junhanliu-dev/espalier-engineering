"""Where the seed scripts read from. Nothing is hard-coded: the project and
its transcript directory come from the command line or the environment."""
import os
import re
import sys

USAGE = """usage: python3 {script} REPO_DIR [TRANSCRIPTS_DIR]

  REPO_DIR         absolute path of the project whose sessions are mined
                   (or set CONTEXT_REPORT_REPO)
  TRANSCRIPTS_DIR  that project's Claude Code transcript directory
                   (or set CONTEXT_REPORT_ROOT; default: ~/.claude/projects/
                   plus REPO_DIR with every non-alphanumeric character as '-')
"""


def resolve():
    """Returns (ROOT, REPO): the transcript directory and the project path,
    no trailing slash. Exits with the usage text when the project is unset."""
    usage = USAGE.format(script=os.path.basename(sys.argv[0]))
    args = sys.argv[1:]
    if args and args[0] in ("-h", "--help"):
        print(usage)
        sys.exit(0)
    repo = args[0] if args else os.environ.get("CONTEXT_REPORT_REPO", "")
    if not repo:
        sys.exit(usage + "\nerror: REPO_DIR is not set (argument 1 or CONTEXT_REPORT_REPO)")
    if not os.path.isabs(repo):
        sys.exit(usage + "\nerror: REPO_DIR must be an absolute path: " + repo)
    repo = repo.rstrip("/")
    root = args[1] if len(args) > 1 else os.environ.get("CONTEXT_REPORT_ROOT", "")
    if not root:
        root = os.path.join(os.path.expanduser("~/.claude/projects"),
                            re.sub(r"[^A-Za-z0-9]", "-", repo))
    if not os.path.isdir(root):
        sys.exit("error: transcript directory not found: " + root
                 + "\n(pass it as argument 2 or set CONTEXT_REPORT_ROOT)")
    return root, repo
