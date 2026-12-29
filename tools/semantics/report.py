#!/usr/bin/env python3
"""Semantic registry report and checks (docs/design/semantic-registry.md).

    python3 -I tools/semantics/report.py           # write docs/community/semantic-registry.md
    python3 -I tools/semantics/report.py --check   # exit 1 if the page is stale, an entry is
                                                   # malformed, or the special-case lint finds a
                                                   # per-id code path the registry doesn't list
                                                   # (both also run without the extracted client
                                                   # tables, and then say what they left out)
    python3 -I tools/semantics/report.py --check --no-page   # the same without the page comparison: entries
                                                   # well formed, special cases registered
    python3 -I tools/semantics/report.py --lint FILE   # the lint's findings for one file (JSON)
    python3 -I tools/semantics/report.py --lint-objectives FILE   # the content-script lint (event objective ids) for one file

Reads apps/bezgelor_data/priv/semantics/{quest_objectives,prerequisites,spell_effects,public_event_objectives,
creature_properties}.json (hand-maintained) and coverage.json (written by
apps/bezgelor_world/test/semantics/generalisation_test.exs). A registry with `static_coverage` (creature
properties: a comparison with retail captures) takes its coverage from there instead.
Reproducible: no timestamps; the same inputs give the same bytes.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SEM = os.path.join(ROOT, "apps/bezgelor_data/priv/semantics")
OUT = os.path.join(ROOT, "docs/community/semantic-registry.md")
SUBSYSTEMS = ["quest_objectives", "prerequisites", "spell_effects", "public_event_objectives", "creature_properties"]
STATUSES = ["established", "probable", "hypothesis", "unknown"]
EVIDENCE_KINDS = {"client-decompile", "client-lua", "client-table", "data-correlation", "nf", "retail-capture",
                  "guide", "patch-note", "observation"}
CONFIDENCE = {"high", "medium", "low"}
ENTRY_KEYS = ["name", "meaning", "status", "hypotheses", "evidence", "consumers", "tests", "special_cases", "next_experiment"]


def load(name):
    with open(os.path.join(SEM, name)) as f:
        return json.load(f)


# -- validation ---------------------------------------------------------------------------------

def entries(reg):
    """(path, entry) for every field, field value, enum value and per-value column."""
    for fname, e in reg["fields"].items():
        yield "fields.%s" % fname, e
        for v, ve in e.get("values", {}).items():
            yield "fields.%s.values.%s" % (fname, v), ve
    for v, e in reg["values"].items():
        yield "values.%s" % v, e
        for c, ce in e.get("columns", {}).items():
            yield "values.%s.columns.%s" % (v, c), ce


def validate(sub, reg):
    problems = []
    for path, e in entries(reg):
        where = "%s %s" % (sub, path)
        for k in ENTRY_KEYS:
            if k not in e:
                problems.append("%s: missing `%s`" % (where, k))
        if e.get("status") not in STATUSES:
            problems.append("%s: status %r is not one of %s" % (where, e.get("status"), STATUSES))
        for item in e.get("evidence", []):
            if item.get("kind") not in EVIDENCE_KINDS:
                problems.append("%s: evidence kind %r" % (where, item.get("kind")))
            if not item.get("source"):
                problems.append("%s: evidence without a source" % where)
        for h in e.get("hypotheses", []):
            if h.get("confidence") not in CONFIDENCE or not h.get("statement"):
                problems.append("%s: hypothesis needs a statement and a confidence (high/medium/low)" % where)
        if e.get("status") in ("established", "probable") and not e.get("evidence"):
            problems.append("%s: %s without evidence" % (where, e.get("status")))
        for sc in e.get("special_cases", []):
            if not re.match(r"^(#\d+|bez-[0-9a-z]+)$", str(sc.get("issue", ""))):
                problems.append("%s: special case in %s without an issue (#N or bez-...)" % (where, sc.get("where")))
            if not sc.get("where") or not sc.get("match"):
                problems.append("%s: special case needs `where` (file) and `match` (text)" % where)
    for a in reg.get("lint", {}).get("allow", []):
        if not (a.get("where") and a.get("match") and a.get("reason")):
            problems.append("%s lint.allow: each entry needs `where`, `match` and `reason`" % sub)
        elif not os.path.exists(os.path.join(ROOT, a["where"])) or a["match"] not in open(os.path.join(ROOT, a["where"])).read():
            problems.append("%s lint.allow: `%s` no longer in %s" % (sub, a["match"], a["where"]))
    return problems


# -- special-case lint -------------------------------------------------------------------------

ID = r"\d[\d_]{2,}"  # three or more digits: ids, not enum values or small counts


def code_lines(path):
    """(line_no, code) with comments and heredoc documentation removed."""
    in_doc = False
    with open(path) as f:
        for n, line in enumerate(f, 1):
            s = line.rstrip("\n")
            if s.count('"""') % 2 == 1:
                in_doc = not in_doc
                continue
            if in_doc or s.strip().startswith("#"):
                continue
            s = re.sub(r'"(?:[^"\\]|\\.)*"', '""', s)  # string literals
            s = re.sub(r"\s#\s.*$", "", s)                # trailing comments
            yield n, s


