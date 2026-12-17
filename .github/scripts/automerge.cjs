// Auto-merge decision for automerge.yml. Everything under `dir` was written by
// a workflow that ran the pull request's code, so it is data, not instructions:
// the PR number is checked against the run's head SHA, and findings only ever
// appear inside a code block, length-limited.
const fs = require('fs')
const path = require('path')
const yaml = require('./yaml.cjs')

const MARKER = '<!-- community-scripts-automerge -->'
const SCRIPT = /^scripts\/(gs|dr)\/[^/]+\.lic$/
const ARCHIVE = /^archive\/(gs|dr)\/[^/]+\.lic$/
const DATA = /^data\/(gs|dr)\/([^/]+)\/.+$/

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

function body ({ eligible, reasons, author, phase2 }) {
  const lines = [MARKER, '## Auto-merge', '']
  if (eligible) {
    lines.push(`@${author} owns every script this PR touches and validate passed.`, '',
      phase2 ? 'eo-review-bot has approved it and enabled auto-merge; it merges once the required checks pass.'
        : 'Eligible for auto-merge. (Automatic approval is not switched on yet; a maintainer will merge.)')
  } else {
    lines.push('**Needs review.** Not eligible for auto-merge because:', '', ...reasons.map(r => `- ${clean(r)}`))
  }
  lines.push('', '---', '*Rules: [lich-5#1678 §5.1.1](https://github.com/elanthia-online/lich-5/issues/1678).*')
  return lines.join('\n')
}

module.exports = async function automerge ({ github, context, core, run, dir, phase2 }) {
  const number = (read(dir, 'pr-number') || '').trim()
  if (!/^\d+$/.test(number)) { core.setFailed(`artifact has no usable PR number: ${JSON.stringify(number.slice(0, 20))}`); return }
  const { owner, repo } = context.repo
  const { data: pr } = await github.rest.pulls.get({ owner, repo, pull_number: Number(number) })
  if (pr.head.sha !== run.head_sha) { core.info(`PR #${number} moved on (${pr.head.sha} vs ${run.head_sha}); not deciding.`); return }

  const files = (await github.paginate(github.rest.pulls.listFiles, { owner, repo, pull_number: pr.number, per_page: 100 })).map(f => f.filename)
  const owners = yaml.parse(fs.readFileSync('owners.yaml', 'utf8')) // main's copy, from the sparse checkout
  let findings = []
  try { findings = JSON.parse(read(dir, 'results.json') || '{}').findings || [] } catch (e) { core.warning(`results.json: ${e.message}`) }
  const decision = decide({ author: pr.user.login, files, owners, findings, validateConclusion: run.conclusion })
  core.info(JSON.stringify(decision))

  const want = decision.eligible ? 'auto-merge-eligible' : 'needs-review'
  const drop = decision.eligible ? 'needs-review' : 'auto-merge-eligible'
  await github.rest.issues.addLabels({ owner, repo, issue_number: pr.number, labels: [want] }).catch(e => core.warning(`label: ${e.message}`))
  await github.rest.issues.removeLabel({ owner, repo, issue_number: pr.number, name: drop }).catch(() => {})

  // Phase 2 only: `github` is then eo-review-bot (see automerge.yml), whose
  // approval satisfies the ruleset on main.
  if (decision.eligible && phase2) {
    await github.rest.pulls.createReview({ owner, repo, pull_number: pr.number, event: 'APPROVE', body: 'Owner update; validate passed.' })
    await github.graphql(`mutation($id: ID!) { enablePullRequestAutoMerge(input: {pullRequestId: $id, mergeMethod: SQUASH}) { clientMutationId } }`, { id: pr.node_id })
  } else if (phase2 && pr.auto_merge) {
    // Eligible on an earlier push, not now (say, a push that also edits a
    // workflow). The ruleset dismisses the stale approval; this stops a
    // human's later approval from merging it unseen through auto-merge.
    await github.graphql(`mutation($id: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $id}) { clientMutationId } }`, { id: pr.node_id })
      .catch(e => core.warning(`disable auto-merge: ${e.message}`))
  }

  const text = body({ ...decision, author: pr.user.login, phase2: decision.eligible && phase2 })
  const comments = await github.paginate(github.rest.issues.listComments, { owner, repo, issue_number: pr.number, per_page: 100 })
  const mine = comments.find(c => c.user?.type === 'Bot' && c.body?.startsWith(MARKER))
  if (mine) await github.rest.issues.updateComment({ owner, repo, comment_id: mine.id, body: text })
  else await github.rest.issues.createComment({ owner, repo, issue_number: pr.number, body: text })
}
module.exports.decide = decide
module.exports.scriptKey = scriptKey
