#!/usr/bin/env python3
"""#2437 private repos are data only. Declarations: private-repo-actions.json beside this file.

Over a directory of checkouts (<dir>/<repo>/.github/workflows):
  private repo (except the declared build repo)
    - every workflow has a top-level concurrency group;
    - a push or pull_request trigger has a path filter, unless the workflow is declared whole_tree (it checks every file);
    - a workflow is a small check (every job: timeout-minutes <= MAX_MINUTES; no build, publish, dispatch, upload, push),
      unless listed in pending (a job still waiting to move to the fleet). The list only shrinks: a stale entry is red.
  public repo
    - no workflow names a private repo, except the frozen public_baseline entries (which only shrink) and the
      repo-wide public_repo_allow (the Android builds' read of the shared signing key).

Run: private-repo-actions-guard.py <checkouts>    exit 0 = pass
     private-repo-actions-guard.py --repos        the repo names to check out
     private-repo-actions-guard.py --selftest     planted defects must be red"""
import glob, json, os, re, sys, tempfile
import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
MAX_MINUTES = 10
HEAVY = re.compile(r"docker\s+(build|push|compose)|build-push-action|\bnpm\s+(install|ci|run build)|deploy-pages|upload-pages-artifact|"
                   r"upload-artifact|\bgit\s+(-C\s+\S+\s+)?push\b|/dispatches\b|gh\s+workflow\s+run|build\.sh\s+(build|ship)|nix(-build|\s+build)")


def load_decl():
    return json.load(open(os.path.join(HERE, "private-repo-actions.json")))


def private_rules(repo, name, text, decl):
    wf = yaml.safe_load(text)
    on = wf.get(True, wf.get("on")) or {}
    on = {on: None} if isinstance(on, str) else {k: None for k in on} if isinstance(on, list) else on
    key = "%s/%s" % (repo, name)
    bad = []
    if "concurrency" not in wf:
        bad.append("no concurrency group")
    if key not in decl["whole_tree"]:
        for ev in ("push", "pull_request"):
            if ev in on and not ({"paths", "paths-ignore"} & set(on[ev] or {})):
                bad.append("%s trigger has no path filter" % ev)
    heavy = []
    for job, j in (wf.get("jobs") or {}).items():
        t = j.get("timeout-minutes")
        if not isinstance(t, int) or t > MAX_MINUTES:
            heavy.append("job %s: timeout-minutes missing or over %d" % (job, MAX_MINUTES))
        for step in j.get("steps") or [{"uses": j.get("uses", "")}]:
            body = "\n".join(l for l in str(step.get("run", "")).split("\n") if not l.lstrip().startswith("#"))
            m = HEAVY.search(body + "\n" + str(step.get("uses", "")))
            if m:
                heavy.append("job %s: %s" % (job, m.group(0)))
    if key in decl["pending"]:
        if not heavy:
            bad.append("listed in pending but is a small check: remove the entry")
    else:
        bad += heavy
    return bad


def public_refs(text, decl):
    body = "\n".join(l for l in text.split("\n") if not l.lstrip().startswith("#"))
    return {p for p in decl["private"] if re.search(r"(?<![\w-])%s(?![\w-])" % re.escape(p), body)}


def check(root, decl):
    bad, seen = [], set()
    for repo in decl["private"] + decl["public"]:
        d = os.path.join(root, repo, ".github", "workflows")
        if not os.path.isdir(os.path.join(root, repo)):
            bad.append("%s: not checked out" % repo)
            continue
        for f in sorted(glob.glob(os.path.join(d, "*.yml")) + glob.glob(os.path.join(d, "*.yaml"))):
            name = os.path.basename(f)
            key = "%s/%s" % (repo, name)
            seen.add(key)
            text = open(f).read()
            if repo in decl["private"]:
                if repo != decl["build_repo"]:
                    bad += ["%s: %s" % (key, b) for b in private_rules(repo, name, text, decl)]
            else:
                allowed = set(decl["public_baseline"].get(key, []))
                got = public_refs(text, decl) - set(decl.get("public_repo_allow", {}).get(repo, []))
                bad += ["%s: public workflow touches private repo %s" % (key, p) for p in sorted(got - allowed)]
                bad += ["%s: baseline entry %s no longer used: remove it" % (key, p) for p in sorted(allowed - got)]
    for key in sorted(set(decl["pending"]) | set(decl["whole_tree"]) | set(decl["public_baseline"])):
        if key not in seen:
            bad.append("%s: declared but the workflow does not exist: remove the entry" % key)
    return bad


def selftest():
    decl = {"build_repo": "pvt-build", "private": ["pvt", "pvt-build"], "public": ["pub"],
            "whole_tree": {}, "pending": {}, "public_baseline": {}}
    ok = ("on:\n  push:\n    paths: ['a']\nconcurrency: {group: g}\njobs:\n  c:\n    runs-on: x\n    timeout-minutes: 5\n"
          "    steps:\n      - run: sh check.sh\n")
    cases = {
        "a clean tree": (ok, "jobs: {}\n", False),
        "a commented mention": (ok, "jobs: {}\n# repository: o/pvt\n", False),
        "no concurrency": (ok.replace("concurrency: {group: g}\n", ""), None, True),
        "no path filter": (ok.replace("    paths: ['a']\n", ""), None, True),
        "a build step": (ok.replace("sh check.sh", "docker build ."), None, True),
        "a publish action": (ok.replace("run: sh check.sh", "uses: actions/deploy-pages@v4"), None, True),
        "a dispatch": (ok.replace("sh check.sh", "curl -X POST x/actions/workflows/y/dispatches"), None, True),
        "a long job": (ok.replace("timeout-minutes: 5", "timeout-minutes: 30"), None, True),
        "a public checkout of a private repo": (ok, "jobs:\n  c:\n    steps:\n      - with:\n          repository: o/pvt\n", True),
        "a public clone of a private repo": (ok, "jobs:\n  c:\n    steps:\n      - run: git clone git@github.com:o/pvt.git\n", True),
    }
    failed = 0
    for label, (private, public, red) in cases.items():
        with tempfile.TemporaryDirectory() as t:
            for repo, text in (("pvt", private), ("pvt-build", "jobs: {}\n"), ("pub", public or "jobs: {}\n")):
                os.makedirs("%s/%s/.github/workflows" % (t, repo))
                open("%s/%s/.github/workflows/w.yml" % (t, repo), "w").write(text)
            got = check(t, decl)
        good = bool(got) == red
        failed += not good
        print("%s %s is %s%s" % ("ok:  " if good else "FAIL:", label, "red" if red else "green", "" if good else " <- %s" % got))
    return failed


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        sys.exit(1 if selftest() else 0)
    decl = load_decl()
    if sys.argv[1:] == ["--repos"]:
        print("\n".join(decl["private"] + decl["public"]))
        sys.exit(0)
    problems = check(sys.argv[1], decl)
    print("\n".join(problems) or "PASS: private repos run small checks only; no new public access to private repos")
    sys.exit(1 if problems else 0)
