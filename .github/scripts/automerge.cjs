// Auto-merge decision for automerge.yml. Everything under `dir` was written by
// a workflow that ran the pull request's code, so it is data, not instructions:
// the PR number is checked against the run's head SHA, and findings only ever
// appear inside a code block, length-limited.
const fs = require('fs')
const path = require('path')
const yaml = require('./yaml.cjs')

const MARKER = '<!-- community-scripts-automerge -->'
const SCRIPT = /^scripts\/(gs|dr|any)\/[^/]+\.lic$/
const ARCHIVE = /^archive\/(gs|dr|any)\/[^/]+\.lic$/
const DATA = /^data\/(gs|dr|any)\/([^/]+)\/.+$/

function read (dir, name) {
  const f = path.join(dir, name)
  return fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : null
}
const clean = s => String(s ?? '').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, '').replace(/\r?\n/g, ' ').slice(0, 300)

// Which script a changed path belongs to, as an owners.yaml key, or null for
// anything that is not a script, its data or its archive copy.
function scriptKey (file) {
  let m
  if ((m = file.match(SCRIPT))) return `${m[1]}/${path.basename(file)}`
  if ((m = file.match(ARCHIVE))) return `${m[1]}/${path.basename(file)}`
  if ((m = file.match(DATA))) return `${m[1]}/${m[2]}.lic`
  return null
}

// @returns {{eligible: boolean, reasons: string[]}}
function decide ({ author, files, owners, findings, validateConclusion }) {
  const reasons = []
  if (validateConclusion !== 'success') reasons.push(`validate ${validateConclusion || 'did not finish'}`)
  const flags = findings.filter(f => f.level === 'flag')
  if (flags.length) reasons.push(`${flags.length} flag(s) for review: ${[...new Set(flags.map(f => f.kind))].join(', ')}`)
  const foreign = files.filter(f => scriptKey(f) === null)
  if (foreign.length) reasons.push(`changes outside scripts/, data/ and archive/: ${foreign.slice(0, 3).map(clean).join(', ')}${foreign.length > 3 ? ', ...' : ''}`)
  const keys = [...new Set(files.map(scriptKey).filter(Boolean))]
  if (keys.length === 0) reasons.push('no script changed')
  for (const key of keys) {
    const entry = owners?.scripts?.[key]
    if (!entry) reasons.push(`${key} is new; new scripts get a team review`)
    else if (!Array.isArray(entry.owners) || !entry.owners.map(o => String(o).toLowerCase()).includes(author.toLowerCase())) {
      reasons.push(`${key} has ${entry.owners?.length ? 'other owners' : 'no owner yet'}; needs an owner or team approval`)
    }
  }
  return { eligible: reasons.length === 0, reasons }
}

// What phase 2 managed to do, for the comment. null in phase 1.
const OUTCOME = {
  merged: 'eo-review-bot approved and merged it.',
  'auto-merge': 'eo-review-bot approved it and turned on auto-merge, because GitHub would not merge it straight away. It should merge within a few minutes; if it is still open after that, check its review status',
  unapproved: 'eo-review-bot approved it and turned on auto-merge, but GitHub had not counted that approval toward the required review yet. If it is still open in a few minutes, it needs a maintainer to approve it',
  moved: 'eo-review-bot did not merge it: a newer commit arrived first, so its approval was withdrawn. That commit is checked on its own.',
  pending: 'eo-review-bot approved it, but GitHub would not merge it yet. A maintainer can merge it',
  failed: 'eo-review-bot could not approve or merge it. A maintainer can review and merge it'
}

// Outcomes a maintainer may need to follow up on; their text ends in a run link.
const LINK_RUN = new Set(['auto-merge', 'unapproved', 'pending', 'failed'])

function body ({ eligible, reasons, author, outcome, runUrl }) {
  const lines = [MARKER, '## Auto-merge', '']
  if (eligible) {
    let tail = 'Eligible for auto-merge. (Automatic approval is not switched on yet; a maintainer will merge.)'
    if (outcome) {
      tail = OUTCOME[outcome] || OUTCOME.failed
      if (!OUTCOME[outcome] || LINK_RUN.has(outcome)) tail += runUrl ? `; see the [workflow run](${runUrl}).` : '.'
    }
    lines.push(`@${author} owns every script this PR touches and validate passed.`, '', tail)
  } else {
    lines.push('**Needs review.** Not eligible for auto-merge because:', '', ...reasons.map(r => `- ${clean(r)}`))
  }
  lines.push('', '---', '*Rules: [lich-5#1678 §5.1.1](https://github.com/elanthia-online/lich-5/issues/1678).*')
  return lines.join('\n')
}

