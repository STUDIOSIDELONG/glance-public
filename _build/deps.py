"""Dependency + coupling survey for the public/production split. Read-only on the live tree."""
import os, re, sys, json, subprocess, collections
ROOT = sys.argv[1]
os.chdir(ROOT)
files = subprocess.run(["git", "ls-files", "-co", "--exclude-standard"], capture_output=True, text=True, encoding="utf-8").stdout.splitlines()
src = [f for f in files if f.endswith((".gd", ".gdshader", ".gdshaderinc", ".tscn", ".tres")) and not f.startswith(("tools/", "tmp/", "_quarantine/", "external_testenv/", "logs/", "docs/"))]
# class_name map
cls = {}
for f in src:
    if f.endswith(".gd"):
        try: t = open(f, encoding="utf-8", errors="ignore").read()
        except: continue
        m = re.search(r"^class_name\s+(\w+)", t, re.M)
        if m: cls[m.group(1)] = f
autoloads = {}
for line in open("project.godot", encoding="utf-8"):
    m = re.match(r'(\w+)="\*?res://([^"]+)"', line)
    if m and line.strip() and not line.startswith("config"):
        autoloads[m.group(1)] = m.group(2)
res_re = re.compile(r'res://([\w/\.\-]+)')
word_re = re.compile(r'\b([A-Z]\w+)\b')
deps = collections.defaultdict(set)
for f in src:
    try: t = open(f, encoding="utf-8", errors="ignore").read()
    except: continue
    for p in res_re.findall(re.sub(r"#.*", "", t) if f.endswith(".gd") else t):
        deps[f].add(p)
    if f.endswith(".gd"):
        body = re.sub(r'"[^"\n]*"', '', re.sub(r'#.*', '', t))
        for w in set(word_re.findall(body)):
            if w in cls and cls[w] != f: deps[f].add(cls[w])
            if w in autoloads and autoloads[w] != f: deps[f].add(autoloads[w])
json.dump({"deps": {k: sorted(v) for k, v in deps.items()}, "cls": cls, "autoloads": autoloads}, open(sys.argv[2], "w"), indent=0)
print(len(src), "source files;", len(cls), "class_names;", len(autoloads), "autoloads")
