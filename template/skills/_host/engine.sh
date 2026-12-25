#!/bin/bash
# Run the company's check engine (sync_engine) with nothing but its prompt. Bash 3.2.
#
# The push check, the nightly review and the reports send the engine text that people wrote:
# a note, a diff, a log. A line in that text can ask the model to do something. So the engine
# runs from a new empty folder, and the claude CLI gets no tools at all: no files, no shell, no
# MCP servers (such as a mailbox or chat app on this computer), no settings, no saved session,
# and no rules or memory files (CLAUDE.md), from that folder or the user's own.
# It reads its prompt on stdin and prints its answer. That is all it may do.
#
# Who is locked: only a command whose program is claude (claude, claude.exe, claude.cmd, any
# folder). Its flags must be on a short allow list; anything else is refused. A launcher in
# front (env, npx, bash, sh, a VAR=value word ...) is refused too, so claude cannot hide behind
# it. Any other engine (pi, a script) keeps its words and only gets the empty folder: making it
# tool-free is the job of whoever sets sync_engine. Every path in sync_engine must be absolute
# or on PATH: the engine does not run from the company folder.
#
# Not here: add-automation runs its engine with tools on purpose (an automation edits files in
# its own worktree). It does not use this file.
#
# Source it for the functions:
#   os_engine_argv <command>      sets OS_ENGINE_ARGV: the words of <command>, and for the
#                                 claude CLI the flags that take every tool away.
#                                 Exit 1 (and a line on stderr) when <command> is empty,
#                                 starts with a launcher, or gives claude a flag that is not
#                                 on the allow list.
#   os_engine_spawn <in> <out> <err>
#                                 start OS_ENGINE_ARGV in the background, from a new empty
#                                 folder; stdin from <in>. $! is its process id, and
#                                 OS_ENGINE_DIR the folder: remove it after the wait.
#   os_engine_error_label <out>   a fixed label when <out> starts with one of claude's own errors

# The claude flags that take every tool away. They go last.
#   --tools ""                    no built-in tools (no Read, Write, Bash, web, agents)
#   --strict-mcp-config           no MCP servers: only those of --mcp-config, and there is none
#   --setting-sources ""          no user, project or local settings or CLAUDE.md: no hooks,
#                                 plugins, permission rules, env or rules files
#   --no-session-persistence      the prompt (people's notes) is not kept in a session file
#   --permission-mode default     never "auto" or "bypass" from a setting
OS_ENGINE_CLAUDE_FLAGS=(--tools "" --strict-mcp-config --setting-sources "" --no-session-persistence
  --permission-mode default)

os_engine_refuse() {
  printf 'engine: %s: the check engine gets no tools, settings or folders (sync_engine)\n' "$1" >&2
  OS_ENGINE_ARGV=()
  return 1
}

os_engine_argv() {
  local cmd=$1 w prog noglob=0 i n
  OS_ENGINE_ARGV=()
  # The command is split on spaces, as before. Paths in it must not contain spaces. No glob.
  case $- in *f*) noglob=1 ;; esac
  set -f
  # shellcheck disable=SC2206
  OS_ENGINE_ARGV=( $cmd )
  [ "$noglob" = 1 ] || set +f
  if [ "${#OS_ENGINE_ARGV[@]}" -eq 0 ]; then
    printf '%s\n' "engine: no command (sync_engine in company-profile.md)" >&2
    return 1
  fi
  prog=${OS_ENGINE_ARGV[0]##*/}
  # A launcher would run claude (or anything) with no lock: refuse it, whatever comes after.
  case "$prog" in
    *=*) os_engine_refuse "a VAR=value word before the program is not allowed"; return 1 ;;
    env|npx|bunx|pnpx|npm|yarn|pnpm|node|bun|deno|bash|sh|zsh|dash|ksh|fish|sudo|doas|exec|\
    nohup|xargs|command|time|nice|script|cmd|cmd.exe|powershell|powershell.exe|pwsh|pwsh.exe)
      os_engine_refuse "a launcher ($prog) in front of the program is not allowed"; return 1 ;;
  esac
  # A relative program path would break in the empty folder: make it absolute.
  case "${OS_ENGINE_ARGV[0]}" in
    /*) ;;
    */*) OS_ENGINE_ARGV[0]="$(cd "$(dirname "${OS_ENGINE_ARGV[0]}")" && pwd)/${prog}" ;;
  esac
  case "$prog" in
    claude|claude.exe|claude.cmd) ;;
    *) return 0 ;;
  esac
  # claude: only these flags. A word that is not a flag must be the value of the one before.
  n=${#OS_ENGINE_ARGV[@]}
  i=1
  while [ "$i" -lt "$n" ]; do
    w=${OS_ENGINE_ARGV[$i]}
    case "$w" in
      -p|--print|--verbose) ;;
      --model=?*|--fallback-model=?*|--output-format=?*|--max-turns=?*|--effort=?*) ;;
      --model|--fallback-model|--output-format|--max-turns|--effort)
        i=$((i + 1))
        if [ "$i" -ge "$n" ]; then
          os_engine_refuse "$w needs a value"
          return 1
        fi
        case "${OS_ENGINE_ARGV[$i]}" in
          -*) os_engine_refuse "$w needs a value"; return 1 ;;
        esac
        ;;
      *) os_engine_refuse "claude may only get -p, --print, --verbose, --model, --fallback-model, --output-format, --max-turns and --effort, not $w"; return 1 ;;
    esac
    i=$((i + 1))
  done
  OS_ENGINE_ARGV+=("${OS_ENGINE_CLAUDE_FLAGS[@]}")
  return 0
}

# A fixed label for claude's own error on stdout (#66), never the line itself: stdout may
# also be the model's text, which can quote the notes.
os_engine_error_label() {
  local first
  first=$(sed -n '/[^[:space:]]/{p;q;}' "$1" | tr -d '\r' | tr '[:upper:]' '[:lower:]' | cut -c 1-120)
  case "$first" in
    "not logged in"*|"please run /login"*|"invalid api key"*) printf '%s' "claude is not signed in (run claude once and sign in)" ;;
    "claude ai usage limit"*|"usage limit"*|"rate limit"*|"api error: 429"*) printf '%s' "a usage or rate limit was reached" ;;
    "credit balance"*) printf '%s' "the credit balance is too low" ;;
    "api error: 529"*|"overloaded"*) printf '%s' "the model service is overloaded" ;;
  esac
}

os_engine_spawn() {
  local in=$1 out=$2 err=$3 dir
  dir=$(command mktemp -d "${TMPDIR:-/tmp}/os-engine.XXXXXX") || return 1
  chmod 700 "$dir"
  # shellcheck disable=SC2034 # read by the caller after the wait
  OS_ENGINE_DIR=$dir
  # The engine runs from an empty folder: no CLAUDE.md, AGENTS.md or memory of the company
  # folder or of any folder above it is read, and nothing it might write lands in a repo.
  ( cd "$dir" && exec "${OS_ENGINE_ARGV[@]}" ) < "$in" > "$out" 2> "$err" &
}
