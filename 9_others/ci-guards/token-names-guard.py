#!/usr/bin/env python3
"""#2302: the one cross-repo GitHub token secret is GH_TOKEN_REPO.

A workflow that reads any other GitHub token secret is red unless token-names.json
declares that repo/NAME with its reason. A declared entry that no workflow reads
any more is red too, so the list only shrinks.

  token-names-guard.py REPO=DIR [REPO=DIR ...]   scan DIR/.github
  token-names-guard.py --selftest
"""
import json, os, re, sys, tempfile

ONE = {"GH_TOKEN_REPO", "GITHUB_TOKEN"}
# names that are GitHub credentials by shape; third-party API tokens are not matched
SHAPE = re.compile(r"^(PAT|GH_.*|GHA_.*|GITHUB_.*|.*_PAT|.*GHCR.*|.*DISPATCH.*|FLEET_.*TOKEN|PAGES_.*TOKEN|.*VAULT_TOKEN|.*PACKAGES_TOKEN)$")
REF = re.compile(r"secrets(?:\.|\[['\"])([A-Za-z0-9_]+)")


def names(root):
    found = set()
    for base, _, files in os.walk(os.path.join(root, ".github")):
        for f in files:
            if f.endswith((".yml", ".yaml", ".in")):
                with open(os.path.join(base, f), encoding="utf-8", errors="replace") as fh:
                    found.update(REF.findall(fh.read()))
    return {n for n in found if n not in ONE and SHAPE.match(n)}


def check(repos, allowed):
    bad = []
    for repo, root in repos:
        if not os.path.isdir(os.path.join(root, ".github")):
            bad.append(f"{repo}: no .github under {root}, nothing was checked")
            continue
        seen = names(root)
        for n in sorted(seen):
            if f"{repo}/{n}" not in allowed:
                bad.append(f"{repo}: secrets.{n} is not GH_TOKEN_REPO and is not declared")
        for key in sorted(allowed):
            if key.startswith(repo + "/") and key.split("/", 1)[1] not in seen:
                bad.append(f"{key}: declared but no workflow reads it, delete the entry")
    return bad


def selftest():
    def run(text, allowed):
        with tempfile.TemporaryDirectory() as d:
            os.makedirs(os.path.join(d, ".github", "workflows"))
            with open(os.path.join(d, ".github", "workflows", "w.yml"), "w") as fh:
                fh.write(text)
            return check([("r", d)], allowed)
    ref = "x: ${{ secrets.%s }}\n"
    cases = [
        ("the one name is green", run(ref % "GH_TOKEN_REPO" + ref % "GITHUB_TOKEN", {}), False),
        ("a third-party token is green", run(ref % "CF_API_TOKEN", {}), False),
        ("an old name is red", run(ref % "CGC_GHCR_PAT", {}), True),
        ("an index reference is red", run("x: ${{ secrets['GH_PAT'] }}\n", {}), True),
        ("a declared exception is green", run(ref % "GHCR_PULL_TOKEN", {"r/GHCR_PULL_TOKEN": "why"}), False),
        ("a stale exception is red", run(ref % "GH_TOKEN_REPO", {"r/GHCR_PULL_TOKEN": "why"}), True),
        ("a missing checkout is red", check([("r", "/nonexistent")], {}), True),
    ]
    wrong = [n for n, out, red in cases if bool(out) != red]
    for n in wrong:
        print("FAIL", n)
    print(f"selftest: {len(cases) - len(wrong)}/{len(cases)}")
    return 1 if wrong else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        sys.exit(selftest())
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "token-names.json")) as fh:
        allow = json.load(fh)["exceptions"]
    repos = [a.split("=", 1) for a in sys.argv[1:]]
    if not repos:
        sys.exit("usage: token-names-guard.py REPO=DIR [...] | --selftest")
    problems = check(repos, allow)
    for p in problems:
        print("::error::" + p)
    print(f"token names: {len(problems)} problem(s) in {len(repos)} repo(s)")
    sys.exit(1 if problems else 0)
