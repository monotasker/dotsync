#!/usr/bin/env bash
#
# Sync personal dotfile git repositories: pull --rebase, then push.
#
# Iterates over `configs` below. For each repo, runs an interactive workflow
# when pull or push fails (lazygit, skip, or commit-all). User-chosen skips are
# neutral; errors print in red, successful pushes in green.
#
# Config format: "absolute-path|short-name" (pipe-separated). Add a repo by
# appending one line to the configs array.
#

configs=(
  "$HOME/.config/zsh|zsh"
  "$HOME/.config/nvim/lua|nvim"
  "$HOME/.config/tmux|tmux"
  "$HOME/Documents/Notes|notes"
  "$HOME/Development/kcworks_knowledgebase|kcworks_knowledgebase"
)

if [[ -t 1 ]]; then
  BOLD=$'\033[1m'
  GREEN=$'\033[32m'
  RED=$'\033[31m'
  RESET=$'\033[0m'
else
  BOLD= GREEN= RED= RESET=
fi

msg_ok() { printf '%b\n' "${GREEN}${1}${RESET}"; }
msg_err() { printf '%b\n' "${RED}${1}${RESET}" >&2; }
msg_bold() { printf '%b\n' "${BOLD}${1}${RESET}"; }

git_still_broken() {
  git rev-parse -q --verify REBASE_HEAD >/dev/null 2>&1 ||
    [[ -f .git/MERGE_HEAD ]] ||
    git diff --name-only --diff-filter=U | grep -q .
}

handle_pull_failure() {
  echo "Do you want to:"
  echo "1) open lazygit to resolve"
  echo "2) skip pull and continue with local commit"
  echo "3) skip this config"
  read -r -p "[choose 1-3]: " lazy
  case ${lazy:-} in
  "1")
    lazygit
    if git_still_broken; then
      return 1
    fi
    return 0
    ;;
  "2")
    echo "Skipping pull..."
    return 2
    ;;
  "3")
    echo "Skipping config..."
    return 3
    ;;
  *) return 1 ;;
  esac
}

pull_or_fail() {
  local pull_output
  local pull_status=0

  echo "Pulling..."
  pull_output=$(git pull --rebase 2>&1) || pull_status=$?
  printf '%s\n' "$pull_output"

  if [[ $pull_status -eq 0 ]]; then
    return 0
  fi

  if grep -qi 'conflict' <<<"$pull_output"; then
    return handle_pull_failure
  elif grep -qi 'cannot pull with rebase\|Your local changes' <<<"$pull_output"; then
    msg_err "Pull blocked by local changes — commit or stash first."
    return handle_pull_failure
  elif grep -qi 'Could not read from remote\|Connection refused\|Could not resolve host' <<<"$pull_output"; then
    msg_err "Network/remote error — try again later."
  else
    msg_err "Pull failed."
    return handle_pull_failure
  fi

  return 1
}

push_or_fail() {
  local skip=0

  if [[ -n $(git status --porcelain) ]]; then
    echo "Uncommitted changes in $2 configuration."
    git status --short
    echo
    echo "Do you want to:"
    echo "  1) skip $2"
    echo "  2) open lazygit at $1"
    echo "  3) commit all changes"
    read -r -p "[choose 1-3]: " answer

    case ${answer:-} in
    "1")
      echo "Skipping $2..."
      skip=1
      ;;
    "2")
      lazygit
      if git_still_broken; then
        msg_err "Git still in a conflicted state; skipping push for $2."
        skip=1
      elif [[ -n $(git status --porcelain) ]]; then
        msg_err "Still uncommitted changes; skipping push for $2."
        skip=1
      fi
      ;;
    "3")
      read -r -p "Commit message: " msg
      if ! git add -A || ! git commit -m "$msg"; then
        msg_err "Commit failed; skipping push for $2."
        skip=1
      fi
      ;;
    *)
      msg_err "Invalid response; skipping $2..."
      skip=1
      ;;
    esac
  fi

  if [[ $skip -eq 0 ]]; then
    echo "Pushing $2..."
    if git push; then
      msg_ok "Pushed $2."
    else
      msg_err "Push failed for $2."
    fi
  fi
}

handle_config() {
  cd "$1" || {
    msg_err "Cannot cd to $1; skipping $2"
    return
  }
  git rev-parse --git-dir >/dev/null 2>&1 || {
    msg_err "$1 is not a git repo; skipping $2"
    return
  }

  msg_bold "Syncing $2======================================="
  pull_or_fail
  local pull_status=$?
  if [[ $pull_status -eq 0 ]]; then
    push_or_fail $1 $2
  elif [[ $pull_status -eq 1 ]]; then
    msg_err "Something went wrong with the pull attempt; skipping $2"
  elif [[ $pull_status -eq 2 ]]; then
    echo "Skipping pull but continuing with local commit..."
    push_or_fail $1 $2
  elif [[ $pull_status -eq 3 ]]; then
    echo "Skipping $2 sync..."
  fi
}

config_num=0
for entry in "${configs[@]}"; do
  ((config_num++)) || true
  [[ $config_num -gt 1 ]] && echo
  IFS='|' read -r path name <<<"$entry"
  handle_config "$path" "$name"
done
