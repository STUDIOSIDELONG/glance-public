"""Generate playbook/ for the public release from the live docs. Reads the live tree only.

Everything is copied through scrub(): personal names, handles, local paths, PC specifics and story canon are
removed line by line, and the run fails if any blocked term survives. Names to scrub live in a local,
untracked file (_build/private_terms.txt, one regex per line) so the public build scripts never carry them.
"""
import os, re, sys, shutil

LIVE, OUT = sys.argv[1], sys.argv[2]
HERE = os.path.dirname(os.path.abspath(__file__))
PRIVATE = [l.strip() for l in open(os.path.join(HERE, "private_terms.txt"), encoding="utf-8") if l.strip() and not l.startswith("#")]
PB = os.path.join(OUT, "playbook")

# Replacements first (keep the sentence, lose the detail), then line drops for whole topics that stay private.
REPLACE = [
    (re.compile(r"\b(%s)'s\b" % "|".join(PRIVATE[:1])), "the designer's"),
    (re.compile(r"\b(%s)\b" % "|".join(PRIVATE[:1])), "the designer"),
    (re.compile(r"[A-Za-z]:[\\/]+Users[\\/]+\w+[^\s`\"')|]*"), "<home>"),
    (re.compile(r"\b[CDEF]:[\\/][^\s`\"')|,]*"), "<local path>"),
    (re.compile(r"\bD:\\(?=[\s`)])"), "<recordings>"),
    (re.compile(r"\b/[cdf]/[\w\-./]+"), "<local path>"),
]
DROP_LINE = re.compile(open(os.path.join(HERE, "private_drop.txt"), encoding="utf-8").read().strip())  # local, untracked: story and PC topics
REPLACE.append((re.compile(r"[\w\-]*(%s)[\w\-/.]*" % "|".join(re.escape(t) for t in PRIVATE[1:]), re.I), "<private>"))
BLOCK = re.compile(r"(?i)(%s|@gmail|@[a-z0-9-]+\.(com|net|org)\b|Users[\\/]\w+)" % "|".join(PRIVATE))

def scrub(text: str) -> str:
    out = []
    skip_section = False
    for line in text.splitlines():
        if line.startswith("When the work touches coordinators"):
            skip_section = True
            continue
        if skip_section:
            if line.startswith("## "):
                skip_section = False
            else:
                continue
        if DROP_LINE.search(line):
            continue
        for rx, rep in REPLACE:
            line = rx.sub(rep, line)
        out.append(line)
    return "\n".join(out) + "\n"

def put(rel_src: str, rel_dst: str, transform=None) -> None:
    src = os.path.join(LIVE, rel_src)
    t = open(src, encoding="utf-8").read()
    t = scrub(t)
    if transform:
        t = transform(t)
    dst = os.path.join(PB, rel_dst)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    open(dst, "w", encoding="utf-8", newline="\n").write(t)

if os.path.exists(PB):
    for r, ds, fs in os.walk(PB, topdown=False):
        for f in fs: os.remove(os.path.join(r, f))
        for d in ds: os.rmdir(os.path.join(r, d))

RECORD = ("> Our own working rules for one project, published as a record of how we happened to work. "
          "They are not advice; other people's methods may suit them better. Take what helps and ignore the rest.\n\n")
def as_record(t: str) -> str:
    return RECORD + t

# 1. Working rules (the incidents are written inline, beside each rule).
put("AGENTS.md", "rules/AGENTS.md", as_record)
put("docs/process/BRIEF_HEADER.md", "rules/BRIEF_HEADER.md", as_record)
put("docs/process/COMMITS.md", "rules/COMMITS.md", as_record)
put("docs/process/LEASES.md", "rules/LEASES.md", as_record)
# 4. Single source of truth: the systems chapters of the bible (story chapters stay private).
for ch in ("08_systems_engineering.md", "09_console_and_toggles.md", "11_shared_contracts.md", "12_weight.md"):
    put("docs/bible/" + ch, "bible_example/" + ch)
