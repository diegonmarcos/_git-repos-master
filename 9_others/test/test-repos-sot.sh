#!/usr/bin/env bash
# #1073/#1295/#1301 tester for the ONE master source 0_registry/projects-repos.json (-> 0_registry/repos.json, 0_registry/repos-github.json,
# README.md, A0_repos-tree/*, A1_repos-tree-folders/* via the one generator 0_registry/gen-registry.js), 0_registry/clone.sh, 0_registry/repos-sot.js.
# Also: the repo root holds only the allow-listed entries (no SoT, no script, no symlink).
# Fails on: registry/link drift, a pending_creation repo being cloned or linked,
# a missing reorganisation entry, a subset/copy guard that does not bite.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; fail=1; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

node "$ROOT/0_registry/repos-sot.js" check "$ROOT/0_registry/repos.json" >/dev/null 2>&1 && ok "registry consistent, links match" || { bad "repos-sot.js check"; node "$ROOT/0_registry/repos-sot.js" check; }
node "$ROOT/0_registry/repos-sot.js" check >/dev/null 2>&1 && ok "projects-repos.json valid; repos.json, repos-github.json, README.md, A0_repos-tree/*, A1_repos-tree-folders/* equal a fresh render byte-for-byte" || { bad "repos-sot.js check (full)"; node "$ROOT/0_registry/repos-sot.js" check; }
if python3 -c 'import jsonschema' 2>/dev/null; then
  python3 - "$ROOT" <<'PY' && ok "projects-repos.json valid against projects-repos.schema.json (python jsonschema, draft 2020-12)" || bad "projects-repos.json fails projects-repos.schema.json (python jsonschema)"
import json, sys, jsonschema
r = sys.argv[1]; s = json.load(open(r + '/0_registry/projects-repos.schema.json')); d = json.load(open(r + '/0_registry/projects-repos.json'))
jsonschema.Draft202012Validator.check_schema(s); e = list(jsonschema.Draft202012Validator(s).iter_errors(d))
for x in e[:10]: print(list(x.path), x.message)
sys.exit(1 if e else 0)
PY
fi
# the generated files say so and point at the source
for f in 0_registry/repos.json 0_registry/repos-github.json README.md A0_repos-tree/dist/repos-tree.json A1_repos-tree-folders/dist/repo-folders-tree.json A1_repos-tree-folders/dist/repo-folders-tree.md; do grep -q 'projects-repos.json' "$ROOT/$f" && ok "$f names its source projects-repos.json" || bad "$f does not name projects-repos.json"; done
# #1301 the old separate sources/generators are gone; the folder data has no second home
for f in repos.v3.json repos.v3.schema.json gen-repos-tree.js gen-repo-folders-tree.js; do [ -e "$ROOT/$f" ] && bad "$f still present (superseded by projects-repos.json / gen-registry.js)" || ok "$f gone"; done
node -e 'const M=require(process.argv[1]+"/0_registry/registry-model.js"),s=M.load(),n=[s.root];const w=x=>{if(x.hub)n.push(x.hub);(x.children||[]).forEach(c=>c.kind==="repo"?n.push(c):w(c))};s.tree.forEach(w);
const pub=n.filter(r=>r.visibility==="public"),t=pub.filter(r=>r.tree);if(n.some(r=>r.visibility!=="public"&&r.tree)||t.length<pub.length*0.9)process.exit(1)' "$ROOT" && ok "folder trees live in projects-repos.json (public repos have tree, private repos none)" || bad "folder trees missing from the master or a private repo has one"
grep -q 'DO NOT EDIT' "$ROOT/README.md" && ok "README.md carries the DO NOT EDIT banner" || bad "README.md lacks the DO NOT EDIT banner"