def big(literals):
    return [x for x in literals if int(x.replace("_", "")) >= 100]


def lint_file(path):
    findings = []
    lines = list(code_lines(path))
    i = 0
    while i < len(lines):
        n, s = lines[i]
        # a module attribute holding a list or map of ids (may span lines)
        m = re.match(r"^\s*@(\w+)\s+(\[|%\{)", s)
        if m:
            text, j = s, i
            closer = "]" if m.group(2) == "[" else "}"
            while closer not in text and j + 1 < len(lines):
                j += 1
                text += " " + lines[j][1].strip()
            ids = big(re.findall(r"\b(%s)\b" % ID, text))
            if ids:
                findings.append((n, "id list attribute", "@" + m.group(1), ids))
            i = j + 1
            continue
        for pat, kind in ((r"\b(\w+)\s*(?:===|==|!==|!=)\s*(%s)\b" % ID, "comparison with an id"),
                          (r"\b(%s)\s*(?:===|==|!==|!=)\s*(\w+)" % ID, "comparison with an id"),
                          (r"\bin\s+\[([^\]]*)\]", "membership in literal ids"),
                          (r"%%\{\s*(%s)\s*=>" % ID, "map keyed by ids"),
                          (r"\bdefp?\s+\w+[?!]?\(([^)]*)\)", "function head with a literal id")):
            for mm in re.finditer(pat, s):
                ids = big(re.findall(r"\b(%s)\b" % ID, mm.group(0)))
                if ids and not re.search(r"0x", mm.group(0)):
                    findings.append((n, kind, mm.group(0).strip(), ids))
        i += 1
    return findings


EVENT_DECL = re.compile(r"(?:@\w*event\w*|@ritual|\bpublic_event:|\bevent:)\s+(\d{2,})")
OBJECTIVE_LITERAL = re.compile(r"(?<![\w.])(\d[\d_]{2,})\b(?!\.\d)")  # not the whole part of a decimal (a position)
OBJECTIVE_KIND = "event objective id in a content script"
# Durations are not ids: `{:timer, :tick, 500}` (one nested tuple allowed) and `@poll_ms 500`.
TIMER_CONTEXT = re.compile(r"\{:timer,(?:[^{}]|\{[^{}]*\})*\}|@\w*_ms\b[^,\n]*|\b\w+_ms:\s*[\d_]+")


def lint_objective_file(path, event_of, known=None):
    """Literals in a content script that name a PublicEventObjective of an event the script declares.

    A script declares its events with `@event 148`, `@ritual 202`, `public_event: 781` and the like; a
    literal that is the id of an objective of one of those events is a per-id reference (a module
    attribute, an `on_objective_status(459, ...)` head, an inline `{:public_event, :advance, @event, 655, 1}`).
    Durations (`{:timer, ...}` tuples, `@..._ms` attributes) are not ids.

    Without the client table (`event_of` is None) the ids in `known` count instead: those the committed
    page lists for this script (page_objective_ids/0)."""
    lines = list(code_lines(path))
    events = set()
    for _, s in lines:
        events |= {int(m.group(1)) for m in EVENT_DECL.finditer(s)}
    findings = []
    if not events:
        return findings
    for n, s in lines:
        if "0x" in s:
            continue
        s_ids = TIMER_CONTEXT.sub("", s)
        hits = [x for x in (int(m.replace("_", "")) for m in OBJECTIVE_LITERAL.findall(s_ids))
                if (x in (known or ()) if event_of is None else event_of.get(x) in events)]
        if hits:
            findings.append((n, OBJECTIVE_KIND, s.strip(), [str(h) for h in hits]))
    return findings


