# Import report (trial run)

A trial run of `bin/import`, made on 2026-12-16 in a staging copy of this repository against
FarFigNewGut/lich_repo_mirror (last mirror sync 2026-12-10; the server went offline shortly after).
The scripts are not imported here yet; the real run happens after the announcement and opt-out
window (lich-5#1678 §2.3), and its numbers replace these.

| | GS | DR | Total |
|---|---|---|---|
| Scripts in the mirror | 2,160 | 217 | 2,377 |
| Skipped: a curated repository ships the same name | 0 | 48 | 48 |
| Imported | 2,160 | 169 | 2,329 |
| With a header author (recorded as `legacy_author`) | | | 1,219 |

The 48 DR skips are older copies of scripts that live in `elanthia-online/dr-scripts` today. GS scripts
were checked against `elanthia-online/scripts`; none collided, because the mirror already drops those.
The mirror's `skip_list` (three re-uploads of other people's work, two capitalisation duplicates, one
script with a security problem) had already been applied upstream.

## What the checks would say about the imported scripts

`bin/validate --all` treats every script as new, which is the strictest reading. Numbers are scripts
affected, not findings:

| Finding | Scripts | What it means for updates |
|---|---|---|
| No header, or a header without author, game, tags or version | 1,960 (516 have no header at all; 1,380 no version) | An update must add `author` and `version`; `game` and `tags` are only required of new scripts |
| Mixed-case file name | 85 | Kept as imported; the lowercase rule applies to new files only |
| Does not parse under Ruby 4.0 (`ruby -c`) | 127 | These cannot run in current Lich; an update has to fix the syntax |
| Non-ASCII bytes | 93 | An update has to replace them, as `;repository` already required |
| Over 1 MB | 2 | Hard limit; would need splitting into `data/` |
| Version header that is not a version number (`defunct`, `.5prelease`, `0.1(beta)`) | 70 | An update must use `1.2.3` form |
| Flags (risky patterns such as `eval`, shelling out, network, non-stdlib `require`) | 561 | Not blocking; flags only apply to lines a change adds |

None of this blocks the import itself; it describes the debt the first update to each script will
have to settle.

## Not imported, by design

- Ratings, comments and download counts: only the old server has them (lich-5#1678 §2.3).
- Author identities: `legacy_author` is the header's author line, which is self-reported; ownership
  is claimed and verified, not inferred.
- The `scripts` and `dr-scripts` repositories' own scripts: they stay where they are and are listed by
  the registry alongside this repository.
