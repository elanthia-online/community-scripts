# Contributing

## What the checks require

`validate.yml` runs `bin/validate` on the files a pull request changes. Run it yourself before pushing:

```sh
git fetch https://github.com/elanthia-online/community-scripts main
ruby bin/validate --base "$(git merge-base FETCH_HEAD HEAD)" --head HEAD   # your changes only
for t in test/test_*.rb; do ruby -Ilib "$t"; done  # the rules' own tests, as CI runs them
node --test test/automerge.test.cjs                # the auto-merge decision's tests
```

`bin/validate` compares two trees, so `--base` is the point your branch left upstream `main`: with
`--base FETCH_HEAD` on a branch that is behind (server syncs merge every three hours), everything
upstream changed since shows up as your change. This misses a version bump or name clash that landed
upstream after your branch point; CI checks against the latest `main` and catches those, or merge
upstream `main` into your branch first and use `--base FETCH_HEAD`.

**Blocking** (the pull request cannot merge):

- Only `scripts/<game>/*.lic`, `data/<game>/<script>/**` and `archive/<game>/*.lic` change, where
  `<game>` is `gs`, `dr` or `any` (both games). Any other path is blocked, except the repository's own
  files (`.github/`, `bin/`, `lib/`, `test/`, `ref/`, `docs/`, `owners.yaml`, README and the like),
  which the team reviews.
- **One name per game.** A script added to `scripts/` (by hand, by a move or by a server sync) can't
  share its name, ignoring case, with a script the same game already sees: a name in `any/` can't
  also be in `gs/` or `dr/`, and no folder holds two names that differ only by case ("names differ
  only by case"). `gs/x` and `dr/x` may coexist. Moving a script unchanged from `gs/` or `dr/` (or
  both) into `any/` is a move, like archiving, and keeps the script as it was. If two pull requests
  that each passed still merge into a clash, the site keeps listing the script that was there first,
  leaves the other out, and the publish run fails until one is archived.
- A **new** script's name matches `^[a-z0-9][a-z0-9_-]*\.lic$`. Imported scripts keep the names they
  had, mixed case included, so that `;name` keeps working for the people who use them.
- A **new** script has a header with `author`, `game` (`gs`, `dr` or `any`), `tags` and a `version`
  that parses as a version number.
- An **update** has a `version` higher than the one on `main`. A script that came from the import without
  a version or author gets them in its first update instead of being blocked for ever.
- `ruby -c` passes under the Ruby version Lich ships (`.ruby-version`).
- Only ASCII bytes, the same rule `;repository` applied before an upload.
- Size: 1 MB per script, 5 MB per data file.
- Scripts are retired by moving them to `archive/<game>/`, byte for byte, never deleted. Deleting an
  archived script is flagged for team review (below); a server sync may not do it at all.
- `owners.yaml` stays in the layout `bin/import` writes, which `validate` and the auto-merge bot both
  read: one `  <game>/<name>.lic:` line per script, its fields four spaces in (`owners`,
  `legacy_author`, `header_author`, `claimed`), `owners` as `[login, login]` or a block list of GitHub
  logins, `claimed` as a date. Anything else, or deleting or emptying the file, is blocked.

**Flags** (the checks pass, the pull request gets `needs-review` and is not merged automatically).
These look only at lines the change adds, so long-standing code never trips them:

- `eval`/`instance_eval`/`class_eval`/`module_eval`, shelling out (`system`, `exec`, `spawn`,
  backticks, `%x`, `IO.popen`, `Open3`, `Process.spawn`/`fork`), network code (`Net::HTTP`, sockets,
  `open-uri`, `OpenSSL::SSL`), file writes, deletes, renames and copies, `pack`/`unpack`,
  `Base64.decode64`, long literals.
- `require` of a gem outside Ruby's standard library.
- Lines over 1000 characters.
- Rewriting 80% or more of a script (over 20 lines) in one change. This is an estimate from distinct
  lines, so a small edit to a script made mostly of repeated lines can trip it too.

Deleting a file under `archive/` is flagged too, whatever the lines: archived scripts stay, so a
deletion is for the team to review.

RuboCop is not run. Community scripts come in many styles, and lint should not stand between an
author and publishing.

## Titles

Conventional Commits, with the script as the scope and the new version first in the subject:
`fix(forge): v2.4.1 stop re-targeting a dead creature`. Squash merges use the title as the commit
message. This is a convention the reviewers ask for; no check enforces it.

## Names

A new script can take a name a curated repository ships; nothing blocks it here. But `;repository` v3
(in progress) installs `elanthia-online/scripts`' one for a bare name (community only with `community:<name>`), and
on DragonRealms Lich syncs all of `dr-scripts` into the scripts folder, replacing a file of the same
name. So check both first.

## Owners and claims

`owners.yaml` says who may publish each script. The `@elanthia-online/community-scripts-reviewers` team edits it; pull requests that touch it are never
merged automatically. To claim a script you wrote on the old server, open an issue with the
"Claim a script" template. Verification is by whatever the team can check: the account the script
was uploaded under (`legacy_author` in `owners.yaml`) and the author name in its header
(`header_author`, when different), a character or Discord name the author has used publicly, a known
third-party copy of the script, or a recent change only the author could know. Ownership can also be transferred or shared.

## Removing a script

If you are the author of an imported script and do not want it here, open an issue. It will be moved to
`archive/` (or removed, if you prefer) and dropped from the published index.

## Security

A pull request that adds something harmful can be reverted in minutes, and the published index rebuilds
on every merge. Report anything you find privately; see the
[organisation security policy](https://github.com/elanthia-online/.github/blob/main/SECURITY.md).