def data_file(name):
    """An extracted client table when the extracted directory holds it, else the committed priv/data
    file (the order of BezgelorData.DataDir.resolve/1). The extracted directory is BEZGELOR_DATA_DIR,
    else $XDG_DATA_HOME/bezgelor/data (~/.local/share/bezgelor/data), as BezgelorData.DataDir.extracted/0."""
    extracted = os.environ.get("BEZGELOR_DATA_DIR") or os.path.join(
        os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "bezgelor", "data")
    if os.path.isfile(os.path.join(extracted, name)):
        return os.path.join(extracted, name)
    return os.path.join(ROOT, "apps", "bezgelor_data", "priv", "data", name)


def objective_event_map(reg):
    """{objective id: event id} from the registry's client table, or None when that table is not here:
    it is extracted from a client and not in the repository (tools/extract/README.md)."""
    spec = reg.get("lint", {}).get("objective_ids")
    if not spec:
        return {}
    path = data_file(os.path.basename(spec["file"]))
    if not os.path.isfile(path):
        return None
    with open(path) as f:
        rows = json.load(f)[spec["key"]]
    return {r["ID"]: r["publicEventId"] for r in rows}


def page_objective_ids():
    """{script: ids} of the event objective ids the committed page lists. A listed id is an objective of
    an event its script declares, so the lint can find it again without the client table; an id the page
    does not list for that script can't be told from any other number."""
    known = {}
    if not os.path.exists(OUT):
        return known
    row = re.compile(r"^\| `([^`]+):\d+` \| %s `(.*)` \| ([^|]*) \| [^|]* \|$" % OBJECTIVE_KIND)
    with open(OUT) as f:
        for m in filter(None, map(row.match, f)):
            shown = re.findall(r"\d+", m.group(3))
            ids = known.setdefault(m.group(1), set())
            ids.update(int(x) for x in shown)
            if m.group(3).endswith(" ..."):  # the page shows eight ids of a line; the rest follow them in its text
                literals = [int(x.replace("_", "")) for x in OBJECTIVE_LITERAL.findall(m.group(2))]
                ids.update(literals[literals.index(int(shown[-1])) + 1:])
    return known


def lint(sub, reg):
    registered = [(sc["where"], sc["match"], sc["issue"], v)
                  for v, e in list(reg["values"].items()) + [(k, f) for k, f in reg["fields"].items()]
                  for sc in e.get("special_cases", [])]
    registered += [(sc["where"], sc["match"], sc["issue"], "%s.%s" % (v, c))
                   for v, e in reg["values"].items() for c, ce in e.get("columns", {}).items()
                   for sc in ce.get("special_cases", [])]
    # constants that look like ids but aren't content (client formula or property ids), each with its reason
    allowed = [(a["where"], a["match"]) for a in reg.get("lint", {}).get("allow", [])]
    files = sorted({p for g in reg.get("lint", {}).get("files", []) for p in glob.glob(os.path.join(ROOT, g))})
    out = []
    event_of = objective_event_map(reg)
    known = page_objective_ids() if event_of is None else {}
    script_files = sorted({p for g in reg.get("lint", {}).get("objective_files", []) for p in glob.glob(os.path.join(ROOT, g), recursive=True)})
    for path in files + script_files:
        rel = os.path.relpath(path, ROOT)
        found = lint_objective_file(path, event_of, known.get(rel)) if path in script_files else lint_file(path)
        for n, kind, text, ids in found:
            if any(w == rel and m in text for w, m in allowed):
                continue
            hit =next((r for r in registered if r[0] == rel and r[1] in text), None)
            out.append({"file": rel, "line": n, "kind": kind, "text": text, "ids": ids,
                        "issue": hit[2] if hit else None, "value": hit[3] if hit else None})
    stale = []
    for where, match, issue, v in registered:
        p = os.path.join(ROOT, where)
        if not os.path.exists(p) or match not in open(p).read():
            stale.append("%s value %s: registered special case `%s` (%s) no longer in %s" % (sub, v, match, issue, where))
    return out, stale


# -- the page ---------------------------------------------------------------------------------

def pct(a, b):
    return "%d%%" % round(100.0 * a / b) if b else "n/a"


def coverage_of(sub, reg, cov):
    """The generalisation test's coverage, or the registry's own `static_coverage` (a retail comparison)."""
    if sub in cov:
        return cov[sub]
    return {k: v for k, v in reg.get("static_coverage", {}).items() if not k.startswith("_")}


