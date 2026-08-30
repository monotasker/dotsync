#!/usr/bin/env bash
#
# Sync personal dotfile git repositories: pull --rebase, then push.
#
# Reads repository configuration from config.yaml. Supports adding new repos via "dotsync add" command.
#
# Usage:
#   dotsync             # sync all configured repos
#   dotsync add PATH LABEL  # register a new repo
#

CONFIG_FILE="$HOME/.local/bin/dotsync/config.yaml"

if [[ ! -f "$CONFIG_FILE" ]]; then
  echo "Error: Configuration file not found: $CONFIG_FILE" >&2
  echo "Create it with: dotsync add PATH LABEL" >&2
  exit 1
fi

if ! command -v yq &>/dev/null; then
  echo "Error: yq is required but not installed. Install with: pip install yq" >&2
  exit 1
fi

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
  local name="$1"

  echo "Do you want to:"
  echo "1) open lazygit to resolve"
  echo "2) skip pull and continue with local commit"
  echo "3) skip this config"
  read -r -p "[choose 1-3]: " lazy </dev/tty
  case ${lazy:-} in
  "1")
    # Must not inherit the main loop's stdin (repo list pipe).
    lazygit </dev/tty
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
    echo "Skipping $name sync..."
    return 3
    ;;
  *)
    return 1
    ;;
  esac
}

# Parse YAML configuration and extract repositories
get_repos() {
  yq '.repositories[] | select(.enabled != false) | .path + " " + .label' "$CONFIG_FILE" -r
}

handle_config() {
  local path=$1
  local name=$2

  # Expand ~ in path if needed
  path="$(eval echo \$path)"

  msg_bold "Syncing $name======================================="

  # Check if directory exists and is a git repo
  if [[ ! -d $path ]]; then
    msg_err "Directory not found: $path (skipping $name)"
    return
  fi

  if [[ ! -d "$path/.git" ]]; then
    msg_err "Not a git repository: $path (skipping $name)"
    return
  fi

  # Change to repo directory
  cd "$path" || {
    msg_err "Could not change to directory: $path"
    return
  }

  pull_or_fail "$name"
  local pull_status=$?
  if [[ $pull_status -eq 0 ]]; then
    push_or_fail "$path" "$name"
  elif [[ $pull_status -eq 1 ]]; then
    msg_err "Something went wrong with the pull attempt; skipping $name"
  elif [[ $pull_status -eq 2 ]]; then
    echo "Skipping pull but continuing with local commit..."
    push_or_fail "$path" "$name"
  elif [[ $pull_status -eq 3 ]]; then
    echo "Skipping $name sync..."
  fi
}

pull_or_fail() {
  local name="$1"

  msg_bold "Pulling changes for $name..."
  git pull --rebase
  local status=$?

  if [[ $status -ne 0 ]]; then
    echo "Error: git pull failed. Would you like to resolve manually?" >&2
    handle_pull_failure "$name"
    return $?
  fi

  return 0
}

push_or_fail() {
  local path="$1"
  local name="$2"

  msg_bold "Pushing changes for $name..."
  git push
  local status=$?

  if [[ $status -ne 0 ]]; then
    echo "Error: git push failed. Would you like to resolve manually?" >&2
    return 1
  fi

  msg_ok "Successfully pushed changes for $name"
}

add_repo() {
  local path="$1"
  local label="$2"

  if [[ -z "$path" || -z "$label" ]]; then
    echo "Usage: dotsync add PATH LABEL" >&2
    echo "Example: dotsync add ~/projects/myrepo myrepo" >&2
    return 1
  fi

  # Expand ~ in path if needed
  full_path=$(realpath "$path" 2>/dev/null)

  if [[ $? -ne 0 ]]; then
    echo "Error: Path '$path' does not exist or is inaccessible." >&2
    return 1
  fi

  if [[ ! -d "$full_path/.git" ]]; then
    echo "Error: Not a git repository: $full_path" >&2
    return 1
  fi

  # Strip $HOME prefix to get relative path
  rel_path="${full_path#$HOME/}"

  # If the path starts with $HOME/, remove it; else, warn and use full path
  if [[ "$rel_path" == "$full_path" ]]; then
    echo "Warning: Path '$path' is not under \$HOME. Using absolute path (not recommended)."
    >&2
  fi

  # Check if label already exists
  existing_label=$(yq '.repositories[] | select(.label == "'"$label"'" ) | .label' "$CONFIG_FILE" -r)
  if [[ -n "$existing_label" ]]; then
    echo "Error: Label '$label' already exists in configuration." >&2
    return 1
  fi

  # Check if path already exists
  existing_path=$(yq '.repositories[] | select(.path == "'"$path"'" ) | .path' "$CONFIG_FILE" -r)
  if [[ -n "$existing_path" ]]; then
    echo "Error: Path '$path' already exists in configuration." >&2
    return 1
  fi

  # Add new repository to config
  yq '.repositories += [{"path": "'"$rel_path"'", "label": "'"$label"'"}]' "$CONFIG_FILE" -i
  echo "Added: $label -> $rel_path"
}

# Main script logic
if [[ $# -eq 0 ]]; then
  # Sync all repositories. Load lines first so git/lazygit cannot steal
  # bytes from the while-read stdin (classic "truncated next path" bug).
  mapfile -t repo_lines < <(get_repos)
  for line in "${repo_lines[@]}"; do
    read -r path label <<< "$line"
    handle_config "$HOME/$path" "$label"
  done
elif [[ "$1" == "add" ]]; then
  # Add new repository
  shift
  add_repo "$@"
else
  echo "Usage: dotsync.sh [add PATH LABEL]"
  echo "       dotsync.sh      - sync all configured repositories"
  echo "       dotsync.sh add PATH LABEL - add a new repository to config"
  exit 1
fi
