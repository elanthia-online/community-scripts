<!-- Title: type(script): vX.Y.Z what changed   e.g. fix(forge): v2.4.1 stop re-targeting a dead creature -->

## What changed and why

## Checked

- [ ] `ruby bin/validate --base "$(git merge-base FETCH_HEAD HEAD)" --head HEAD` passes locally, after `git fetch https://github.com/elanthia-online/community-scripts main` (see CONTRIBUTING.md)
- [ ] The header's `version` is higher than on `main` (new scripts: header has author, game, tags, version)
- [ ] Tested in game (say which game and roughly what you ran)