# 5. Failure log: the two forensic postmortems and one incident write-up.
put("docs/agentic_failure_postmortem.md", "failure_log/agentic_failure_postmortem.md")
put("docs/agentic_success_postmortem.md", "failure_log/agentic_success_postmortem.md")
put("docs/postmortem_ground_material_confusion.md", "failure_log/postmortem_ground_material_confusion.md")
# 3. Voice playtest pipeline: code only. Data, recordings and transcripts never leave the PC.
def env_root(t: str) -> str:
    t = t.replace('DATA_ROOT = Path(r"<local path>")', 'DATA_ROOT = Path(os.environ.get("VOICE_DATA_ROOT", "voice_data"))')
    t = t.replace('OBS_RECORDINGS = Path("<local path>")', 'OBS_RECORDINGS = Path(os.environ.get("VOICE_RECORDINGS", "recordings"))')
    return t
vp = os.path.join(LIVE, "tools/playtest_voice")
for f in sorted(os.listdir(vp)):
    # bleachers.py (AI spectator chatter) is held back: closer to a toy than shared infrastructure.
    if f.endswith((".py", ".gd", ".md")) and f != "bleachers.py":
        put("tools/playtest_voice/" + f, "voice_pipeline/" + f, env_root if f == "common.py" else None)

# Hand-written pages (rules with incidents, switch pattern) go in as written, then face the same check.
# START_HERE is generated below instead: a hand-written overview went stale within days of the first release.
hw = os.path.join(HERE, "handwritten")
for f in sorted(os.listdir(hw)):
    if f != "START_HERE.md":
        shutil.copy2(os.path.join(hw, f), os.path.join(PB, f))

# 6. agents/: the external agent tooling (two-model mailbox bridge, presence log), generalized copies.
# Code goes through the same REPLACE scrub but never through DROP_LINE (dropping a code line silently breaks it);
# a private topic in code fails the build instead. Mailbox contents, notes/, out/, ambassador notes and logs live
# under notes/ in the private tree and are never read here.
AG = os.path.join(OUT, "agents")
if os.path.exists(AG):
    shutil.rmtree(AG)
_N = PRIVATE[0]
def generalize(t: str) -> str:
    t = t.replace("for_" + _N.lower(), "for_designer").replace("FOR_" + _N.upper(), "FOR_DESIGNER")
    return re.sub(r"(?i)\b%s\b" % re.escape(_N), "the designer", t)

def put_code(rel_src: str, rel_dst: str, transform=None) -> None:
    t = generalize(open(os.path.join(LIVE, rel_src), encoding="utf-8").read())
    if transform:
        t = transform(t)
    for rx, rep in REPLACE:
        t = rx.sub(rep, t)
    for i, line in enumerate(t.splitlines(), 1):
        if DROP_LINE.search(line):
            sys.exit(f"private topic in code, fix the transform: {rel_dst}:{i}: {line.strip()[:100]}")
    dst = os.path.join(AG, rel_dst)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    open(dst, "w", encoding="utf-8", newline="\n").write(t)

def put_doc(rel_src: str, rel_dst: str, transform=None) -> None:
    t = scrub(generalize(open(os.path.join(LIVE, rel_src), encoding="utf-8").read()))
    if transform:
        t = transform(t)
    dst = os.path.join(AG, rel_dst)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    open(dst, "w", encoding="utf-8", newline="\n").write(t)

def logs_tx(t: str) -> str:
    # No machine-specific home fallback; the transcript folder is picked by env, any project by default.
    t = re.sub(r', r"[A-Za-z]:\\Users\\[^"]+"', "", t)
    t = t.replace('"*GLANCE*"', 'os.environ.get("BRIDGE_PROJECT_GLOB", "*")')
    return t
def vbs_tx(t: str) -> str:
    return re.sub(r'(?m)^pyw = .*$', 'pyw = "pythonw.exe"  \' from PATH; set a full path if yours is elsewhere', t)
def bridge_doc_tx(t: str) -> str:
    t = re.sub(r"`docs/GPT_GLANCE_INDEX\.md`.*?grep it first\.\n", "", t, flags=re.S)  # private conversation index
    t = re.sub(r"(?m)^- PowerShell \(Codex on Windows\).*\n", "", t)  # the older twin is not published
    return t
def presence_doc_tx(t: str) -> str:
    return t.split("## Tried / saw / still open")[0].rstrip() + "\n"  # dated local test notes stay private

