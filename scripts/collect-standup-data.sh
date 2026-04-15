#!/bin/bash
# collect-standup-data.sh — Pre-collect git data for standup automation
# Outputs structured text that gets appended to the Claude prompt.
set -uo pipefail

AUTHOR_EMAIL="user@example.com"
REPOS=(
  ~/projects/my-app
  ~/projects/frontend
  ~/projects/e2e-tests
  ~/projects/cypress-tests
  ~/projects/monorepo
)

# Try to load standup.conf
for conf in ./standup.conf /app/standup.conf ./standup.conf; do
  if [ -f "$conf" ]; then
    _email=$(grep -E '^AUTHOR_EMAIL=' "$conf" 2>/dev/null | head -1 | cut -d= -f2-)
    [ -n "$_email" ] && AUTHOR_EMAIL="$_email"
    # Parse REPOS array
    _in=false; _repos=()
    while IFS= read -r _line; do
      _t="${_line#"${_line%%[![:space:]]*}"}"
      _t="${_t%%#*}"
      _t="${_t%"${_t##*[![:space:]]}"}"
      [[ "$_t" == "REPOS=(" ]] && _in=true && continue
      $_in && [[ "$_t" == ")" ]] && break
      $_in && [ -n "$_t" ] && _repos+=("$_t")
    done < "$conf"
    [ ${#_repos[@]} -gt 0 ] && REPOS=("${_repos[@]}")
    break
  fi
done

# Date range
DOW=$(date +%u)
if [ "$DOW" -eq 1 ]; then
  SINCE=$(date -d 'last friday' '+%Y-%m-%d' 2>/dev/null || echo "$(date -d '3 days ago' '+%Y-%m-%d')")
  echo "date_range: Пт-Вс ($SINCE — сегодня)"
  echo "is_monday: true"
else
  SINCE=$(date -d 'yesterday' '+%Y-%m-%d' 2>/dev/null || echo "$(date -d '1 day ago' '+%Y-%m-%d')")
  echo "date_range: Вчера ($SINCE — сегодня)"
  echo "is_monday: false"
fi
echo "since_date: $SINCE"
echo "jql: assignee = currentUser() AND updated >= \"$SINCE\" ORDER BY updated DESC"
echo "jql_updated: assignee = currentUser() AND updated >= \"$SINCE\" ORDER BY updated DESC"
echo "jql_sprint: assignee = currentUser() AND sprint in openSprints() AND statusCategory != Done ORDER BY priority DESC, updated DESC"
echo ""

# Git activity
echo "### Git commits"
found_any=false
MISSING=()
for repo in "${REPOS[@]}"; do
  repo="${repo/#\~/$HOME}"
  name=$(basename "$repo")
  if [ ! -d "$repo/.git" ]; then
    MISSING+=("$name ($repo)")
    continue
  fi
  # -c safe.directory='*' bypasses Git's dubious-ownership check when running
  # inside a container where repo files are owned by a different host UID.
  G="git -c safe.directory='*' -C $repo"
  hashes=$(eval "$G log --author=\"$AUTHOR_EMAIL\" --since=\"$SINCE 00:00\" --until=now --no-merges --pretty=format:%H" 2>/dev/null)
  [ -z "$hashes" ] && continue
  found_any=true
  echo "#### $name"
  while IFS= read -r h; do
    [ -z "$h" ] && continue
    subject=$(eval "$G log -1 --pretty=format:%s $h" 2>/dev/null)
    short=$(eval "$G log -1 --pretty=format:%h $h" 2>/dev/null)
    echo "- commit: $short $subject"
    stat=$(eval "$G show --stat --format= $h" 2>/dev/null | sed '/^$/d' | tail -n +1 | head -20)
    if [ -n "$stat" ]; then
      echo "  diffstat:"
      echo "$stat" | sed 's/^/    /'
    fi
    files=$(eval "$G show --name-only --format= $h" 2>/dev/null | sed '/^$/d' | head -30)
    if [ -n "$files" ]; then
      echo "  files:"
      echo "$files" | sed 's/^/    - /'
    fi
  done <<< "$hashes"
  echo ""
done
$found_any || echo "(no git commits found)"
if [ ${#MISSING[@]} -gt 0 ]; then
  echo ""
  echo "### Missing repos (skipped)"
  for m in "${MISSING[@]}"; do echo "- $m"; done
fi
