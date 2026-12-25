#!/bin/bash
# Deterministic engine for nightly tests. Keys off markers in stdin.
set -euo pipefail

input=$(cat)

if printf '%s' "$input" | grep -q 'ENGINE-DOWN'; then
  exit 1
fi

if printf '%s' "$input" | grep -q 'kind: fold'; then
  if [ -n "${FAKE_FOLD_ANSWER:-}" ]; then
    printf '%s\n' "$FAKE_FOLD_ANSWER"
    exit 0
  fi
  # Like a real model: JSON only when the prompt asks for it.
  if printf '%s' "$input" | grep -F -q '{"ok":true,"summary":'; then
    printf '%s\n' '{"ok":true,"summary":"Folded the old logs."}'
  else
    printf '%s\n' "The old logs say that work was done."
  fi
  exit 0
fi

if printf '%s' "$input" | grep -q 'kind: report'; then
  jq -nc '{
    ok: true,
    people: [
      {slug: "mia", actions: ["Filed the widget note.", "leaderboard"], results: ["The note is on main."]}
    ]
  }'
  exit 0
fi

findings='[]'
if printf '%s' "$input" | grep -q 'CLEAR-ERROR'; then
  findings=$(printf '%s' "$findings" | jq -c '. + [{
    kind: "clear-error",
    path: "notes/widget.md",
    summary: "Broken link.",
    author: "mia",
    fix: {action: "replace", old: "[[Ada]]", new: "[[Ada Admin]]"}
  }]')
fi
if printf '%s' "$input" | grep -q 'JUDGMENT-CALL'; then
  findings=$(printf '%s' "$findings" | jq -c '. + [{
    kind: "judgment",
    path: "notes/widget.md",
    summary: "Confirm the price.",
    author: "mia"
  }]')
fi
if printf '%s' "$input" | grep -q 'MONEY-FIGURE'; then
  findings=$(printf '%s' "$findings" | jq -c '. + [{
    kind: "judgment",
    path: "notes/budget.md",
    summary: "Line 2: states a $12,345.67 total and USD 400; check it.",
    author: "mia"
  }]')
fi
if printf '%s' "$input" | grep -q 'RULES-BROKEN'; then
  findings=$(printf '%s' "$findings" | jq -c '. + [{
    kind: "clear-error",
    path: "AGENTS.md",
    summary: "Do not auto-edit a rules file.",
    author: "mia",
    fix: {action: "replace", old: "RULES-BROKEN", new: "FIXED"}
  }]')
fi
if printf '%s' "$input" | grep -q 'POSSIBLE-LEAK'; then
  findings=$(printf '%s' "$findings" | jq -c '. + [{
    kind: "clear-error",
    path: "notes/leak.md",
    summary: "Possible leak: a token is in the note.",
    author: "mia",
    fix: {action: "replace", old: "SECRET-LINE", new: "gone"}
  }]')
fi
if printf '%s' "$input" | grep -q 'WRITE-NEW'; then
  findings=$(printf '%s' "$findings" | jq -c '. + [{
    kind: "clear-error",
    path: "notes/brand-new.md",
    summary: "Duplicate note.",
    author: "ada",
    fix: {action: "write", content: "See [[customers]].\n"}
  }]')
fi
if printf '%s' "$input" | grep -q 'MANY-FLAGS'; then
  findings=$(jq -nc '[
    {kind:"judgment", path:"notes/a.md", summary:"Flag one.", author:"mia"},
    {kind:"judgment", path:"notes/b.md", summary:"Flag two.", author:"mia"},
    {kind:"judgment", path:"notes/c.md", summary:"Flag three.", author:"mia"},
    {kind:"judgment", path:"notes/d.md", summary:"Flag four.", author:"mia"}
  ]')
fi

jq -nc --argjson findings "$findings" '{ok: true, findings: $findings}'