put_code("tools/bridge/mailbox.py", "bridge/mailbox.py")
put_code("tools/bridge/logs.py", "bridge/logs.py", logs_tx)
put_code("tools/bridge/desk.py", "bridge/desk.py")
put_code("tools/bridge/start_desk.vbs", "bridge/start_desk.vbs", vbs_tx)
put_doc("docs/BRIDGE.md", "bridge/BRIDGE.md", bridge_doc_tx)
put_code("tools/presence.py", "presence/presence.py")
put_code("core/dev/presence_log.gd", "presence/presence_log.gd", lambda t: t.replace("canonical", "full"))  # "canon" is a story-topic drop word
put_doc("docs/PRESENCE_LOG.md", "presence/PRESENCE_LOG.md", presence_doc_tx)
open(os.path.join(AG, "README.md"), "w", encoding="utf-8", newline="\n").write(
    "# agents\n\n"
    "External agent tooling we built for our own setup, shared as-is, generated by `_build/playbook.py` from the project's live files. "
    "The files are the source of truth; each one's own header says what it does and why.\n\n"
    "- `bridge/`: a file mailbox between two model families (Claude and GPT), a search over each side's "
    "local transcripts (`logs.py`), and a desk that answers requests through each side's own CLI sign-in "
    "(`desk.py`). Install at `<project>/tools/bridge/`; the mailbox lives in `<project>/notes/agent_mailbox/`, "
    "which should be git-ignored. Read `BRIDGE.md` first.\n"
    "- `presence/`: a log of when the human ran the game and which test toggles were on, so an agent checks "
    "before calling a feature unseen. `presence_log.gd` is a Godot node (it expects a `GameRefs` autoload with "
    "`player_ready`, and a dev console that calls its static `cmd`/`test`); `presence.py` reads the log.\n"
    "- The working rules these tools serve are in `playbook/rules/`.\n")

# START_HERE: an index only, rebuilt every run from what is actually in the release, so it cannot drift from the
# files. Each entry's description is the file's own first heading or docstring line. No rules are copied in here.
import datetime
def first_line(p: str) -> str:
    try:
        for line in open(p, encoding="utf-8"):
            s = line.strip().strip('#"\'/ ').strip()
            if s and not s.startswith(("!", "extends", "Option", "-*-")) and not s.endswith("python3"):
                return s[:110]
    except (OSError, UnicodeDecodeError):
        pass
    return ""
idx = ["# Start here", "",
       "How one designer and many AI agents happened to work on one game, with the incidents behind each habit. "
       "It is a record, not a claim about how anyone should work: other methods may suit you better. Take what "
       "helps and ignore the rest.", "",
       f"Generated {datetime.date.today().isoformat()} by `_build/playbook.py`. This page is an index, not a source: "
       "each file is the source of truth for itself, and the private project's live files are the source of truth "
       "for all of them. If this page and a file disagree, the file wins.", "",
       "Our own agents read `playbook/rules/AGENTS.md`, then the file they are about to touch.", "",
       "| Path | First line |", "|---|---|"]
for top in ("playbook", "agents"):
    for r, ds, fs in sorted(os.walk(os.path.join(OUT, top))):
        ds.sort()
        for f in sorted(fs):
            if f == "START_HERE.md":
                continue
            p = os.path.join(r, f)
            idx.append(f"| `{os.path.relpath(p, OUT).replace(os.sep, '/')}` | {first_line(p).replace('|', '/')} |")
idx += ["", "`addons/glance_commons/`: the Godot systems; `MANIFEST.md` lists them and `SEAMS.md` what is held back."]
open(os.path.join(PB, "START_HERE.md"), "w", encoding="utf-8", newline="\n").write("\n".join(idx) + "\n")

# Fail closed: nothing private may survive anywhere in playbook/ or agents/.
bad = []
for root in (PB, AG):
    for r, _, fs in os.walk(root):
        for f in fs:
            p = os.path.join(r, f)
            for i, line in enumerate(open(p, encoding="utf-8"), 1):
                if BLOCK.search(line) or re.search(r"\b[CDF]:[\\/]", line):
                    bad.append(f"{os.path.relpath(p, OUT)}:{i}: {line.strip()[:100]}")
if bad:
    print("BLOCKED TERMS SURVIVED:\n" + "\n".join(bad[:40]))
    sys.exit(1)
print("playbook ok:", sum(len(fs) for _, _, fs in os.walk(PB)), "files; agents ok:",
      sum(len(fs) for _, _, fs in os.walk(AG)), "files")
