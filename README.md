# Community scripts

The community script repository for [Lich](https://github.com/elanthia-online/lich-5): the scripts
that used to be published only on Tillmen's repository server (`;repository`), now published through
pull requests. Design: [lich-5#1678](https://github.com/elanthia-online/lich-5/issues/1678).

`elanthia-online/scripts` and `elanthia-online/dr-scripts` stay the curated repositories with their own
review standards. This one is for everyone else's scripts: an owner's updates to their own script merge
on their own once the checks pass; new scripts and changes to someone else's script get a review.

## Layout

```
scripts/gs/<name>.lic     GemStone IV scripts
scripts/dr/<name>.lic     DragonRealms scripts
scripts/any/<name>.lic    scripts that run in both games
data/<game>/<name>/...    files a script ships with (optional; kept here, not installed by jinx or ;repository)
archive/<game>/<name>.lic retired scripts: scripts leave scripts/ only by moving here
owners.yaml               who may publish which script (source of truth)
```

The old server kept one namespace per game, and 32 names existed in both (`forge`, `pick`,
`healme` ...), so the games have separate directories here as well (20 names are in both `gs/` and
`dr/` here). Lich picks the directory for the game you are logged in to. A script for both games goes
in `scripts/any/`, once: `;repository` and both jinx repositories list it for either game. A name in
`any/` can't also be in `gs/` or `dr/`. Moving a script into `any/` gets a team review, and the team
moves its `owners.yaml` entry to `any/<name>.lic`.


## Uploads to the old server

While the old repository server still takes uploads, `elanthia-online/lich_repo_mirror` (private)
archives them, and `sync.yml` copies them here every three hours as a pull request from
`eo-review-bot` on a `sync/` branch:
updates and new uploads go to `scripts/` (a script the server lists for both games, to `scripts/any/`).
The sync skips a name a curated repository ships, for either game when the script is in `any/`: `multi`
and `schedule` are in `dr-scripts`, so their uploads to the server don't come here even for
GemStone; their authors publish updates here by pull request. A script from the original import moves
to `archive/` when the server stops listing it; a script first uploaded after the import is not archived automatically
when it leaves the server, and a maintainer archives it if it should go.
Only scripts nobody has claimed are touched; a claimed script is updated by its owner here. The
bot merges these PRs itself once `validate` passes. `validate` only checks their paths, ownership,
names and archive rules (an archived script is never edited or deleted, and a script leaves
`scripts/` only by moving to `archive/` unchanged), because what authors uploaded to the server was
already live for players and most of it predates this repository's header rules. The bot refuses a sync that touches a claimed script (also
one claimed on `main` while the sync waits to merge), contains a commit it didn't write, or fails
`validate`; the automerge run goes red and the bot comments with the reason. No new sync is opened
until that PR is merged or closed.

## Installing scripts

The site this repository publishes is a [jinx](https://github.com/elanthia-online/scripts/blob/master/scripts/jinx.lic)
repository per game, in the same format as EO's curated repositories, so it works with the client you already have:

```
;jinx repo add community-gs https://community-scripts.elanthia.online/gs
;jinx repo add community-dr https://community-scripts.elanthia.online/dr
;jinx script install --repo=community-gs forge
```

`index.json` at the site root is the listing [script-registry](https://github.com/elanthia-online/script-registry)
reads; `;repository` v3 (repository.lic, in progress) will install through the registry. Files under `data/` are not
published.

## Publishing a script

1. Fork, branch, add or change `scripts/<game>/<name>.lic` (and `data/<game>/<name>/` if needed),
   where `<game>` is `gs`, `dr` or `any`.
2. Give the script a header. The fields the checks read, in a `=begin ... =end` block or leading `#` lines:

   ```
   =begin
     What the script does, in a sentence or two.
     author: YourName
     game: gs | dr | any
     tags: hunting, utility
     version: 1.2.3
     required: Lich >= 5.12   (optional)
   =end
   ```

3. Open a pull request with a [Conventional Commits](https://www.conventionalcommits.org/) title that
   carries the version, e.g. `feat(forge): v2.4.0 add --flee` or `fix(herbhunt): v1.4.1 wait for hands`
   (a convention; no check enforces it).

A curated repository may already ship a script of the name you pick. Nothing blocks that here, but
`;repository` v3 (in progress) installs `elanthia-online/scripts`' one for a bare name, and on DragonRealms Lich syncs
all of `dr-scripts` into the same scripts folder, replacing a file of the same name. So pick a name
neither uses.

What the checks require is in [CONTRIBUTING.md](CONTRIBUTING.md). Until uploading from inside Lich
exists, GitHub's web editor works: open `scripts/gs/` (or `dr/`, `any/`), **Add file → Upload files**, and GitHub forks
the repository and opens the pull request for you.

### Who may merge what

| Change | Opened by | Result |
|---|---|---|
| Update to a script | one of its owners in `owners.yaml` | merges on its own once the checks pass and nothing is flagged |
| Move a script into `scripts/any/` | anyone | team review (the move is new to `any/`); the team re-keys `owners.yaml` |
| Update to a script | anyone else | needs approval from an owner or the team |
| New script | anyone | review by `@elanthia-online/community-scripts-reviewers`, who add the author to `owners.yaml` |
| Retire a script (move to `archive/`) | an owner | merges on its own |
| Delete an archived script | anyone | team review (the team removes archived scripts on request) |
| Server sync (`sync/` branch) | `eo-review-bot` | merged by the bot once `validate --sync` passes (above) |
| `owners.yaml`, `.github/`, tooling | anyone | team review, never automatic |

Imported scripts have no owner yet. To claim one you wrote on the old server, open a
[claim issue](../../issues/new?template=claim-script.yml); the team verifies and adds you to `owners.yaml`.

## Where the scripts came from

The scripts published on the old server were imported on 2026-12-17 from its complete mirror
([FarFigNewGut/lich_repo_mirror](https://github.com/FarFigNewGut/lich_repo_mirror)) at the commit
recorded in `owners.yaml`, minus scripts the curated repositories already ship. Each script's
`legacy_author` is the account that uploaded it to the old server, from the server's own list
(captured 2026-12-19), or `nobody`, the server's name for an unknown author, for a script it no
longer lists. When the script's header names someone else, that's kept as `header_author`. A claim is
checked against both. [docs/import-report.md](docs/import-report.md) has what the
import found. Authors who do not want a script published here can ask for it to be moved to
`archive/` or removed with the [removal issue template](../../issues/new?template=remove-script.yml);
see CONTRIBUTING.md.

## Automation

`eo-review-bot`, an Elanthia Online GitHub App, approves and merges eligible pull requests (or turns on
auto-merge when GitHub won't merge yet), merges its own server-sync pull requests through a ruleset
bypass, opens the CODEOWNERS pull request, and asks script-registry to rebuild. A second ruleset lets
only the App push `sync/` branches. Its Client ID is public and written in
`automerge.yml`, `codeowners.yml`, `publish.yml` and `sync.yml` (`REVIEW_BOT_CLIENT_ID`); only its
private key is a secret (`REVIEW_BOT_PRIVATE_KEY`, in the `review-bot` environment, which only `main` can
use; don't add it as a repository secret, which any branch could read). No personal access tokens are used.

## License

The tooling in `bin/`, `lib/` and `.github/` is BSD 3-Clause ([LICENSE](LICENSE)). Each script remains
under its author's terms; the header is the place to state them.