def subsystem_section(sub, reg, cov, findings):
    vals = reg["values"]
    covs = coverage_of(sub, reg, cov)
    lines = ["## %s" % reg["title"], "", reg["summary"], "",
             "Registry: [`apps/bezgelor_data/priv/semantics/%s.json`](../../apps/bezgelor_data/priv/semantics/%s.json); table `%s`." % (sub, sub, reg["table"]), ""]
    # status counts
    counts = {s: 0 for s in STATUSES}
    for e in vals.values():
        counts[e["status"]] += 1
    fcounts = {s: 0 for s in STATUSES}
    ccounts = {s: 0 for s in STATUSES}
    for path, e in entries(reg):
        if path.startswith("fields."):
            fcounts[e["status"]] += 1
        elif ".columns." in path:
            ccounts[e["status"]] += 1
    lines += ["| | established | probable | hypothesis | unknown | total |", "|---|---:|---:|---:|---:|---:|",
              "| %s values | %s | %d |" % (reg["values_field"], " | ".join(str(counts[s]) for s in STATUSES), len(vals)),
              "| fields and flag values | %s | %d |" % (" | ".join(str(fcounts[s]) for s in STATUSES), sum(fcounts.values()))]
    if sum(ccounts.values()):
        lines.append("| per-type data columns | %s | %d |" % (" | ".join(str(ccounts[s]) for s in STATUSES), sum(ccounts.values())))
    lines.append("")
    # coverage
    rows = sum(c["rows"] for c in covs.values())
    handled = sum(c["handled"] for c in covs.values())
    strong = [v for v, e in vals.items() if e["status"] in ("established", "probable")]
    srows = sum(covs.get(v, {}).get("rows", 0) for v in strong)
    shandled = sum(covs.get(v, {}).get("handled", 0) for v in strong)
    unit = {"prerequisites": "conditions", "creature_properties": "captures"}.get(sub, "rows")
    specials = [f for f in findings]
    registered_specials = sum(len(e.get("special_cases", [])) for e in list(vals.values()) + list(reg["fields"].values()))
    source = reg.get("static_coverage", {}).get("_source") if sub not in cov else None
    lines += [("Coverage (%s): " % source if source else "Coverage (data %s our implementation handles generically, from the generalisation test):" % unit), "",
              "* all %s: **%d of %d** (%s);" % (unit, handled, rows, pct(handled, rows)),
              "* %s of established or probable values: **%d of %d** (%s);" % (unit, shandled, srows, pct(shandled, srows)),
              "* special cases: **%d** registered; the lint finds %d per-id code path%s in the implementation (%d unlisted)." % (
                  registered_specials, len(specials), "" if len(specials) == 1 else "s", sum(1 for f in specials if not f["issue"])), "",
              "Handled means our code has a generic route that could complete the %s; whether that route is right is what the "
              "status says (a hypothesis can be handled by a reading the evidence contradicts)." % unit[:-1], ""]
    groups = cov.get("public_event_objective_groups")
    if sub == "public_event_objectives" and groups:
        lines += ["Coverage by kind of event (an event belongs to the first definition file that names it; `no_definition` events have none and "
                  "cannot be started on this server, `no_event_row` objectives name an event the client table lacks):", "",
                  "| events | event rows | objectives | handled generically | scripted | no event row | not handled |", "|---|---:|---:|---:|---:|---:|---:|"]
        for g, c in groups.items():
            lines.append("| %s | %d | %d | %d | %d | %d | %d |" % (g, c["events"], c["rows"], c["handled"], c["scripted"], c.get("no_event", 0), c["unhandled"]))
        lines += [""]
    # per value table
    scripted = sub == "public_event_objectives"
    lines += ["| %s | name | status | %s | handled |%s consumers |" % (reg["values_field"], unit, " scripted |" if scripted else ""),
              "|---:|---|---|---:|---:|%s---|" % ("---:|" if scripted else "")]
    for v in sorted(vals, key=int):
        e = vals[v]
        c = covs.get(v, {"rows": 0, "handled": 0})
        if sub not in ("quest_objectives", "creature_properties") and c["rows"] == 0 and e["status"] in ("unknown", "hypothesis") and not e["consumers"]:
            continue  # unused types without a consumer: counted above, listed in the registry
        cons = ", ".join("`%s`" % x.split(" ")[0] for x in e["consumers"][:2]) + (" +%d" % (len(e["consumers"]) - 2) if len(e["consumers"]) > 2 else "")
        lines.append("| %s | %s | %s | %d | %s |%s %s |" % (v, e["name"], e["status"], c["rows"], pct(c["handled"], c["rows"]) if c["rows"] else "",
                                                          " %d |" % c.get("scripted", 0) if scripted else "", cons))
    if sub not in ("quest_objectives", "creature_properties"):
        unused = [v for v in vals if covs.get(v, {"rows": 0})["rows"] == 0]
        source = {"prerequisites": "PrerequisiteType.tbl", "public_event_objectives": "the client's PublicEventObjectiveType enum"}.get(
            sub, "the client's SpellEffectType enum")
        lines += ["", "Types in %s that no %s row uses (%d) are in the registry but not in this table." % (source, reg["table"], len(unused))]
    if any("static_handled" in c for c in covs.values()):
        static = sum(c.get("static_handled", 0) for c in covs.values())
        lines += ["", "`EffectCoverage.outcome/1` classifies %d of the %d rows as handled or visual for telemetry and the portal. "
                  "The dispatch check handles %d. A row can be classified as handled even when its conditions prevent it from "
                  "running, as with self-targeted crowd control. The caster can also run a row that the classification misses." %
                  (static, rows, handled)]
    lines.append("")
    # a subsystem whose meaning lives in its fields (creature properties): list them
    if reg.get("static_coverage"):
        lines += ["### Fields", "", "| field | meaning | status |", "|---|---|---|"]
        for fname, e in reg["fields"].items():
            lines.append("| %s | %s | %s |" % (fname, e["meaning"].replace("|", "\\|"), e["status"]))
        lines.append("")
    # per-type data columns that are established or probable
    strong_cols = [(v, c, ce) for v in sorted(vals, key=int) for c, ce in sorted(vals[v].get("columns", {}).items())
                   if ce["status"] in ("established", "probable")]
    if any(vals[v].get("columns") for v in vals):
        lines += ["### Per-type data columns: established or probable", "",
                  "Every type's used columns have an entry in the registry (with the data's statistics and the tooltips that print "
                  "them); these are the ones whose meaning is settled or strongly supported.", "",
                  "| %s | column | meaning | status |" % reg["values_field"], "|---:|---|---|---|"]
        for v, c, ce in strong_cols:
            lines.append("| %s %s | %s | %s | %s |" % (v, vals[v]["name"], c, ce["meaning"].replace("|", "\\|"), ce["status"]))
        lines.append("")
    # generalisation failures for established / probable values
    fails = [(v, covs[v]) for v in sorted(strong, key=int) if v in covs and (covs[v]["unhandled_count"] or covs[v]["errors"])]
    lines += ["### Generalisation test: established or probable values with %s we don't handle" % unit, ""]
    if fails:
        lines += ["| %s | name | unhandled | errors | sample ids |" % reg["values_field"], "|---:|---|---:|---:|---|"]
        for v, c in fails:
            lines.append("| %s | %s | %d of %d | %d | %s |" % (v, vals[v]["name"], c["unhandled_count"], c["rows"], len(c["errors"]),
                                                          ", ".join(str(x) for x in c["unhandled_sample"][:8])))
    else:
        lines.append("None.")
    lines.append("")
    # special cases
    lines += ["### Special cases (per-id code paths)", ""]
    if specials:
        lines += ["| where | kind | ids | issue |", "|---|---|---|---|"]
        for f in specials:
            lines.append("| `%s:%d` | %s `%s` | %s | %s |" % (f["file"], f["line"], f["kind"], f["text"].replace("|", "\\|"),
                                                       ", ".join(f["ids"][:8]) + (" ..." if len(f["ids"]) > 8 else ""), f["issue"] or "**unlisted**"))
    else:
        lines.append("The lint finds none in %s." % ", ".join("`%s`" % g for g in reg.get("lint", {}).get("files", [])))
    outside = [(v, sc) for v, e in vals.items() for sc in e.get("special_cases", []) if not any(f["file"] == sc["where"] and f["issue"] == sc["issue"] for f in specials)]
    if outside:
        lines += ["", "Registered outside the linted files:", ""]
        for v, sc in outside:
            lines.append("* `%s` (`%s`), value %s: %s (%s)" % (sc["where"], sc["match"], v, sc["reason"], sc["issue"]))
    lines.append("")
    # differential
    if "differential" in reg:
        d = reg["differential"]
        if sub == "prerequisites":
            intro = ("The client's own prerequisite evaluator runs under the Unicorn emulator on sampled real rows and character states "
                     "(`%s`); `%s` replays the recorded verdicts against our evaluator. Types modelled: %s. Known differences: %d." % (
                         d["tool"], d["test"], ", ".join(str(t) for t in d["covered_types"]), len(d["known"])))
        elif sub == "public_event_objectives":
            fns = ", ".join("%s (`%s`)" % (f["name"], f["address"]) for f in d.get("client_functions", []))
            intro = ("The client's own display methods of `PublicEventObjective` (%s) run under the Unicorn emulator (`%s`, via `%s`) on a fake "
                     "objective built from a row and a status; `%s` replays what the client answered for sampled real rows and a synthetic grid of "
                     "every type, flag and status shape against `BezgelorWorld.ClientObjectiveDisplay`, our model of what the tracker shows. "
                     "Known differences: %d." % (fns, d["oracle"], d["tool"], d["test"], len(d["known"])))
        else:
            fns = ", ".join("%s (`%s`)" % (f["name"], f["address"]) for f in d.get("client_functions", []))
            intro = ("The client's own effect value formula runs under the Unicorn emulator (`%s`, functions %s) on sampled real "
                     "rows and unit states (`%s`); `%s` replays the recorded values against `DamageCalculator.base_value/3` and "
                     "`level_budget/1`. Types covered: %s. Known differences: %d." % (
                         d["oracle"], fns, d["tool"], d["test"], ", ".join(str(t) for t in d["covered_types"]), len(d["known"])))
        lines += ["### Client differential", "", intro, ""]
        if d.get("found"):
            lines += ["Differences the differential found and we fixed:", ""] + ["* %s" % x for x in d["found"]] + [""]
        if d.get("known"):
            lines += ["Recorded differences:", ""] + ["* %s" % k["reason"] for k in d["known"]] + [""]
        fx = os.path.join(ROOT, d["fixture"])
        if os.path.exists(fx):
            with open(fx) as f:
                doc = json.load(f)
            lines += ["Recorded: %d cases over %d of the %d eligible rows%s (client %s, seed %d)." % (
                len(doc["cases"]), doc["sampled_rows"], doc["eligible_rows"],
                " and %d grid cases" % len(doc["grid"]) if "grid" in doc else "", doc["client_build"], doc["seed"]), ""]
    # unknowns
    unk = [v for v in sorted(vals, key=int) if vals[v]["status"] == "unknown" and covs.get(v, {}).get("rows", 0)]
    if unk:
        lines += ["### Open questions: values the data uses whose meaning is unknown", ""]
        limit = 25
        shown = sorted(unk, key=lambda v: -covs[v]["rows"])[:limit] if len(unk) > limit else unk
        for v in shown:
            lines.append("* **%s %s** (%d %s): %s" % (v, vals[v]["name"], covs[v]["rows"], unit, vals[v]["next_experiment"] or vals[v]["meaning"]))
        if len(unk) > limit:
            rest = sorted(set(unk) - set(shown), key=int)
            lines.append("* and %d more with %d %s between them: %s." % (
                len(rest), sum(covs[v]["rows"] for v in rest), unit, ", ".join("%s %s" % (v, vals[v]["name"]) for v in rest)))
        lines.append("")
    return lines


