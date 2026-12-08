#!/bin/bash
# Is an area folder really the company repo? Bash 3.2. No host call, no network.
#
# A folder under areas/ must be its own repo. When it is a second copy of the company repo
# (same remote, or a worktree of it), whatever a script writes "into the area" lands in the
# company repo. Scripts skip such an area, and lint reports it.
#
# Source it for the functions:
#   os_url_norm <url>                 one form for one repo: host/org/repo, lower case
#   os_area_is_company <root> <area>  exit 0 when <area> is the company repo
#   os_area_is_company_msg <name>     the one plain line that says what to do
# Or run it:
#   same-repo.sh <company-root> <area-folder>   exit 2 with that line when they are one repo
#   same-repo.sh --url <company-root> <url>     the same check for a remote URL

# The fix line. One place, so every script says the same thing.
os_area_is_company_msg() {
  printf 'areas/%s is the company repo, not an area repo. Remove the area from the area list (the Areas: line in AGENTS.md, and the folder areas/%s); the company repo is already the root.' "$1" "$1"
}

# One form for one repo. https://Host/Org/Repo.git/, git@host:org/repo and
# ssh://git@host:22/org/repo all give host/org/repo. A local path gives its real path.
os_url_norm() {
  local url=$1 rest host
  [ -n "$url" ] || return 0
  if [ -d "$url" ]; then
    (cd "$url" 2>/dev/null && pwd -P) && return 0
  fi
  url=$(printf '%s' "$url" | tr '[:upper:]' '[:lower:]')
  while [ "${url%/}" != "$url" ]; do url=${url%/}; done
  url=${url%.git}
  while [ "${url%/}" != "$url" ]; do url=${url%/}; done
  case "$url" in
    *://*)
      rest=${url#*://}
      host=${rest%%/*}
      if [ "$host" = "$rest" ]; then
        printf '%s\n' "$rest"
        return 0
      fi
      rest=${rest#*/}
      host=${host##*@}
      host=${host%%:*}
      printf '%s/%s\n' "$host" "$rest"
      ;;
    file:*|/*|./*|../*)
      printf '%s\n' "$url"
      ;;
    *:*)
      host=${url%%:*}
      case "$host" in
        */*) printf '%s\n' "$url"; return 0 ;;
      esac
      rest=${url#*:}
      rest=${rest#/}
      host=${host##*@}
      printf '%s/%s\n' "$host" "$rest"
      ;;
    *)
      printf '%s\n' "$url"
      ;;
  esac
}

# The real path of a repo's shared .git folder. Two worktrees of one repo share it.
os_git_common_dir() {
  local d
  d=$(git -C "$1" rev-parse --git-common-dir 2>/dev/null) || return 1
  case "$d" in
    /*) ;;
    *) d="$1/$d" ;;
  esac
  (cd "$d" 2>/dev/null && pwd -P)
}

# Exit 0 when <area> is the company repo: the same origin after os_url_norm, or the
# same .git folder. No origin on either side is not a match.
os_area_is_company() {
  local root=$1 area=$2 ru au rc ac
  [ -e "$area/.git" ] || return 1
  rc=$(os_git_common_dir "$root" 2>/dev/null || true)
  ac=$(os_git_common_dir "$area" 2>/dev/null || true)
  if [ -n "$rc" ] && [ "$rc" = "$ac" ]; then
    return 0
  fi
  ru=$(git -C "$root" remote get-url origin 2>/dev/null || true)
  au=$(git -C "$area" remote get-url origin 2>/dev/null || true)
  os_url_is_company "$root" "$au" "$ru"
}

# Exit 0 when <url> names the company repo. The third argument is the company origin,
# when the caller has it.
os_url_is_company() {
  local root=$1 url=$2 ru=${3-} a b
  [ $# -ge 3 ] || ru=$(git -C "$root" remote get-url origin 2>/dev/null || true)
  [ -n "$url" ] && [ -n "$ru" ] || return 1
  a=$(os_url_norm "$url")
  b=$(os_url_norm "$ru")
  [ -n "$a" ] && [ "$a" = "$b" ]
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  usage() {
    printf '%s\n' "usage: same-repo.sh <company-root> <area-folder>" "       same-repo.sh --url <company-root> <url>" >&2
    exit 1
  }
  if [ "${1:-}" = "--url" ]; then
    [ $# -eq 3 ] || usage
    if os_url_is_company "$2" "$3"; then
      printf 'refused: %s is the company repo. An area needs its own repo; the company repo is already the root.\n' "$3" >&2
      exit 2
    fi
    exit 0
  fi
  [ $# -eq 2 ] || usage
  [ -d "$1" ] && [ -d "$2" ] || usage
  if os_area_is_company "$1" "$2"; then
    printf 'refused: %s\n' "$(os_area_is_company_msg "$(basename "$2")")" >&2
    exit 2
  fi
  exit 0
fi
