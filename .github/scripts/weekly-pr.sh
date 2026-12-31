#!/usr/bin/env bash
# Open the weekly PR: newest claude/weekly-* branch -> master, titled with a
# suggested version. The PR description becomes the release notes on merge
# (see weekly-release.yml), so the reason for the version goes in a comment.
# Usage: weekly-pr.sh           (needs GH_TOKEN and GITHUB_REPOSITORY)
#        DRY_RUN=1 weekly-pr.sh (print the PR instead of opening it)
# Run from the repository root, with all branches and tags fetched.
set -euo pipefail

base=master
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Newest weekly branch that has commits master doesn't.
branch=""
while read -r b; do
  [ "$(git rev-list --count "origin/$base..origin/$b")" -gt 0 ] || continue
  if [ -z "$branch" ]; then branch="$b"
  else echo "::warning::$b also has commits that are not in $base; only $branch is handled."; fi
done < <(git for-each-ref --sort=-refname --format='%(refname:lstrip=3)' 'refs/remotes/origin/claude/weekly-*')

if [ -z "$branch" ]; then
  echo "::notice::No weekly branch has new commits, so no PR is opened."; exit 0
fi
tip="$(git rev-parse "origin/$branch")"

# Skip if this branch has an open PR, or its latest commit already had one
# (merged by squash, or closed without merging).
if [ -z "${DRY_RUN:-}" ]; then
  seen="$(gh api "repos/$GITHUB_REPOSITORY/pulls?state=all&per_page=100&head=${GITHUB_REPOSITORY%%/*}:$branch" \
    --jq ".[] | select(.state == \"open\" or .head.sha == \"$tip\") | .html_url")"
  if [ -n "$seen" ]; then
    echo "::notice::$branch already has a PR: $(head -n1 <<<"$seen")"; exit 0
  fi
fi

prev="$(git tag --merged "origin/$base" --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -n1 || true)"
[ -n "$prev" ] || { echo "::error::No vX.Y.Z tag found on $base."; exit 1; }

# Compare the last release with what master will hold after the merge. With
# conflicts merge-tree exits 1 but still prints the tree on its first line.
merged="$(git merge-tree --write-tree "origin/$base" "origin/$branch" || true)"
merged="${merged%%$'\n'*}"

skills_in() { git ls-tree -r --name-only "$1" | awk -F/ 'NF==2 && $2=="SKILL.md"{print $1}' | sort; }
skills_in "$prev" > "$work/old"
skills_in "$merged" > "$work/new"
added="$(comm -13 "$work/old" "$work/new" | paste -sd, | sed 's/,/, /g')"
removed="$(comm -23 "$work/old" "$work/new" | paste -sd, | sed 's/,/, /g')"
git diff --name-only --no-renames "$prev" "$merged" | awk -F/ 'NF>1{print $1}' | sort -u \
  | comm -12 - "$work/new" > "$work/changed"

# Every commit since the last release that touches a skill, oldest first.
mapfile -t dirs < <(sort -u "$work/old" "$work/new"; git log --format= --name-only --no-renames "$prev..origin/$branch" -- '*/SKILL.md' | awk -F/ 'NF==2{print $1}' | sort -u)
range=("origin/$base" "origin/$branch" "^$prev")
git log --reverse --no-merges --format='- %s' "${range[@]}" -- "${dirs[@]}" > "$work/commits"
git log --no-merges --format='%s' "${range[@]}" -- "${dirs[@]}" > "$work/subjects"
git log --no-merges --format='%b' "${range[@]}" -- "${dirs[@]}" > "$work/bodies"

if [ -n "$removed" ]; then
  bump=major; why="skill removed or renamed since $prev: $removed"
elif grep -qE '^[a-z]+(\([^)]*\))?!:' "$work/subjects" || grep -qE '^BREAKING[ -]CHANGE:' "$work/bodies"; then
  bump=major; why="a commit is marked as breaking"
elif [ -n "$added" ]; then
  bump=minor; why="new skill since $prev: $added"
elif grep -qE '^feat(\([^)]*\))?:' "$work/subjects"; then
  bump=minor; why="at least one \`feat\` commit"
else
  bump=patch; why="no new or removed skill, and no commit marked \`feat\` or breaking"
fi

IFS=. read -r x y z <<<"${prev#v}"
case "$bump" in
  major) version="v$((x + 1)).0.0" ;;
  minor) version="v$x.$((y + 1)).0" ;;
  patch) version="v$x.$y.$((z + 1))" ;;
esac

if [ -s "$work/changed" ]; then
  title="Weekly fixes $version"
  { echo "## Changes"; echo; cat "$work/commits"; } > "$work/body.md"
  cat > "$work/comment.md" <<MSG
**Suggested version: $version** ($bump, up from $prev), because: $why.

Skills changed: $(sed 's/.*/`&`/' "$work/changed" | paste -sd, | sed 's/,/, /g')

- **Merging this PR publishes $version.** The PR description becomes the release notes, so edit it first if you want to.
- For another version, change it in the PR title before merging.
- To merge without publishing, remove the version from the title.
MSG
else
  title="Weekly changes (no release)"
  { echo "## Changes"; echo; git log --reverse --no-merges --format='- %s' "origin/$base..origin/$branch"; } > "$work/body.md"
  echo "No skill changed since $prev, so the title has no version and merging publishes nothing." > "$work/comment.md"
fi

if [ -n "${DRY_RUN:-}" ]; then
  printf 'BRANCH: %s\nTITLE: %s\n--- description\n%s\n--- comment\n%s\n' \
    "$branch" "$title" "$(cat "$work/body.md")" "$(cat "$work/comment.md")"
  exit 0
fi

if ! url="$(gh pr create --repo "$GITHUB_REPOSITORY" --base "$base" --head "$branch" \
    --title "$title" --body-file "$work/body.md")"; then
  echo "::error::Could not open the PR. Check that Settings > Actions > General > 'Allow GitHub Actions to create and approve pull requests' is on."
  exit 1
fi
gh pr comment "$url" --body-file "$work/comment.md"
echo "::notice::Opened $url ($title)"
