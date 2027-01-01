#!/usr/bin/env bash
# Tester (#2041): the Repos explorer (A0_repos-tree/dist/repos-explorer.html, bundled by Cloud Me > Proj > Repos) ends with "Commit activity, all repos":
# the README.html heatmap (0_registry/commit-days.js, the same summarize + heatmap source inlined) fed with the per-day sum of every registry repo.
#  F  fixture: consolidate() total == sum of the per-repo files; private repos, missing and failed repos are excluded WITH a reason (never silent,
#     never zero, no private day leaks); folder targets (repo~path) are not added twice.
#  D  dist: commit-days-all.json == consolidate(explorer rows, commit-days.json), every explorer row is listed (included or excluded), dist up to date.
#  R  renderer shape of the page's own code: 7 weekday rows, 364 day squares in 52-53 week columns, legend, totals, squares sum == last 52 weeks,
#     byte-equal to commit-days.js; area/project chips sum their subset; the coverage note names every missing repo and its reason; colours == README.
#  P  field parity (rule 16) against the page before #2041 (c5170df): every row, row field and page control kept.
# Each check is proven red by a mutation.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0; ok() { echo "PASS  $*"; }; bad() { echo "FAIL  $*"; fail=1; }
BASE=c5170df
CHK="$T/chk.js"; cat > "$CHK" <<'JS'
const fs = require('fs'), path = require('path'), cp = require('child_process');
const [mode, mod, dist, cdf, root] = process.argv.slice(2), P = [], CD = require(mod);
const sum = o => Object.values(o).reduce((x, y) => x + y, 0);
if (mode === 'fixture') {
  const rows = [
    { name: 'a', private: false, area: 'Unix', area_code: '1', project: 'Cloudy', project_code: '1.1' },
    { name: 'b', private: false, area: 'Unix', area_code: '1', project: 'Cloud-Me', project_code: '1.2' },
    { name: 'c', private: false, area: 'CG', area_code: '2', project: 'Galaxy', project_code: '2.1' },
    { name: 'p', private: true, area: 'Unix', area_code: '1', project: 'Cloudy', project_code: '1.1' },
    { name: 'gone', private: false, area: 'CG', area_code: '2', project: 'Galaxy', project_code: '2.1' },
    { name: 'broken', private: false, area: 'CG', area_code: '2', project: 'Galaxy', project_code: '2.1' }];
  const cdj = { source: 's', fetched: '2026-11-27T00:00:00Z', repos: {
    a: { days: { '2026-01-01': 3, '2026-01-02': 1, '2026-05-05': 7 } }, b: { days: { '2026-01-01': 2, '2026-03-03': 5 } }, c: { days: { '2025-12-31': 4 } },
    p: { days: { '1999-09-09': 11, '2026-01-01': 50 } }, broken: { error: 'HTTP 404' }, 'a~sub': { days: { '2026-01-01': 3 } } } };
  const o = CD.consolidate(rows, cdj), want = {}; let wt = 0;
  for (const k of ['a', 'b', 'c']) for (const [d, n] of Object.entries(cdj.repos[k].days)) { want[d] = (want[d] || 0) + n; wt += n; }
  if (o.total !== wt || sum(o.days) !== wt) P.push(`fixture: consolidated total ${o.total} (days sum ${sum(o.days)}), the per-repo files sum to ${wt}`);
  if (JSON.stringify(Object.entries(o.days).sort()) !== JSON.stringify(Object.entries(want).sort())) P.push('fixture: per-day sums differ from the per-repo files');
  if (JSON.stringify(o).includes('1999-09-09')) P.push('fixture: a private day leaks into the consolidated data');
  const by = Object.fromEntries(o.repos.map(r => [r.name, r]));
  for (const r of rows) if (!by[r.name]) P.push(`fixture: ${r.name} is not listed (silent partial)`);
  if (!by.p || by.p.included || !/private/.test(by.p.reason || '') || by.p.days) P.push('fixture: the private repo is not excluded with its reason');
  if (!by.gone || by.gone.included || !/not fetched/.test(by.gone.reason || '')) P.push('fixture: a repo without data is not excluded with its reason');
  if (!by.broken || by.broken.included || !/HTTP 404/.test(by.broken.reason || '')) P.push('fixture: a failed repo is not excluded with its error');
  if (o.repos_included !== 3 || o.repos_excluded !== 3 || o.repos_total !== 6) P.push(`fixture: counts ${o.repos_included}/${o.repos_excluded}/${o.repos_total}`);
  if (!(o.folders_skipped || []).some(f => f.key === 'a~sub')) P.push('fixture: the folder target is not reported as skipped');
} else if (mode === 'dist') {
  const rj = JSON.parse(fs.readFileSync(path.join(dist, 'repos-explorer.json'), 'utf8')), cd = JSON.parse(fs.readFileSync(cdf, 'utf8'));
  const all = JSON.parse(fs.readFileSync(path.join(dist, 'commit-days-all.json'), 'utf8')), H = fs.readFileSync(path.join(dist, 'repos-explorer.html'), 'utf8');
  // D: data
  if (JSON.stringify(all) !== JSON.stringify(CD.consolidate(rj.rows, cd))) P.push('D1 commit-days-all.json differs from consolidate(repos-explorer rows, commit-days.json)');
  let wt = 0; for (const r of all.repos) if (r.included) { const e = cd.repos[r.name]; if (!e || !e.days) P.push(`D2 ${r.name} included without data`); else wt += sum(e.days); }
  if (all.total !== wt || sum(all.days) !== wt) P.push(`D2 consolidated total ${all.total} (days ${sum(all.days)}) != sum of the per-repo histories ${wt}`);
  const names = new Set(all.repos.map(r => r.name)); for (const r of rj.rows) if (!names.has(r.name)) P.push(`D3 ${r.name} missing from the coverage list`);
  for (const r of all.repos) { if (!r.included && !r.reason) P.push(`D3 ${r.name} excluded without a reason`); if (r.visibility === 'private' && (r.included || r.days)) P.push(`D4 private ${r.name} carries counts`); }
  if (all.repos_included < 40) P.push(`D5 only ${all.repos_included} repos included`);
  // R: the page's own renderer and section
  const seg = (a) => { const m = new RegExp('/\\*' + a + '\\*/([\\s\\S]*?)/\\*/' + a + '\\*/').exec(H); return m && m[1]; };
  const caS = seg('ACT'), cdS = seg('CDJS'), acS = seg('ACTJS');
  if (!caS || !cdS || !acS) { P.push('R0 the page lacks the ACT/CDJS/ACTJS segments'); }
  else {
    const CA = JSON.parse(caS), PCD = eval(cdS), esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
    const F = new Function('esc', acS + ';return{actSum:actSum,actCov:actCov}')(esc);
    if (JSON.stringify(CA) !== JSON.stringify(all)) P.push('R1 the page data differs from commit-days-all.json');
    if (cdS !== CD.browserSource()) P.push('R1 the page renderer is not commit-days.js');
    const x = F.actSum(CA, '', ''); if (x.total !== all.total || JSON.stringify(x.days) !== JSON.stringify(all.days)) P.push(`R2 page sum (All) ${x.total} != ${all.total}`);
    const svg = PCD.heatmap(PCD.summarize(x.days), 'n');
    if (svg !== CD.heatmap(CD.summarize(all.days), 'n')) P.push('R3 the page heatmap is not the README heatmap');
    const rows = (svg.match(/<text [^>]*>(Sun|Mon|Tue|Wed|Thu|Fri|Sat)</g) || []).length, cells = [...svg.matchAll(/<rect x="(\d+)"[^>]*data-n="(\d+)"/g)], cols = new Set(cells.map(m => m[1])).size;
    if (rows !== 7) P.push(`R3 ${rows} weekday rows`);
    if (cells.length !== 364) P.push(`R3 ${cells.length} day squares, want 364`);
    if (cols < 52 || cols > 53) P.push(`R3 ${cols} week columns`);
    const tot = +((/last 52 weeks <b>(\d+)</.exec(svg) || [])[1]); if (cells.reduce((a, m) => a + +m[2], 0) !== tot) P.push('R3 squares do not sum to the last 52 weeks');
    for (const t of ['in history <b>', 'first <b>', 'latest <b>', 'busiest day', 'busiest week', 'active days', '>less<', '>more<', 'commits per day']) if (!svg.includes(t)) P.push(`R3 heatmap lacks ${t}`);
    for (const [a, p] of [['1', ''], ['', '1.1'], ['2', '']]) { const y = F.actSum(CA, a, p); let w = 0; for (const r of CA.repos) if (r.included && (!a || r.area_code === a) && (!p || r.project_code === p)) w += r.total; if (y.total !== w) P.push(`R4 chip ${a || p} sums ${y.total}, want ${w}`); }
    const cov = F.actCov(x, CA); for (const r of CA.repos) if (!r.included && (!cov.includes(esc(r.name)) || !cov.includes(esc(r.reason)))) P.push(`R5 the coverage note omits ${r.name} or its reason`);
    if (!/Included \d+<\/b> of \d+ repos/.test(cov)) P.push('R5 the coverage note lacks the included count');
  }
  const iA = H.indexOf('<section id="act"'), iL = H.indexOf('id="lg"'), iM = H.indexOf('<main>');
  if (iA < 0 || !H.includes('Commit activity, all repos') || iA < iL || iA < iM || H.indexOf('<script>') < iA) P.push('R6 the section is not at the bottom of the page');
  for (const k of ['data-ak="\'+key', 'id="fa"', 'id="fp"', 'actChips("fa","a"', 'actChips("fp","p"', '>All<']) if (!H.includes(k)) P.push(`R7 area/project chips lack ${k}`);
  const st = fs.readFileSync(path.join(root, 'A2_repo-readmes/src/style.css'), 'utf8');
  for (let i = 0; i < 7; i++) { const a = new RegExp('svg\\.g \\.h' + i + '\\{fill:([^}]+)\\}').exec(st), b = new RegExp('#act svg\\.g \\.h' + i + '\\{fill:([^}]+)\\}').exec(H); if (!a || !b || a[1] !== b[1]) P.push(`R8 colour h${i} differs from README style.css`); }
  // P: field parity with the page before #2041
  const old = (f) => cp.execFileSync('git', ['-C', root, 'show', process.env.BASE + ':A0_repos-tree/dist/' + f], { encoding: 'utf8', maxBuffer: 64e6 });
  let oj, oh; try { oj = JSON.parse(old('repos-explorer.json')); oh = old('repos-explorer.html'); } catch (e) { P.push('P0 baseline ' + process.env.BASE + ' unreadable (needs full history)'); }
  if (oj) { const nb = new Map(rj.rows.map(r => [r.name, r]));
    // #2513 a repo renamed since the baseline is the same row under its new name (registry renamed_from)
    const now = new Map(JSON.parse(fs.readFileSync(path.join(root, '0_registry/repos.json'), 'utf8')).repos.flatMap(x => (x.renamed_from || []).map(o => [o, x.name])));
    const removed = new Set(['DuckPeng-___']); // #2520 owner order: this hub is deleted; every other baseline row must survive
    for (const r of oj.rows) { const n = nb.get(r.name) || nb.get(now.get(r.name)); if (!n && removed.has(r.name)) continue; if (!n) { P.push(`P1 row ${r.name} lost`); continue; } for (const k of Object.keys(r)) if (!(k in n)) P.push(`P1 ${r.name}.${k} lost`); }
    for (const k of new Set(oh.match(/id="[\w-]+"|data-m="\w+"|data-k="\w+"|chips\("f\w","\w+"/g))) if (!H.includes(k)) P.push(`P2 page control ${k} lost`);
    const m = /var J=(\{.*?\}),R=J\.rows/s.exec(H); if (!m || JSON.stringify(JSON.parse(m[1].replace(/\\u003c/g, '<'))) !== JSON.stringify(rj)) P.push('P3 the page rows differ from repos-explorer.json'); }
} else if (mode === 'fresh') { // dist is what render-repos-explorer.js writes now (no hand edit, no stale data)
  const out = require(path.join(root, '0_registry/render-repos-explorer.js')).render();
  for (const [f, t] of Object.entries(out)) if (!fs.existsSync(path.join(root, f)) || fs.readFileSync(path.join(root, f), 'utf8') !== t) P.push(`${f} is stale: run node 0_registry/render-repos-explorer.js`);
}
if (P.length) { console.log(P.slice(0, 12).join('\n')); process.exit(1); }
JS
export BASE
MOD="$ROOT/0_registry/commit-days.js"; DIST="$ROOT/A0_repos-tree/dist"; CDJ="$ROOT/A2_repo-readmes/src/commit-days.json"
node "$CHK" fixture "$MOD" >"$T/o" 2>&1 && ok "F fixture: consolidated total == sum of the per-repo files; private, missing, failed excluded with reasons; folders not added twice" || bad "$(head -6 "$T/o" | tr '\n' ' ')"
node "$CHK" dist "$MOD" "$DIST" "$CDJ" "$ROOT" >"$T/o" 2>&1 && ok "D/R/P dist data, page renderer shape (7 rows, 364 squares, legend, totals), chips, coverage note, colours, field parity with $BASE" || bad "$(head -12 "$T/o" | tr '\n' ' ')"
node "$CHK" fresh "$MOD" "$DIST" "$CDJ" "$ROOT" >"$T/o" 2>&1 && ok "dist up to date with render-repos-explorer.js" || bad "$(head -4 "$T/o" | tr '\n' ' ')"
# mutations (each must go red)
m_mod() { sed "$2" "$MOD" > "$T/m.js"; grep -q "$3" "$T/m.js" || { bad "mutation does not apply: $1"; return; }; node "$CHK" fixture "$T/m.js" >/dev/null 2>&1 && bad "mutation missed: $1" || ok "mutation caught: $1"; }
m_mod "private repo counted" "s/if (r.private) Object.assign(o, { included: false, reason: PRIVATE_REASON });/if (false) {}/" "if (false) {}"
m_mod "a failed repo dropped silently" "s/    repos.push(o);/    if (o.included || r.private) repos.push(o);/" "o.included || r.private"
m_mod "folder targets summed" "s/const R = (cdj \&\& cdj.repos) || {}, days = {}, repos = \[\];/const R = (cdj \&\& cdj.repos) || {}, days = {}, repos = []; for (const k of Object.keys(R)) if (k.includes('~')) for (const [d, n] of Object.entries(R[k].days || {})) days[d] = (days[d] || 0) + n;/" "k.includes('~')) for"
m_dist() { rm -rf "$T/d"; mkdir "$T/d"; cp "$DIST/repos-explorer.json" "$DIST/repos-explorer.html" "$DIST/commit-days-all.json" "$T/d/"
  python3 -I -c 'import sys;p=sys.argv[1]+"/"+sys.argv[2];s=open(p,encoding="utf-8").read();a,b=sys.argv[3],sys.argv[4];assert a in s,a;open(p,"w",encoding="utf-8").write(s.replace(a,b,1))' "$T/d" "$2" "$3" "$4" || { bad "mutation does not apply: $1"; return; }
  node "$CHK" dist "$MOD" "$T/d" "$CDJ" "$ROOT" >/dev/null 2>&1 && bad "mutation missed: $1" || ok "mutation caught: $1"; }
DAY1=$(node -e "const a=require('$DIST/commit-days-all.json');const k=Object.keys(a.days)[0];process.stdout.write('\"'+k+'\": '+a.days[k])")
DAY1M=$(node -e "const a=require('$DIST/commit-days-all.json');const k=Object.keys(a.days)[0];process.stdout.write('\"'+k+'\": '+(a.days[k]+5))")
m_dist "an invented day count in commit-days-all.json" commit-days-all.json "$DAY1" "$DAY1M"
m_dist "the page renderer draws 6 rows" repos-explorer.html "for (let r = 0; r < 7; r++) { const t" "for (let r = 0; r < 6; r++) { const t"
m_dist "the legend is dropped" repos-explorer.html '<text x="${W}" y="${ly + 9}" class="v" text-anchor="end">more</text>' ''
m_dist "the coverage note omits the missing repos" repos-explorer.html "Object.keys(by).sort().forEach(function(k){h+=" "[].forEach(function(k){h+="
m_dist "an area chip sums every repo" repos-explorer.html "return(!a||r.area_code===a)" "return(true||r.area_code===a)"
m_dist "a registry field dropped from the rows (rule 16)" repos-explorer.json '"tree_files"' '"tree_filez"'
m_dist "the search box dropped (rule 16)" repos-explorer.html 'id="q"' 'id="qq"'
m_dist "the section moved above the list" repos-explorer.html '<header>' '<section id="act"></section><header>'
[ $fail = 0 ] && echo "test-commit-heatmap-all-2041: all passed" || echo "test-commit-heatmap-all-2041: FAILED"; exit $fail
