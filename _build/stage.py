"""Build the public-goods staging copy. Reads the live tree, writes ONLY under the staging dir.
Copies (never moves) the dependency-closed candidate set into addons/glance_commons/, rewrites res:// paths,
scrubs personal info, and writes a manifest of what was kept, what was dropped and why."""
import os, re, sys, json, shutil, collections
LIVE, DEPS, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
PKG = "addons/glance_commons"
deps = json.load(open(DEPS))["deps"]
os.chdir(LIVE)

SEED_PREFIX = [
    "core/", "features/ss_outline/", "features/framegame/", "features/fog_wear/",
    "features/dev_test/dither/dither_lib.gdshaderinc", "features/dev_test/dither/dither_relief.gdshaderinc",
    "features/dev_test/dither/dither_space.gdshaderinc", "features/dev_test/dither/dither_sky.gdshaderinc",
    "scripts/env/sweep_mesh.gd", "scripts/env/age_dither.gd", "shaders/age_dither.gdshader",
    "scripts/grid_depth_style.gd", "shaders/brick_surface.gdshader", "shaders/grid_surface.gdshader",
    "scripts/physics/", "scripts/resources/collision_body_bounds.gd",
    "shaders/outline_edge_hull.gdshader", "shaders/outline_seam",
    "addons/path_midpoint/", "features/frame_debugger/", "enemies/shared/enemy_knockback.gd", "scripts/env/sludge_river.gdshader",
]
# Production by name even when dependency-closed: entity profiles, weapon/character-specific layers, game palettes.
EXCLUDE = re.compile(r"(framegame_(driller|pelter|turtle|bag)_profile|framegame_lance_|framegame_parry_pose|framegame_backdash_pose"
                     r"|framegame_guard|framegame_intent_pose|framegame_eye_lift|framegame_haunted_hover|core/palette/|core/dev/dev_tests"
                     r"|enemy_ragdoll|\.uid$|\.import$|\.tscn$|\.tres$)")
EXCLUDE_WHY = {}

def all_files():
    out = []
    for p in SEED_PREFIX:
        if os.path.isdir(p):
            for r, _, fs in os.walk(p):
                for f in fs: out.append(os.path.join(r, f).replace("\\", "/"))
        elif os.path.exists(p): out.append(p)
        else:
            for r, _, fs in os.walk(os.path.dirname(p)):
                for f in fs:
                    q = os.path.join(r, f).replace("\\", "/")
                    if q.startswith(p): out.append(q)
    return sorted(set(out))

cand = [f for f in all_files() if not EXCLUDE.search(f)]
for f in all_files():
    if EXCLUDE.search(f) and not f.endswith((".uid", ".import")): EXCLUDE_WHY[f] = "production by name (entity profile, weapon layer, game palette or scene)"
keep = set(cand)

def norm(x):  # a dep may name a folder or a file without extension
    return x.rstrip("/")
def dep_ok(x):
    x = norm(x)
    if x in keep or x == "frame_captures": return True
    if x.endswith(("/", "...")) : return False
    return any(k.startswith(x + "/") for k in keep) and False
changed = True
dropped = {}
while changed:
    changed = False
    for f in sorted(keep):
        bad = [x for x in deps.get(f, []) if norm(x) != f and not dep_ok(x)]
        if bad:
            keep.discard(f); dropped[f] = bad; changed = True

# copy + rewrite
pkg_root = os.path.join(OUT, PKG)
if os.path.exists(pkg_root): shutil.rmtree(pkg_root)
scrub = collections.Counter()
# Personal terms live in a local, untracked file (one per line; the first is the designer's name).
_TERMS = [l.strip() for l in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "private_terms.txt"),
          encoding="utf-8") if l.strip() and not l.startswith("#")]
NAME = re.compile(r"\b%s('s)?\b" % re.escape(_TERMS[0]))
USERPATH = re.compile(r"[A-Za-z]:[/\\]+Users[/\\]+\w+[^\s\"')]*")
def rewrite(t):
    def sub(m):
        p = m.group(1)
        return f"res://{PKG}/{p}" if norm(p) in keep or p.rstrip("/") in {os.path.dirname(k) for k in keep} else m.group(0)
    t = re.sub(r"res://([\w/\.\-]+)", sub, t)
    n1 = len(NAME.findall(t)); t = NAME.sub(lambda m: "the designer's" if m.group(1) else "the designer", t)
    n2 = len(USERPATH.findall(t)); t = USERPATH.sub("<local path>", t)
    for term in _TERMS[1:]:  # handles and character-model names: never in the public copy
        t = re.sub(r"(?i)\b%s('s)?\b" % re.escape(term), lambda m: "a character's" if m.group(1) else "a character", t)
    return t, n1, n2
for f in sorted(keep):
    dst = os.path.join(pkg_root, f)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    try:
        # surrogateescape: a stray non-UTF-8 byte in a comment must not skip the scrub (it once copied a file raw)
        t = open(f, encoding="utf-8", errors="surrogateescape").read()
        t, n1, n2 = rewrite(t)
        scrub["name"] += n1; scrub["path"] += n2
        open(dst, "w", encoding="utf-8", errors="surrogateescape", newline="").write(t)
    except OSError:
        shutil.copy2(f, dst)

json.dump({"kept": sorted(keep), "dropped_for_coupling": dropped, "excluded_by_name": EXCLUDE_WHY, "scrub": scrub},
          open(os.path.join(OUT, "manifest.json"), "w"), indent=1)
print("kept", len(keep), "| dropped for coupling", len(dropped), "| excluded by name", len(EXCLUDE_WHY), "| scrubbed", dict(scrub))
for f, b in sorted(dropped.items()): print("  DROP", f, "->", ", ".join(b)[:200])