# #1295 the README / compat guards bite: a scratch copy is clean, then each mutation fails `check`
SRCS="repos-sot.js registry-model.js gen-registry.js sync-consumers.js render-repos-tree.js render-folders-tree.js refresh-folders-tree.js projects-repos.json projects-repos.schema.json repos.json repos-github.json"
gmk() { rm -rf "$T/g"; mkdir -p "$T/g/9_others" "$T/g/0_registry"; cp -r "$ROOT/9_others/templates" "$T/g/9_others/"; for f in $SRCS; do cp "$ROOT/0_registry/$f" "$T/g/0_registry/"; done; cp "$ROOT/README.md" "$T/g/"
  cp -a "$ROOT/A0_repos-tree" "$ROOT/A1_repos-tree-folders" "$ROOT"/[1-9].* "$T/g/"; }
jmut() { node -e 'const M=require(process.argv[1]+"/0_registry/registry-model.js"),fs=require("fs"),j=M.load();'"$1"';fs.writeFileSync(M.SRC,M.serialize(j))' "$T/g"; }
gchk() { node "$T/g/0_registry/repos-sot.js" check >/dev/null 2>&1; }
gmk; gchk && ok "README guard: scratch copy is clean" || { bad "README guard: scratch copy not clean"; node "$T/g/0_registry/repos-sot.js" check | head -5; }
gmk; sed -i '0,/repositories/s/repositories/repos/' "$T/g/README.md"; gchk && bad "hand-edited README.md accepted" || ok "hand-edited README.md (one word) fails the check"
gmk; printf ' ' >> "$T/g/README.md"; gchk && bad "README.md with one trailing byte accepted" || ok "README.md one byte off fails the check (byte-for-byte)"
gmk; sed -i 's/^## Clone depth$/## Clone Depth/' "$T/g/9_others/templates/README.md.tpl"; gchk && bad "template edit without re-render accepted" || ok "template edited, README not re-rendered: fails"
gmk; jmut 'j.tree[0].children[0].description+=" x"'; gchk && bad "master edit without re-render accepted" || ok "projects-repos.json edited, outputs not re-rendered: fails"
gmk; jmut 'j.tree[0].children[0].description+=" x"'; (cd "$T/g" && node 0_registry/gen-registry.js >/dev/null); gchk && ok "master edit + re-render passes" || bad "master edit + re-render still fails"
gmk; jmut 'j.root.tree.entries.pop()'; gchk && bad "master folder tree edited without re-render accepted" || ok "a repo tree in projects-repos.json edited, A1_repos-tree-folders not re-rendered: fails"
gmk; jmut 'j.root.tree.entries.pop()'; (cd "$T/g" && node 0_registry/gen-registry.js >/dev/null); gchk && ok "master tree edit + re-render passes" || bad "master tree edit + re-render still fails"
gmk; sed -i '0,/"status": "ok"/s//"status": "unreadable"/' "$T/g/A1_repos-tree-folders/dist/repo-folders-tree.json"; gchk && bad "hand-edited repo-folders-tree.json accepted" || ok "hand-edited A1_repos-tree-folders/dist/repo-folders-tree.json fails the check"
gmk; echo x >> "$T/g/A1_repos-tree-folders/dist/repo-folders-tree.md"; gchk && bad "hand-edited repo-folders-tree.md accepted" || ok "hand-edited A1_repos-tree-folders/dist/repo-folders-tree.md fails the check"
gmk; echo x >> "$T/g/A0_repos-tree/dist/repos-tree.xml"; gchk && bad "hand-edited repos-tree.xml accepted" || ok "hand-edited A0_repos-tree/dist/repos-tree.xml fails the check"
gmk; jmut 'const p=j.tree[0].children[1].children.find(x=>x.kind==="subcategory"&&x.name==="Pvt");p.children[0].children[0].tree=j.root.tree'; gchk && bad "private repo with a folder tree accepted" || ok "a PRIVATE repo carrying a folder tree in the master fails"
gmk; jmut 'let e=j.root.tree.entries.find(x=>x.children&&x.children.some(c=>c.children&&c.children.some(d=>d.children)));const c=e.children.find(c=>c.children&&c.children.some(d=>d.children)),d=c.children.find(d=>d.children);d.children.push({name:"deep",type:"dir",children:[{name:"x",type:"file"}]})'; gchk && bad "tree deeper than max_depth accepted" || ok "a tree entry deeper than folders.max_depth fails"
gmk; rm "$T/g/A1_repos-tree-folders/dist/repo-folders-tree.html"; gchk && bad "missing rendered repo-folders-tree.html accepted" || ok "a missing rendered file (A1_repos-tree-folders/dist/repo-folders-tree.html) fails"
gmk; sed -i 's/"private": true/"private": false/' "$T/g/0_registry/repos.json"; gchk && bad "hand-edited repos.json accepted" || ok "hand-edited repos.json fails the check"
gmk; sed -i '0,/"visibility": "private"/s//"visibility": "public"/' "$T/g/0_registry/repos-github.json"; gchk && bad "hand-edited repos-github.json accepted" || ok "hand-edited repos-github.json fails the check"
gmk; sed -i '0,/"code": "1.1"/s//"code": "1.9"/' "$T/g/0_registry/projects-repos.json"; gchk && bad "non-positional code accepted" || ok "a non-positional code in projects-repos.json fails"
gmk; sed -i '0,/"kind": "family"/s//"kind": "famly"/' "$T/g/0_registry/projects-repos.json"; gchk && bad "schema violation accepted" || ok "a schema violation (bad kind) fails"
# Cloudy 1.1 shape: 4 families, sub-families nested one level (C3 > DB, Docs; Linux > Containers, Desktop User)
gmk; node -e 'const j=require(process.argv[1]+"/0_registry/registry-model.js").load(),p=j.tree[0].children.find(x=>x.code==="1.1"),n=x=>x.map(f=>f.name+(f.children.some(c=>c.kind==="family")?"["+n(f.children.filter(c=>c.kind==="family"))+"]":"")).join(",");const s=n(p.children);if(s!=="Android,C3[DB,Docs],Linux[Linux Containers,Linux Desktop User],WebApps")process.exit(1)' "$T/g" && ok "Cloudy has 4 families with nested sub-families" || bad "Cloudy outline is not Android, C3[DB,Docs], Linux[Containers,Desktop User], WebApps"
gmk; jmut 'const c3=j.tree[0].children.find(x=>x.code==="1.1").children[1],db=c3.children[1];db.children[0]={code:"1.1.2.2.1",kind:"family",name:"Deep",label:"Deep",description:"",children:[db.children[0]]}'; (cd "$T/g" && node 0_registry/gen-registry.js >/dev/null 2>&1); gchk && bad "a third family level accepted" || ok "families nest one level only (sub-sub-family fails)"
gmk; jmut 'const z=j.tree[1].children.find(x=>x.code==="2.2").children[0];z.content.repo="no-such-repo"'; gchk && bad "content family pointing at an unknown repo accepted" || ok "a content family must reference a repo in the tree"
gmk; sed -i 's/"farm": "4.HardTech"/"farm": "9.DeepSc"/' "$T/g/0_registry/projects-repos.json"; gchk && bad "farm folder not named after its code accepted" || ok "a top farm folder not prefixed by its node code fails"
gmk; jmut 'j.tree[1].hub.visibility="private"'; gchk && bad "private hub accepted" || ok "a private hub fails (hub always public)"

