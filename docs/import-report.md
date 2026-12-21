# Import report

`bin/import` run on 2026-12-17 against FarFigNewGut/lich_repo_mirror at `c456bc1` (recorded in
`owners.yaml`; the mirror's last sync was 2026-12-10, and the server went offline shortly after; it
came back on 2026-12-19, and its uploads now arrive as sync pull requests: see the README).
Every imported file is byte for byte the mirror's copy. The numbers match the trial run made on
2026-12-16 in the staging repository this one was built from.

| | GS | DR | Total |
|---|---|---|---|
| Scripts in the mirror | 2,160 | 217 | 2,377 |
| Skipped: a curated repository ships the same name | 0 | 48 | 48 |
| Imported | 2,160 | 169 | 2,329 |
| With a header author line | | | 1,219 |

The 48 DR skips are older copies of scripts EO's curated repositories ship today: 41 are in
`elanthia-online/dr-scripts` only (`OM.lic` matches its `om.lic` only when case is ignored), 5 are in
`elanthia-online/scripts` only (`ebounty`, `invoker`, `lnet`, `repository`, `showexits`), and 2 are in
both (`alchemy`, `noop`). DR names were checked against both repositories, GS names against `scripts`;
no GS name collided, because the mirror already drops those. That check was the import's alone:
`validate` doesn't check curated names, and the 2026-12-19 move to `scripts/any/` put `multi` and
`schedule`, which `dr-scripts` also ships, in DragonRealms' view. The registry reports both; on
DragonRealms, Lich's own sync of `dr-scripts` decides which file a player has.

At import `owners.yaml` recorded each header's author line as `legacy_author`. On 2026-12-19 that
became the account each script was uploaded under, from the old server's own list, with a header that
says something else kept as `header_author`.
The mirror's `skip_list` (three re-uploads of other people's work, two capitalisation duplicates, one
script with a security problem) had already been applied upstream.

## What the checks would say about the imported scripts

`bin/validate --all` treats every script as new, which is the strictest reading. Numbers are scripts
affected, not findings:

| Finding | Scripts | What it means for updates |
|---|---|---|
| No header, or a header without author, game, tags or version | 1,960 (516 have no header at all; 1,395 no version) | An update must add `author` and `version`; `game` and `tags` are only required of new scripts |
| Mixed-case file name | 85 | Kept as imported; the lowercase rule applies to new files only |
| Does not parse under Ruby 4.0 (`ruby -c`) | 127 | These cannot run in current Lich; an update has to fix the syntax |
| Non-ASCII bytes | 36 | An update has to replace them, as `;repository` already required |
| Over 1 MB | 2 | Hard limit; would need splitting into `data/` |
| Version header that is not a version number (`defunct`, `.5prelease`, `0.1(beta)`) | 70 | An update must use `1.2.3` form |
| Flags (risky patterns such as `eval`, shelling out, network, non-stdlib `require`) | 377 (561 findings) | Not blocking; flags only apply to lines a change adds |

None of this blocks the import itself; it describes the debt the first update to each script will
have to settle.

## Not imported, by design

- Ratings, comments and download counts: only the old server has them (lich-5#1678 §2.3).
- Author identities: `legacy_author` was the header's author line at import, which is self-reported;
  ownership is claimed and verified, not inferred. On 2026-12-19 it was replaced with the account
  each script was uploaded under, from the old server's own list, and a header that said something
  else was kept as `header_author`.
- The `scripts` and `dr-scripts` repositories' own scripts: they stay where they are and are listed by
  the registry alongside this repository.