// Merges an approved PR, or arms auto-merge when it can't merge yet.
//
// automerge.yml runs after validate, which holds both required checks, so by
// the time the bot approves, the approval is usually the last requirement and
// the PR is already mergeable. GitHub refuses to arm auto-merge on a PR in
// that "clean" state, so try a direct merge first (pinned to the head commit
// that was checked) and arm auto-merge only when the merge isn't allowed yet.
// Mergeability is recomputed asynchronously after the approval, so retry a
// few times before giving up.
// `recheck`, if given, runs before every merge attempt and stops the merge
// ('stale') when it returns true: a sync re-reads main's owners.yaml there,
// so a claim that lands while it waits still keeps it off the script.
// @returns {Promise<'merged'|'auto-merge'|'unapproved'|'moved'|'pending'|'stale'>}
async function land ({ github, core, owner, repo, pr, directOnly = false, attempts = 4, recheck = null, sleep = ms => new Promise(resolve => setTimeout(resolve, ms)) }) {
  for (let i = 1; i <= attempts; i++) {
    if (recheck && await recheck()) return 'stale'
    try {
      await github.rest.pulls.merge({ owner, repo, pull_number: pr.number, sha: pr.head.sha, merge_method: 'squash', commit_title: `${pr.title} (#${pr.number})` })
      return 'merged'
    } catch (e) {
      // 409: the head is no longer the commit that was checked.
      if (e.status === 409) return 'moved'
      core.info(`merge, attempt ${i}: ${e.message}`)
    }
    // A server sync only ever merges directly: arming auto-merge would leave a
    // pending merge behind a run that reports failure
    if (directOnly) {
      if (i < attempts) await sleep(5000 * i)
      continue
    }
    try {
      // expectedHeadOid: refuse to arm if the head is no longer the checked commit.
      await github.graphql('mutation($id: ID!, $head: GitObjectID!) { enablePullRequestAutoMerge(input: {pullRequestId: $id, mergeMethod: SQUASH, expectedHeadOid: $head}) { clientMutationId } }', { id: pr.node_id, head: pr.head.sha })
      // Auto-merge also waits for a review, so arming it succeeds even when
      // GitHub doesn't count the bot's approval. Say so when that's the case.
      const decision = await reviewDecision({ github, owner, repo, pr }).catch(e => { core.info(`reviewDecision: ${e.message}`); return null })
      return decision === 'REVIEW_REQUIRED' ? 'unapproved' : 'auto-merge'
    } catch (e) {
      core.info(`auto-merge, attempt ${i}: ${e.message}`)
    }
    if (i < attempts) await sleep(5000 * i)
  }
  return 'pending'
}

async function reviewDecision ({ github, owner, repo, pr }) {
  const r = await github.graphql('query($owner: String!, $repo: String!, $n: Int!) { repository(owner: $owner, name: $repo) { pullRequest(number: $n) { reviewDecision } } }', { owner, repo, n: pr.number })
  return r?.repository?.pullRequest?.reviewDecision ?? null
}

// Whether an owners.yaml entry is claimed. Fails closed: anything but a
// missing entry, a missing `owners` or an empty list counts as owned, so an
// `owners:` this parser can't read (a {flow} mapping, or an `owners:` with no
// items, which yaml.cjs reads as {}) still keeps a sync away from the script.
function owned (entry) {
  if (entry === undefined || entry === null) return false
  // An entry the reader got as text (a {flow} mapping, say) is unreadable
  if (typeof entry !== 'object' || Array.isArray(entry)) return true
  if (entry.owners === undefined) return false
  return !(Array.isArray(entry.owners) && entry.owners.length === 0)
}

// A server sync (lich-5#1678): eo-review-bot copying uploads from the old
// repository server for unclaimed scripts, on its own sync/ branch. The bot
// can't approve its own PR, so it merges these through the ruleset bypass it
// holds, once validate (in --sync mode) has passed.
// @returns {{sync: boolean, eligible: boolean, reasons: string[]}}
// `commits` are the PR's commits: every one must be the bot's own (author
// and committer), since the exception is for what the mirror wrote, not for
// anything else pushed to its branch. A ruleset also keeps everyone but the
// App from pushing to sync/ branches; this is the second guard.
function decideSync ({ pr, me, owner, repo, files, owners, validateConclusion, commits = [] }) {
  const sync = pr.user?.login === me && me.endsWith('[bot]') && me !== 'github-actions[bot]' &&
    String(pr.head?.ref).startsWith('sync/') && pr.head?.repo?.full_name === `${owner}/${repo}`
  if (!sync) return { sync: false, eligible: false, reasons: [] }
  const reasons = []
  if (validateConclusion !== 'success') reasons.push(`validate ${validateConclusion || 'did not finish'}`)
  if (commits.length === 0) reasons.push('no commits to check')
  for (const c of commits) {
    if (c.author?.login !== me || c.committer?.login !== me) {
      reasons.push(`commit ${String(c.sha).slice(0, 7)} is not ${me}'s own (author ${clean(c.author?.login || 'unknown')}, committer ${clean(c.committer?.login || 'unknown')}); a sync gets a normal review`)
    }
  }
  for (const f of files) {
    const key = scriptKey(f)
    if (key === null) reasons.push(`${clean(f)} is outside scripts/, data/ and archive/`)
    else if (owned(owners?.scripts?.[key])) reasons.push(`${key} has an owner`)
  }
  return { sync: true, eligible: reasons.length === 0, reasons }
}

