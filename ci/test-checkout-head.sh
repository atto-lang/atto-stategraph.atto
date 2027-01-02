#!/usr/bin/env bash
# Isolated Git fixtures for the source identity preflight. No guest execution.
set -euo pipefail
script="$(cd "$(dirname "$0")/.." && pwd -P)/scripts/verify_ci_checkout_head.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
for key in "${!GIT_@}"; do unset "$key"; done
unset EXPECTED_HEAD
cd "$work"
mkdir repo
cd repo
git init -q
git config user.email ci-fixture@example.invalid
git config user.name 'CI Fixture'
printf 'fnc main(): int { return 1; }\n' >source.atto
git add source.atto
git commit -qm initial
original=$(git rev-parse HEAD)
head=$original

reset_fixture() {
  cd "$work/repo"
  git reset --hard -q "$original"
  # The case-collision probe deliberately enables core.ignorecase. On Linux
  # an untracked SOURCE.atto can then survive a normal git clean.
  git -c core.ignorecase=false clean -qfdx
  git show "$original:source.atto" >source.atto
  head=$original
}
commit_fixture() {
  git add -A
  git commit -qm fixture --allow-empty
  head=$(git rev-parse HEAD)
}
accept() {
  EXPECTED_HEAD="$head" bash "$script" >"$work/output"
  grep -Fx "EXACT_SOURCE_HEAD=$head" "$work/output"
  grep -Fx "EXACT_SOURCE_TREE=$(git rev-parse 'HEAD^{tree}')" "$work/output"
}
deny() {
  local reason=$1 rc=0
  shift
  env EXPECTED_HEAD="$head" "$@" bash "$script" >"$work/output" 2>"$work/error" || rc=$?
  if [[ $rc != 65 ]] || ! grep -Fq "$reason" "$work/error" || grep -q 'EXACT_SOURCE_HEAD=' "$work/output"; then
    cat "$work/output" "$work/error" >&2
    printf 'expected rejection (%s), got %d\n' "$reason" "$rc" >&2
    exit 1
  fi
}
dirty='checkout has staged, modified or untracked files'
accept
deny 'does not match' EXPECTED_HEAD="$(printf '%040d' 0)"
commit_fixture
[[ "$head" != "$original" && "$(git rev-parse 'HEAD^{tree}')" == "$(git rev-parse 'HEAD~1^{tree}')" ]]
deny 'does not match' EXPECTED_HEAD="$original"
reset_fixture
deny 'malformed expected commit' env -u EXPECTED_HEAD
for invalid in '' "$(printf 'A%.0s' {1..40})" "$(printf '%039d' 0)" "$head"$'\n'; do
  deny 'malformed expected commit' EXPECTED_HEAD="$invalid"
done
deny 'inherited Git control environment' GIT_DIR="$PWD/.git"
mkdir nested
(cd nested && deny 'not at checkout root')
printf 'modified\n' >source.atto
deny 'physical source bytes differ from HEAD'
git add source.atto
deny "$dirty"
reset_fixture
touch foreign.atto
deny "$dirty"
reset_fixture
echo ignored.atto >.gitignore
commit_fixture
touch ignored.atto
deny 'checkout has ignored files'
reset_fixture

for flag in assume-unchanged skip-worktree; do
  git update-index "--$flag" source.atto
  echo changed >source.atto
  deny 'unsafe Git index flags'
  git update-index "--no-$flag" source.atto
  reset_fixture
done
printf '#!/bin/sh\necho hello\n' >run.sh
chmod 644 run.sh
commit_fixture
chmod 755 run.sh
git config core.filemode false
deny 'tracked executable mode differs from HEAD'
git config core.filemode true
reset_fixture
ln -s source.atto source-alias.atto
commit_fixture
accept
unlink source-alias.atto
printf 'source.atto' >source-alias.atto
git config core.symlinks false
deny 'tracked symlink type differs from HEAD'
git config core.symlinks true
reset_fixture
git config core.ignorecase true
echo extra >SOURCE.atto
if [[ SOURCE.atto -ef source.atto ]]; then
  # Case-folding filesystems modify the original source.
  deny 'physical source bytes differ from HEAD'
else
  deny "$dirty"
fi
reset_fixture
git config core.filemode false
git config core.symlinks false
git config core.checkstat minimal
git config core.trustctime false
git config core.untrackedCache true
accept
git config core.ignorecase false
git config core.filemode true
git config core.symlinks true
printf 'source.atto filter=scrub\n' >.gitattributes
commit_fixture
printf '#!/bin/sh\ntouch ../filter-invoked\nsed s/9/1/g\n' >../cleaner.sh
chmod +x ../cleaner.sh
git config filter.scrub.clean ../cleaner.sh
printf 'fnc main(): int { return 9; }\n' >source.atto
[[ -z "$(git status --porcelain=v1)" && -f ../filter-invoked ]]
unlink ../filter-invoked
deny 'physical source bytes differ from HEAD'
[[ ! -e ../filter-invoked ]]
git config --unset filter.scrub.clean
git checkout-index -f -- source.atto
reset_fixture
echo safe >$'line\nname\t.atto'
commit_fixture
accept
ln -s source.atto foreign.atto
deny "$dirty"
echo CHECKOUT_IDENTITY_TESTS_PASS
