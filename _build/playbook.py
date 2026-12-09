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

# 1. Working rules (the incidents are written inline, beside each rule).
put("AGENTS.md", "rules/AGENTS.md")
put("docs/process/BRIEF_HEADER.md", "rules/BRIEF_HEADER.md")
put("docs/process/COMMITS.md", "rules/COMMITS.md")
put("docs/process/LEASES.md", "rules/LEASES.md")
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
    if f.endswith((".py", ".gd", ".md")):
        put("tools/playtest_voice/" + f, "voice_pipeline/" + f, env_root if f == "common.py" else None)

# Hand-written pages (START_HERE, rules with incidents, switch pattern) go in as written, then face the same check.
hw = os.path.join(HERE, "handwritten")
for f in sorted(os.listdir(hw)):
    shutil.copy2(os.path.join(hw, f), os.path.join(PB, f))

# Fail closed: nothing private may survive anywhere in playbook/.
bad = []
for r, _, fs in os.walk(PB):
    for f in fs:
        p = os.path.join(r, f)
        for i, line in enumerate(open(p, encoding="utf-8"), 1):
            if BLOCK.search(line) or re.search(r"\b[CDF]:[\\/]", line):
                bad.append(f"{os.path.relpath(p, OUT)}:{i}: {line.strip()[:100]}")
if bad:
    print("BLOCKED TERMS SURVIVED:\n" + "\n".join(bad[:40]))
    sys.exit(1)
print("playbook ok:", sum(len(fs) for _, _, fs in os.walk(PB)), "files")