node "$ROOT/0_registry/repos-sot.js" check-hubs >/dev/null 2>&1 && ok "hub hierarchy sound (no cycles, no public->private hub)" || { bad "repos-sot.js check-hubs"; node "$ROOT/0_registry/repos-sot.js" check-hubs; }
# live drift (needs gh): node repos-sot.js check-hubs --remote

# reorganisations are declared
node -e '
const r=require(process.argv[1]); const by=n=>r.repos.find(x=>x.name===n); let e=[];
for (const n of ["cloudy-h-webapps-mob","z-archived_cloud-me-pvt-containers"]) { const x=by(n); if(!x) e.push(n+" missing"); else if(x.status==="pending_creation") e.push(n+" still pending_creation although the repo exists"); }
if (r.repos.some(x=>x.name==="cloud-mobile")) e.push("cloud-mobile is a repo entry");
if (!(r.renames||[]).some(x=>x.from==="cloud-mobile"&&x.to==="cloud-superapp")) e.push("rename cloud-mobile->cloud-superapp missing");
const f=by("front-diegonmarcos"); if(!f) e.push("front-diegonmarcos missing");
for (const p of ((f&&f.parts)||[])) if (p.status==="split" && !by(p.path)) e.push("front-diegonmarcos part "+p.name+" split into unregistered "+p.path);
if (r.repos.some(x=>/^DuckPeng/.test(x.name))) e.push("DuckPeng hub is still declared (#2520 removed it)");
const pj=by("Projects-___"); if(!pj||!pj.url.includes("/Projects-___.git")||!["front","Projects","Projects___"].every(o=>(pj.renamed_from||[]).includes(o))) e.push("Projects-___ (renamed from front, Projects) missing or wrong url");
for (const h of ["cloud","cloud-me-pub","cloud-me-pvt","cloud-me-pub-profiles","Projects","CG","Fin-CM","DeepSc","lecole-42"]) { const f=h==="cloud"?"cloudy-___":h==="Fin-CM"?"Capital-___":h==="DeepSc"?"HardTech-___":h+"-___", x=by(f), mid=h==="lecole-42"?[]:h==="cloud"?["cloud___","cloud-___"]:h==="Fin-CM"?["Fin-CM___","Fin-CM-___","Fin-___"]:h==="DeepSc"?["DeepSc___","DeepSc-___"]:[h+"___"]; for (const o of [h,...mid]) { if(by(o)) e.push(o+" is still a live entry (hub is "+f+")"); if(!(r.renames||[]).some(y=>y.from===o&&(y.to===f||(r.renames||[]).some(z=>z.from===y.to&&z.to===f)))) e.push("rename "+o+"->"+f+" missing"); if(r.consumers.some(c=>c.repo===o)) e.push("consumer still named "+o); } if(!x||!x.url.endsWith("/"+f+".git")||![h,...mid].every(o=>(x.renamed_from||[]).includes(o))) e.push(f+" missing, wrong url or incomplete renamed_from"); }
if (e.length) { console.error(e.join("\n")); process.exit(1); }' "$ROOT/0_registry/repos.json" && ok "webapps/me-containers registered (repo exists), cloud-superapp rename, #1072 placeholders" || bad "reorganisation entries"

