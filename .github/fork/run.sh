#!/usr/bin/env bash
# Fork only (David3Ar/acorn-app). Never part of a pull request to AC40/acorn-app.
#
#   run.sh tree       the tree of the pull request: upstream base + the commits
#                     of the test branch whose subject does not start with "FORK ONLY:"
#   run.sh pictures   pictures of the screens the pull request touches,
#                     before and after, to build/fork/pictures
#   run.sh swift      tools/check.sh swift on the tree of the pull request
#   run.sh lint       tools/check.sh lint secrets on the tree of the pull request
#   run.sh app        the Acorn Dev app of the test branch, unsigned
set -euo pipefail
cd "$(dirname "$0")/../.."
top="$PWD"
out="$top/build/fork"
tree="${RUNNER_TEMP:-/tmp}/pr"
mkdir -p "$out"

base_and_commits() {
  git fetch -q --no-tags https://github.com/AC40/acorn-app.git main:refs/remotes/upstream/main
  base="$(git merge-base HEAD refs/remotes/upstream/main)"
  # macOS runs this with /bin/bash 3.2: no mapfile.
  commits=()
  while read -r c; do commits+=("$c"); done < <(git log --reverse --format='%H %s' "$base..HEAD" | awk '!($2 == "FORK" && $3 == "ONLY:") { print $1 }')
}

make_tree() {
  base_and_commits
  [ "${#commits[@]}" -gt 0 ] || { echo "::error::No commit of a pull request on this branch"; exit 1; }
  # Several steps of one job share the tree: build it once, later only go back to its head.
  if [ -f "$tree.head" ]; then
    git -C "$tree" checkout -q --detach "$(cat "$tree.head")"
    return
  fi
  git worktree add -q --detach "$tree" "$base"
  git -C "$tree" -c user.name=ci -c user.email=ci@localhost cherry-pick "${commits[@]}" >/dev/null
  git -C "$tree" rev-parse HEAD > "$tree.head"
  {
    echo "Base (upstream main): $base"
    echo "Pull request commits:"
    for c in "${commits[@]}"; do git log -1 --format='  %h %s' "$c"; done
  } | tee "$out/tree.txt"
  [ -z "${GITHUB_ENV:-}" ] || { echo "PR_TREE=$tree"; echo "PR_BASE=$base"; } >> "$GITHUB_ENV"
}

suites() {
  local names files
  names="$(git -C "$tree" diff --name-only "$base" HEAD -- 'apple/AcornKit/Sources/AcornUI/*.swift' | sed -e 's#.*/##' -e 's/\.swift$//' | paste -sd'|' -)"
  [ -n "$names" ] || { echo AcceptedPictures; return; }
  files="$(grep -lwE "($names)" "$tree"/apple/AcornKit/Tests/AcornUISnapshotTests/*.swift || true)"
  [ -n "$files" ] || { echo AcceptedPictures; return; }
  # shellcheck disable=SC2086
  awk '/@Suite\(.*\.pictures/ { want = 1; next } want && /struct / { sub(/.*struct /, ""); sub(/[ {:].*/, ""); print; want = 0 }' $files | sort -u | paste -sd'|' -
}

draw() {
  local name="$1" filter="$2"
  (cd "$tree/apple/AcornKit" && swift build --build-tests 2>&1 | tail -n 20 &&
    TZ=Europe/Berlin ACORN_SNAPSHOT_DIR="$out/pictures/$name" swift test --skip-build --disable-keychain --no-parallel --filter "\\.($filter)/" 2>&1) > "$out/pictures-$name.log"
}

pictures() {
  make_tree
  local filter after status=0
  filter="$(suites)"
  echo "Suites: $filter" | tee -a "$out/tree.txt"
  after="$(git -C "$tree" rev-parse HEAD)"
  git -C "$tree" checkout -q --detach "$base"
  draw before "$filter" || status=$?
  git -C "$tree" checkout -q --detach "$after"
  draw after "$filter" || status=$?
  {
    echo "## Pictures ($filter)"
    echo
    (cd "$out/pictures/after" 2>/dev/null && find . -name '*.png' | sort) | while read -r f; do
      f="${f#./}"
      if [ ! -f "$out/pictures/before/$f" ]; then echo "- new: $f"
      elif ! cmp -s "$out/pictures/before/$f" "$out/pictures/after/$f"; then echo "- changed: $f"; fi
    done
    echo
    grep -hE 'recorded an issue|failed after|passed after|Test run with' "$out"/pictures-*.log | sed 's/^/    /' || true
  } > "$out/summary.md"
  cat "$out/summary.md"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"
  return "$status"
}

app() {
  base_and_commits
  cd apple
  command -v xcodegen >/dev/null || brew install xcodegen
  rm -rf Apps/Shared/ReleaseNotes && cp -R ../docs/releases Apps/Shared/ReleaseNotes
  xcodegen generate --quiet
  xcodebuild -project Acorn.xcodeproj -scheme Acorn-macOS -configuration Debug -destination 'platform=macOS' \
    -derivedDataPath "$top/build/derived" CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= build > "$out/app-build.log" 2>&1 ||
    { grep -E 'error:' "$out/app-build.log" | head -n 40; tail -n 60 "$out/app-build.log"; exit 1; }
  local plist
  plist="$(find "$top/build/derived/Build/Products/Debug" -maxdepth 3 -path '*.app/Contents/Info.plist' | head -n 1)"
  {
    echo "App: ${plist%/Contents/Info.plist}"
    echo "Bundle id: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")"
    echo "Name: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$plist")"
    echo "Commit: $(git rev-parse HEAD)"
  } | tee "$out/app.txt"
  grep -q '^Bundle id: app.acorn.mac.dev$' "$out/app.txt" || { echo "::error::The app is not Acorn Dev"; exit 1; }
}

case "${1:-}" in
  tree) make_tree ;;
  pictures) pictures ;;
  swift) make_tree; (cd "$tree" && tools/check.sh swift) 2>&1 | tee "$out/swift.log"; exit "${PIPESTATUS[0]}" ;;
  lint) (cd "$PR_TREE" && tools/check.sh lint secrets) 2>&1 | tee "$out/lint.log"; exit "${PIPESTATUS[0]}" ;;
  app) app ;;
  *) sed -n '2,10s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
