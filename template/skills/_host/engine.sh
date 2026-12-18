#!/bin/bash
# Run the company's check engine (sync_engine) with nothing but its prompt. Bash 3.2.
#
# The push check, the nightly review and the reports send the engine text that people wrote:
# a note, a diff, a log. A line in that text can ask the model to do something. So the engine
# gets no tools at all: no files, no shell, no MCP servers (such as a mailbox or chat app on
# this computer), no saved session, and no rules or memory files from the folder it runs in.
# It reads its prompt on stdin and prints its answer. That is all it may do.
#
# Source it for the functions:
#   os_engine_argv <command>      sets OS_ENGINE_ARGV: the words of <command>, and for the
#                                 claude CLI the flags that take every tool away.
#                                 Exit 1 (and a line on stderr) when <command> is empty, or
#                                 asks claude for a tool, MCP server, setting or folder.
#   os_engine_spawn <in> <out> <err>
#                                 start OS_ENGINE_ARGV in the background, from a new empty
#                                 folder; stdin from <in>. $! is its process id, and
#                                 OS_ENGINE_DIR the folder: remove it after the wait.

# The claude flags that take every tool away. Later flags win, so they go last.
#   --tools ""                    no built-in tools (no Read, Write, Bash, web, agents)
#   --strict-mcp-config           no MCP servers: only those of --mcp-config, and there is none
#   --setting-sources ""          no user, project or local settings: no hooks, plugins,
#                                 permission rules or env from settings
#   --no-session-persistence      the prompt (people's notes) is not kept in a session file
#   --permission-mode default     never "auto" or "bypass" from a setting
OS_ENGINE_CLAUDE_FLAGS=(--tools "" --strict-mcp-config --setting-sources "" --no-session-persistence
  --permission-mode default)

os_engine_argv() {
  local cmd=$1 w prog noglob=0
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
  # A relative program path would break in the empty folder: make it absolute.
  case "${OS_ENGINE_ARGV[0]}" in
    /*) ;;
    */*) OS_ENGINE_ARGV[0]="$(cd "$(dirname "${OS_ENGINE_ARGV[0]}")" && pwd)/${prog}" ;;
  esac
  case "$prog" in
    claude|claude.exe|claude.cmd) ;;
    *) return 0 ;;
  esac
  # A flag that gives the engine a tool, an MCP server, settings, a folder or an agent is
  # refused, never trusted: the check must not depend on what the profile says.
  for w in "${OS_ENGINE_ARGV[@]}"; do
    case "$w" in
      --tools|--tools=*|--allowedTools|--allowedTools=*|--allowed-tools|--allowed-tools=*|\
      --mcp-config|--mcp-config=*|--settings|--settings=*|--setting-sources|--setting-sources=*|\
      --permission-mode|--permission-mode=*|--dangerously-skip-permissions|\
      --allow-dangerously-skip-permissions|--add-dir|--add-dir=*|--plugin-dir|--plugin-dir=*|\
      --agents|--agents=*|--agent|--agent=*|--permission-prompt-tool|--permission-prompt-tool=*|\
      --resume|--resume=*|-r|--continue|-c|--session-id|--session-id=*|--fork-session|--ide|--chrome)
        printf 'engine: sync_engine must not pass %s to claude: the check engine gets no tools, settings or folders\n' "$w" >&2
        OS_ENGINE_ARGV=()
        return 1
        ;;
    esac
  done
  OS_ENGINE_ARGV+=("${OS_ENGINE_CLAUDE_FLAGS[@]}")
  return 0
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