# clone.sh skips pending entries: a mini registry with one live (local bare repo) and one pending
mkdir -p "$T/idx/0_registry" "$T/base" "$T/src"
git init -q --bare "$T/src/live.git"
cp "$ROOT/0_registry/clone.sh" "$ROOT/0_registry/repos-sot.js" "$T/idx/0_registry/"
cat > "$T/idx/0_registry/repos.json" <<JSON
{"_schema":"cloud-repos/v1","shared_store_dir":"cloud-shared-store","farms":{"01.A":"x"},"repos":[
 {"name":"live","farm":"01.A/b","url":"$T/src/live.git","private":false},
 {"name":"nope","farm":"01.A/b","url":"$T/src/does-not-exist.git","private":false,"status":"pending_creation"}]}
JSON
out="$(cd "$T/idx" && CLOUD_GIT_BASE="$T/base" ./0_registry/clone.sh --all 2>&1)"; rc=$?
[ $rc -eq 0 ] && ok "--all exits 0 with a pending entry" || bad "--all rc=$rc: $out"
[ -d "$T/base/live/.git" ] && [ "$(readlink "$T/idx/01.A/b/live")" = ../../../live ] && ok "live repo cloned + linked at its nested farm (../../../live)" || bad "live repo not cloned/linked"
[ ! -e "$T/base/nope" ] && [ ! -L "$T/idx/01.A/b/nope" ] && ok "pending repo: no clone, no link" || bad "pending repo was cloned or linked"
echo "$out" | grep -q 'pending_creation' && ok "pending repo reported as skipped" || bad "no skip message"
(cd "$T/idx" && CLOUD_GIT_BASE="$T/base" ./0_registry/clone.sh nope >/dev/null 2>&1) && [ ! -e "$T/base/nope" ] && ok "explicit clone of a pending repo is a no-op" || bad "explicit pending clone"
(cd "$T/idx" && CLOUD_GIT_BASE="$T/base" ./0_registry/clone.sh --relink >/dev/null 2>&1; [ ! -L 01.A/b/nope ]) && ok "--relink skips pending" || bad "--relink linked a pending repo"
(cd "$T/idx" && ./0_registry/clone.sh --list 2>&1 | grep -q 'nope.*pending_creation') && ok "--list shows pending" || bad "--list"
ln -s ../../../nope "$T/idx/01.A/b/nope"
node "$T/idx/0_registry/repos-sot.js" check "$T/idx/0_registry/repos.json" >/dev/null 2>&1 && bad "check did not flag a link for a pending repo" || ok "check flags a link for a pending repo"