module.exports = async function automerge ({ github, context, core, run, dir, phase2, appSlug, sleep }) {
  // Who this run acts as: the App's bot account in phase 2, github-actions
  // otherwise. Only this account's own auto-merge and comment are touched.
  const me = phase2 && appSlug ? `${appSlug}[bot]` : 'github-actions[bot]'

  const number = (read(dir, 'pr-number') || '').trim()
  if (!/^\d+$/.test(number)) { core.setFailed(`artifact has no usable PR number: ${JSON.stringify(number.slice(0, 20))}`); return }
  const { owner, repo } = context.repo
  const { data: pr } = await github.rest.pulls.get({ owner, repo, pull_number: Number(number) })
  if (pr.head.sha !== run.head_sha) { core.info(`PR #${number} moved on (${pr.head.sha} vs ${run.head_sha}); not deciding.`); return }

  // A rename lists the new name only; its old name is checked too, so moving
  // a claimed script to an unclaimed name doesn't hide the claim
  const files = [...new Set((await github.paginate(github.rest.pulls.listFiles, { owner, repo, pull_number: pr.number, per_page: 100 }))
    .flatMap(f => [f.filename, f.previous_filename].filter(Boolean)))]
  const owners = yaml.parse(fs.readFileSync('owners.yaml', 'utf8')) // main's copy, from the sparse checkout
  let findings = []
  try { findings = JSON.parse(read(dir, 'results.json') || '{}').findings || [] } catch (e) { core.warning(`results.json: ${e.message}`) }
  const commits = phase2 && String(pr.head?.ref).startsWith('sync/')
    ? await github.paginate(github.rest.pulls.listCommits, { owner, repo, pull_number: pr.number, per_page: 100 })
    : []
  const sync = phase2 ? decideSync({ pr, me, owner, repo, files, owners, commits, validateConclusion: run.conclusion }) : { sync: false }
  if (sync.sync) {
    core.info(JSON.stringify(sync))
    let landed = null
    // owners.yaml as main has it right now, not as it was when this run
    // checked out: a claim can land while the sync waits to merge
    let fresh = []
    const recheck = async () => {
      const { data } = await github.rest.repos.getContent({ owner, repo, path: 'owners.yaml', ref: pr.base.ref })
      const now = yaml.parse(Buffer.from(data.content, data.encoding || 'base64').toString('utf8'))
      fresh = decideSync({ pr, me, owner, repo, files, owners: now, commits, validateConclusion: 'success' }).reasons
      return fresh.length > 0
    }
    if (sync.eligible) {
      landed = await land({ github, core, owner, repo, pr, directOnly: true, recheck, ...(sleep ? { sleep } : {}) })
      core.info(`server sync: ${landed}`)
    }
    const runUrl = runPageUrl(context)
    let text
    if (landed === 'merged') {
      text = `${MARKER}\n## Server sync\n\nMerged by ${me}.`
    } else {
      const reasons = !sync.eligible ? sync.reasons
        : landed === 'stale' ? fresh.map(r => `${r} (claimed on main after this sync was checked)`)
          : [`GitHub would not merge it (${landed})${runUrl ? `; see the [workflow run](${runUrl})` : ''}`]
      text = `${MARKER}\n## Server sync\n\nNot merged:\n\n${reasons.map(r => `- ${sync.eligible && landed !== 'stale' ? r : clean(r)}`).join('\n')}\n\n` +
        'The mirror opens no new sync while this PR is open: fix and merge it, or close it.'
      // A red run, not only a comment: until this PR is merged or closed,
      // every later upload waits behind it
      core.setFailed(`server sync PR #${pr.number} was not merged: ${sync.eligible && landed !== 'stale' ? landed : reasons.map(clean).join('; ')}`)
    }
    // One status comment, updated in place, as on the ordinary path. A merge
    // after an earlier refusal updates it too, so it never says "Not merged"
    // on a merged PR. Nothing is posted for a first-try merge.
    const comments = await github.paginate(github.rest.issues.listComments, { owner, repo, issue_number: pr.number, per_page: 100 })
    const mine = comments.find(c => c.user?.login === me && c.body?.startsWith(MARKER))
    if (mine) await github.rest.issues.updateComment({ owner, repo, comment_id: mine.id, body: text })
    else if (landed !== 'merged') await github.rest.issues.createComment({ owner, repo, issue_number: pr.number, body: text })
    return
  }

  const decision = decide({ author: pr.user.login, files, owners, findings, validateConclusion: run.conclusion })
  core.info(JSON.stringify(decision))

  const want = decision.eligible ? 'auto-merge-eligible' : 'needs-review'
  const drop = decision.eligible ? 'needs-review' : 'auto-merge-eligible'
  await github.rest.issues.addLabels({ owner, repo, issue_number: pr.number, labels: [want] }).catch(e => core.warning(`label: ${e.message}`))
  await github.rest.issues.removeLabel({ owner, repo, issue_number: pr.number, name: drop }).catch(() => {})

  let outcome = null
  try {
    // Phase 2 only: `github` is then eo-review-bot (see automerge.yml), whose
    // approval satisfies the ruleset on main.
    if (decision.eligible && phase2) {
      outcome = 'failed'
      // Pinned to the commit that was checked: without commit_id GitHub
      // approves whatever the head is when the request arrives.
      const { data: review } = await github.rest.pulls.createReview({ owner, repo, pull_number: pr.number, commit_id: pr.head.sha, event: 'APPROVE', body: 'Owner update; validate passed.' })
      outcome = await land({ github, core, owner, repo, pr, ...(sleep ? { sleep } : {}) })
      // Unless it merged, check whether a push landed meanwhile: GitHub may
      // refuse the pinned merge with a 405 rather than a 409, and a stale
      // expectedHeadOid ends the loop as 'pending'.
      if (outcome !== 'merged' && outcome !== 'moved') {
        const { data: now } = await github.rest.pulls.get({ owner, repo, pull_number: pr.number })
        if (now.head.sha !== pr.head.sha) {
          if (outcome === 'auto-merge' || outcome === 'unapproved') {
            await github.graphql('mutation($id: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $id}) { clientMutationId } }', { id: pr.node_id })
              .catch(e => core.warning(`disable auto-merge: ${e.message}`))
          }
          outcome = 'moved'
        }
      }
      if (outcome === 'moved') {
        // The approval is on the checked commit; withdraw it so it can't
        // stand in for a review of the new one.
        await github.rest.pulls.dismissReview({ owner, repo, pull_number: pr.number, review_id: review.id, message: 'A newer commit arrived before this could merge; it is checked on its own.' })
          .catch(e => core.warning(`dismiss approval: ${e.message}`))
      }
    } else if (phase2 && pr.auto_merge?.enabled_by?.login === me) {
      // The bot armed auto-merge on an earlier push and this one isn't
      // eligible (say, it also edits a workflow). The ruleset dismisses the
      // stale approval; this stops a later human approval from merging it
      // unseen. Auto-merge a maintainer armed is theirs, and is left alone.
      await github.graphql('mutation($id: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $id}) { clientMutationId } }', { id: pr.node_id })
        .catch(e => core.warning(`disable auto-merge: ${e.message}`))
    }
  } catch (e) {
    core.warning(`approve or merge: ${e.message}`)
  } finally {
    // Always leave the explanation, even when approving or merging failed.
    const text = body({ ...decision, author: pr.user.login, outcome, runUrl: runPageUrl(context) })
    const comments = await github.paginate(github.rest.issues.listComments, { owner, repo, issue_number: pr.number, per_page: 100 })
    // Only this account's comment: another bot's (github-actions before the
    // App was set up) can't be edited with this token, so a new one is posted.
    const mine = comments.find(c => c.user?.login === me && c.body?.startsWith(MARKER))
    if (mine) await github.rest.issues.updateComment({ owner, repo, comment_id: mine.id, body: text })
    else await github.rest.issues.createComment({ owner, repo, issue_number: pr.number, body: text })
  }
}

// This automerge run's page (not validate's), where a failed merge is logged.
function runPageUrl (context) {
  return context.runId ? `${context.serverUrl}/${context.repo.owner}/${context.repo.repo}/actions/runs/${context.runId}` : null
}
module.exports.decide = decide
module.exports.decideSync = decideSync
module.exports.owned = owned
module.exports.land = land
module.exports.body = body
module.exports.scriptKey = scriptKey