def render(regs, cov, lints):
    out = ["# Semantic registry", "",
           "<!-- Generated by tools/semantics/report.py from apps/bezgelor_data/priv/semantics; do not edit by hand. -->", "",
           "An emulator has to reconstruct what every field of the game's data means. The risk is a model that reproduces the "
           "cases it was shown and grows special cases for the rest: increasingly coherent while increasingly wrong. This page "
           "tracks what we know about the meaning of five generic subsystems, how sure we are, and how much of the real data our "
           "implementation handles without per-id code. The format is defined in "
           "[docs/design/semantic-registry.md](../design/semantic-registry.md); data provenance (where values come from) is "
           "in [wildstar-delta.md](wildstar-delta.md).", "",
           "Statuses: **established** (the client's code or several independent sources agree), **probable** (one strong source, "
           "nothing against), **hypothesis** (a candidate meaning with some evidence), **unknown**.", "",
           "## Summary", "",
           "| subsystem | values | established | probable | hypothesis | unknown | handled generically | special cases |",
           "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for sub in SUBSYSTEMS:
        reg = regs[sub]
        c = {s: sum(1 for e in reg["values"].values() if e["status"] == s) for s in STATUSES}
        covs = coverage_of(sub, reg, cov)
        rows = sum(x["rows"] for x in covs.values())
        h = sum(x["handled"] for x in covs.values())
        out.append("| %s | %d | %s | %d of %d (%s) | %d |" % (reg["title"], len(reg["values"]), " | ".join(str(c[s]) for s in STATUSES),
                                                         h, rows, pct(h, rows), len(lints[sub])))
    out.append("")
    for sub in SUBSYSTEMS:
        out += subsystem_section(sub, regs[sub], cov, lints[sub])
    out += ["Updated automatically from the registry data; see [how](../design/semantic-registry.md).", "",
            "<!-- To reproduce:",
            "cd apps/bezgelor_world && SEMANTICS_WRITE=1 mix test test/semantics/generalisation_test.exs   # coverage.json",
            "python3 -I tools/semantics/report.py                                                          # this page",
            "python3 -I tools/semantics/report.py --check                                                  # stale page, bad entries, unlisted special cases",
            "$XDG_DATA_HOME/bezgelor/re/ghidra/venv/bin/python -I tools/semantics/prereq_differential.py <WildStar64.exe>   # client verdicts (needs the client)",
            "$XDG_DATA_HOME/bezgelor/re/ghidra/venv/bin/python -I tools/semantics/effect_differential.py <WildStar64.exe>   # client effect values (needs the client)",
            "-->", ""]
    return "\n".join(out)


LEFT_OUT = """NOT CHECKED: new references to event objective ids in the content scripts (scripts/**/*.ex). They
need the client table %s, which is not here (it is extracted from a client, see
tools/extract/README.md). Everything else runs: the entries, the special cases of the generic modules, and
the references the page already lists, found again by their ids. If you added an event objective id to a
content script, say so in the pull request: someone with the client tables has to check it and update the page.
"""


def main():
    if "--lint" in sys.argv:  # lint one file and print the findings (used by the data-app test)
        path = sys.argv[sys.argv.index("--lint") + 1]
        print(json.dumps([{"line": n, "kind": k, "text": t, "ids": i} for n, k, t, i in lint_file(path)]))
        return
    if "--lint-objectives" in sys.argv:  # the content-script lint on one file (used by the data-app test)
        path = sys.argv[sys.argv.index("--lint-objectives") + 1]
        event_of = objective_event_map(load("public_event_objectives.json"))
        if event_of is None:
            sys.exit("--lint-objectives needs public_event_objectives.json, extracted from a client (tools/extract/README.md)")
        print(json.dumps([{"line": n, "kind": k, "text": t, "ids": i} for n, k, t, i in lint_objective_file(path, event_of)]))
        return
    check = "--check" in sys.argv
    compare_page = "--no-page" not in sys.argv
    regs = {sub: load(sub + ".json") for sub in SUBSYSTEMS}
    for sub in SUBSYSTEMS:
        if objective_event_map(regs[sub]) is None:
            print(LEFT_OUT % os.path.basename(regs[sub]["lint"]["objective_ids"]["file"]))
    cov = load("coverage.json") if os.path.exists(os.path.join(SEM, "coverage.json")) else {}
    problems, lints = [], {}
    for sub in SUBSYSTEMS:
        problems += validate(sub, regs[sub])
        findings, stale = lint(sub, regs[sub])
        lints[sub] = findings
        problems += stale
        problems += ["%s: per-id code path not in the registry: %s:%d %s `%s` (add it to the value's special_cases with an issue)" % (
            sub, f["file"], f["line"], f["kind"], f["text"]) for f in findings if not f["issue"]]
    page = render(regs, cov, lints)
    if check:
        if compare_page and (not os.path.exists(OUT) or open(OUT).read() != page):
            problems.append("docs/community/semantic-registry.md is stale: run `python3 -I tools/semantics/report.py` and commit the page "
                            "(it needs only this repository)")
        for p in problems:
            print(p)
        sys.exit(1 if problems else 0)
    with open(OUT, "w") as f:
        f.write(page)
    for p in problems:
        print("warning:", p)
    print("wrote %s" % os.path.relpath(OUT, ROOT))


if __name__ == "__main__":
    main()