# default clone depth is 1; --full / CLONE_DEPTH=0 is the opt-out (file:// because git ignores --depth for plain local paths)
git init -q "$T/w" && ( cd "$T/w" && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m one && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m two )
cat > "$T/idx/0_registry/repos.json" <<JSON
{"_schema":"cloud-repos/v1","shared_store_dir":"cloud-shared-store","farms":{"01.A":"x"},"repos":[
 {"name":"d1","farm":"01.A","url":"file://$T/w","private":false},
 {"name":"d2","farm":"01.A","url":"file://$T/w","private":false},
 {"name":"d3","farm":"01.A","url":"file://$T/w","private":false}]}
JSON
(cd "$T/idx" && CLOUD_GIT_BASE="$T/dbase" ./0_registry/clone.sh d1 >/dev/null 2>&1; CLOUD_GIT_BASE="$T/dbase" ./0_registry/clone.sh --full d2 >/dev/null 2>&1; CLONE_DEPTH=0 CLOUD_GIT_BASE="$T/dbase" ./0_registry/clone.sh d3 >/dev/null 2>&1)
[ "$(git -C "$T/dbase/d1" rev-list --count HEAD 2>/dev/null)" = 1 ] && [ "$(git -C "$T/dbase/d1" rev-parse --is-shallow-repository)" = true ] && ok "default clone is --depth 1" || bad "default clone is not depth 1"
[ "$(git -C "$T/dbase/d2" rev-list --count HEAD 2>/dev/null)" = 2 ] && ok "--full clones full history" || bad "--full not full"
[ "$(git -C "$T/dbase/d3" rev-list --count HEAD 2>/dev/null)" = 2 ] && ok "CLONE_DEPTH=0 clones full history" || bad "CLONE_DEPTH=0 not full"
# hub clone scripts (siblings of this repo, when present) carry the same default
for h in "$ROOT"/../*-___; do [ -f "$h/clone.sh" ] || continue
  grep -q 'CLONE_DEPTH="${CLONE_DEPTH:-1}"' "$h/clone.sh" && grep -q -- '--shallow-submodules' "$h/clone.sh" && ok "$(basename "$h")/clone.sh defaults to depth 1" || bad "$(basename "$h")/clone.sh lacks the depth-1 default"
done

# hub clone.sh files are rendered from the one template (skipped when no hub sibling exists)
mkdir -p "$T/hubs/cloudy-___"; cp "$ROOT"/../cloudy-___/clone.sh "$T/hubs/cloudy-___/" 2>/dev/null
if [ -f "$T/hubs/cloudy-___/clone.sh" ]; then
  node "$ROOT/0_registry/repos-sot.js" sync-hub-scripts "$T/hubs" >/dev/null 2>&1; node "$ROOT/0_registry/repos-sot.js" check-hub-scripts "$T/hubs" >/dev/null 2>&1 && ok "hub clone.sh sync renders the template" || bad "hub clone.sh sync"
  echo "# drift" >> "$T/hubs/cloudy-___/clone.sh"; node "$ROOT/0_registry/repos-sot.js" check-hub-scripts "$T/hubs" >/dev/null 2>&1 && bad "edited hub clone.sh accepted" || ok "edited hub clone.sh fails the check"
fi
node "$ROOT/0_registry/repos-sot.js" check-hub-scripts >/dev/null 2>&1 && ok "sibling hub clone.sh files match the template" || bad "sibling hub clone.sh drift"

# subset guard bites
cat > "$T/sub.json" <<'JSON'
{"repos":[{"name":"cloudy-t-infra","url":"git@github.com:diegonmarcos/WRONG.git","private":false},{"name":"cloud-mobile","url":"x","private":false}]}
JSON
node "$ROOT/0_registry/repos-sot.js" check-subset "$T/sub.json" >/dev/null 2>&1 && bad "subset guard accepted drift" || ok "subset guard fails on wrong url / old name"
node -e 'const r=require(process.argv[1]);require("fs").writeFileSync(process.argv[2],JSON.stringify({repos:r.repos.filter(x=>x.group==="a_cloud")}))' "$ROOT/0_registry/repos.json" "$T/good.json"
node "$ROOT/0_registry/repos-sot.js" check-subset "$T/good.json" >/dev/null 2>&1 && ok "a faithful subset passes" || bad "faithful subset rejected"
cp "$ROOT/0_registry/repos.json" "$T/copy.json"; node "$ROOT/0_registry/repos-sot.js" copy-of "$T/copy.json" >/dev/null 2>&1 && ok "byte copy passes" || bad "byte copy"
echo " " >> "$T/copy.json"; node "$ROOT/0_registry/repos-sot.js" copy-of "$T/copy.json" >/dev/null 2>&1 && bad "edited copy accepted" || ok "edited copy fails"

# #1291 farm guards: numbered hub folders, nesting by the hub chain, Archived/Others rules, no legacy group dirs
farm_mut() { # $1 = label, $2 = node expression mutating r (the registry)
  rm -rf "$T/fm"; mkdir -p "$T/fm/0_registry"; cp "$ROOT/0_registry/repos-sot.js" "$T/fm/0_registry/"; cp -a "$ROOT"/[1-9].* "$T/fm/"
  node -e 'const fs=require("fs"),r=JSON.parse(fs.readFileSync(process.argv[1]));const by=n=>r.repos.find(x=>x.name===n);'"$2"';fs.writeFileSync(process.argv[2],JSON.stringify(r))' "$ROOT/0_registry/repos.json" "$T/fm/0_registry/repos.json"
  node "$T/fm/0_registry/repos-sot.js" check "$T/fm/0_registry/repos.json" >/dev/null 2>&1 && bad "farm mutation accepted: $1" || ok "farm mutation caught: $1"; }
rm -rf "$T/fm"; mkdir -p "$T/fm/0_registry"; cp "$ROOT/0_registry/repos-sot.js" "$ROOT/0_registry/repos.json" "$T/fm/0_registry/"; cp -a "$ROOT"/[1-9].* "$T/fm/"
node "$T/fm/0_registry/repos-sot.js" check "$T/fm/0_registry/repos.json" >/dev/null 2>&1 && ok "farm copy is clean" || bad "farm copy not clean"
farm_mut "z-archived_* outside 8.Archived" 'by("z-archived_front-data").farm="6.Projects"'
farm_mut "7.Others repo with a hub" 'by("front-diegonmarcos").hub="Projects-___"'
farm_mut "member two folders below its hub" 'by("cloud-me-pvt-notes").farm="1.2.Cloud-me/Pvt/x"'
farm_mut "farm top folder not declared" 'delete r.farms["4.HardTech"]'
farm_mut "farm top folder not <code>.<Name>" 'r.farms["DeepSc"]=r.farms["4.HardTech"]'
farm_mut "entry without farm" 'delete by("CG-unity").farm'
farm_mut "link moved off its farm" 'by("CG-unity").farm="2.CG/Sub"'
rm -rf "$T/fm"; mkdir -p "$T/fm/a_cloud" "$T/fm/0_registry"; cp "$ROOT/0_registry/repos-sot.js" "$ROOT/0_registry/repos.json" "$T/fm/0_registry/"; cp -a "$ROOT"/[1-9].* "$T/fm/"
node "$T/fm/0_registry/repos-sot.js" check "$T/fm/0_registry/repos.json" >/dev/null 2>&1 && bad "legacy group folder a_cloud/ accepted" || ok "legacy group folder a_cloud/ fails the check"
for d in 2_vault a_cloud b_projects c_gh d_lecole; do [ -e "$ROOT/$d" ] && bad "legacy farm folder $d/ still present"; done

# no git filters: this repo is plain metadata (GitSync treats in-tree attributes/filters as premium, #1284)
no_filters() {  # $1 = repo dir; prints offenders, returns 1 if any
  local d="$1" out=""
  out+=$(git -C "$d" ls-files | grep -E '(^|/)\.gitattributes$|(^|/)\.lfsconfig$' | sed 's/^/in-tree: /')
  out+=$(grep -nE '(^|[[:space:]])filter=' "$d/.gitattributes_ours" 2>/dev/null | sed 's/^/filter attr: /')
  out+=$(git -C "$d" config --local --get-regexp '^filter\.' 2>/dev/null | sed 's/^/local filter config: /')
  [ -z "$out" ] || { echo "$out"; return 1; }
}
off=$(no_filters "$ROOT") && ok "no git filters (no in-tree .gitattributes/.lfsconfig, no filter= attribute, no local filter.* config)" || bad "git filters present: $off"
F="$T/filtrepo"; git init -q "$F"; cp "$ROOT/.gitattributes_ours" "$F/"; echo '*.bin filter=lfs' >> "$F/.gitattributes_ours"
no_filters "$F" >/dev/null && bad "a filter= attribute was accepted" || ok "a filter= attribute fails the guard"
F2="$T/filtrepo2"; git init -q "$F2"; echo '* text=auto' > "$F2/.gitattributes"; git -C "$F2" add .gitattributes
no_filters "$F2" >/dev/null && bad "an in-tree .gitattributes was accepted" || ok "an in-tree .gitattributes fails the guard"

# #1317 `self`: the index repo is declared for readers, never as a repos[] entry
node -e 'const r=require(process.argv[1]);process.exit(r.self&&r.self.name==="_git-repos-master"&&r.self.renamed_from.includes("git-repos-master")&&!r.repos.some(x=>x.name===r.self.name)?0:1)' "$ROOT/0_registry/repos.json" && ok "repos.json carries self (_git-repos-master, renamed_from git-repos-master), not in repos[]" || bad "self entry missing or in repos[]"
rm -rf "$T/sf"; mkdir -p "$T/sf/0_registry"; cp "$ROOT/0_registry/repos-sot.js" "$ROOT/0_registry/repos.json" "$T/sf/0_registry/"; cp -a "$ROOT"/[1-9].* "$T/sf/"
node -e 'const fs=require("fs"),f=process.argv[1];const r=JSON.parse(fs.readFileSync(f));r.repos.push({name:r.self.name,farm:r.repos[0].farm,url:r.self.url,private:false});fs.writeFileSync(f,JSON.stringify(r,null,2))' "$T/sf/0_registry/repos.json"
node "$T/sf/0_registry/repos-sot.js" check "$T/sf/0_registry/repos.json" >/dev/null 2>&1 && bad "self as a repos[] entry accepted" || ok "self as a repos[] entry fails the check"

# Dataview reserved words (GROUP BY, WHERE, SORT, FLATTEN, LIMIT, FROM, AS ...) cannot be bare fields in the generated query:
# `TABLE group, ...` failed to parse in Obsidian. A field named like a keyword is read as row["<field>"].
dv_ok() { awk '/^```dataview/{f=1;next} /^```/{f=0} f' "$1" | grep -qiwE '(^TABLE|,|^SORT)[[:space:]]*(group|where|sort|flatten|limit|from|as|table|list|task)([[:space:]]*,|[[:space:]]+(ASC|DESC)|[[:space:]]*$)' && return 1 || return 0; }
dv_ok "$ROOT/A0_repos-tree/dist/repos-tree.md" && ok "Dataview query in repos-tree.md uses no bare reserved word as a field" || bad "Dataview query in repos-tree.md has a bare reserved word (e.g. group): Obsidian fails to parse it"
printf '```dataview\nTABLE group, hub\nSORT group ASC\n```\n' > "$T/dv.md"
dv_ok "$T/dv.md" && bad "a bare 'TABLE group' Dataview query was accepted" || ok "a bare 'TABLE group' Dataview query fails the guard"

# Root allow-list (owner order): the root holds only what a tool requires there, plus the folders below. The SoT, the
# generated registry files and every script live in 0_registry/; the root copies of the two tree folders are real files deployed by build.sh (no symlinks).
ALLOW="build.sh repos-tree.json repos-tree.md repos-tree.html repos-tree.xml repos-tree.canvas repo-folders-tree.json repo-folders-tree.md repo-folders-tree.html .claude .git .gitattributes_ours .gitignore .mcp.json .obsidian .vscode 0_registry A1_repos-tree-folders A0_repos-tree 9_others CLAUDE.md LICENSE LICENSING.md README.md _dotfiles a0_docs"
FARMS="$(node -e 'process.stdout.write(Object.keys(require(process.argv[1]+"/0_registry/repos.json").farms).join(" "))' "$ROOT")"
root_bad() { # $1 = a repo root; prints one line per offender
  for e in $(ls -A "$1"); do
    case " $ALLOW $FARMS " in *" $e "*) ;; *) echo "$e: not allowed at the root" ;; esac
    [ -L "$1/$e" ] && echo "$e: root symlink"
  done
  [ -e "$1/projects-repos.json" ] && echo "projects-repos.json at the root"
  return 0
}
off="$(root_bad "$ROOT")"; [ -z "$off" ] && ok "the root holds only allow-listed entries, no root symlinks" || bad "root offenders: $(echo "$off" | tr '\n' ';')"
[ -f "$ROOT/0_registry/projects-repos.json" ] && [ ! -e "$ROOT/projects-repos.json" ] && ok "projects-repos.json lives in 0_registry/, not at the root" || bad "projects-repos.json is not in 0_registry/ only"
rmk() { rm -rf "$T/rc"; mkdir -p "$T/rc"; for e in $(ls -A "$ROOT"); do mkdir "$T/rc/$e"; done; }
rmk; [ -z "$(root_bad "$T/rc")" ] && ok "root guard: scratch root is clean" || bad "root guard: scratch root not clean"
rmk; touch "$T/rc/projects-repos.json"; [ -n "$(root_bad "$T/rc")" ] && ok "mutation (projects-repos.json at the root) is caught" || bad "mutation (projects-repos.json at the root) missed"
rmk; touch "$T/rc/gen-registry.js"; [ -n "$(root_bad "$T/rc")" ] && ok "mutation (a script at the root) is caught" || bad "mutation (a script at the root) missed"
rmk; rmdir "$T/rc/repos-tree.md"; ln -s A0_repos-tree/dist/repos-tree.md "$T/rc/repos-tree.md"; [ -n "$(root_bad "$T/rc")" ] && ok "mutation (a root symlink repos-tree.md) is caught" || bad "mutation (a root symlink) missed"
rmk; ln -s A0_repos-tree "$T/rc/linked"; [ -n "$(root_bad "$T/rc")" ] && ok "mutation (any root symlink) is caught" || bad "mutation (any root symlink) missed"

exit $fail
