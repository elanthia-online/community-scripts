// Tests for .github/scripts/automerge.cjs: node --test test/automerge.test.cjs
'use strict'
const { test } = require('node:test')
const assert = require('node:assert')
const fs = require('fs')
const os = require('os')
const path = require('path')

const ROOT = path.join(__dirname, '..')
const automerge = require(path.join(ROOT, '.github/scripts/automerge.cjs'))

const OWNERS = 'scripts:\n  gs/foo.lic:\n    owners: [alice]\n'

// Runs automerge with a recording fake of the GitHub client.
async function run ({ files = ['scripts/gs/foo.lic'], author = 'alice', phase2 = true, autoMerge = null,
  merge = [], enable = [], approve = null, comments = [], decision = 'APPROVED', later = 's' } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'automerge-'))
  fs.writeFileSync(path.join(dir, 'pr-number'), '7')
  fs.writeFileSync(path.join(dir, 'results.json'), '{"findings":[]}')
  const cwd = process.cwd()
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'automerge-main-'))
  fs.writeFileSync(path.join(work, 'owners.yaml'), OWNERS)
  process.chdir(work)
  const calls = []
  let gets = 0
  const next = (list, name) => {
    const r = list.shift()
    if (r instanceof Error) { calls.push(`${name}:fail`); throw r }
    calls.push(name)
  }
  const err = (status, message) => Object.assign(new Error(message), { status })
  const github = {
    rest: {
      pulls: {
        // The first read is the checked commit; later reads see `later`.
        get: async () => ({ data: { number: 7, node_id: 'N', title: 'fix(foo): v1.0.1', head: { sha: gets++ ? later : 's' }, user: { login: author }, auto_merge: autoMerge } }),
        listFiles: 'listFiles',
        createReview: async (a) => {
          assert.strictEqual(a.commit_id, 's')
          if (approve) { calls.push('approve:fail'); throw approve }
          calls.push('approve')
          return { data: { id: 55 } }
        },
        dismissReview: async (a) => { calls.push(`dismiss:${a.review_id}`) },
        merge: async (a) => { assert.strictEqual(a.sha, 's'); assert.strictEqual(a.merge_method, 'squash'); next(merge, 'merge') }
      },
      issues: {
        addLabels: async (a) => calls.push(`label:${a.labels[0]}`),
        removeLabel: async () => {},
        listComments: 'listComments',
        createComment: async (a) => calls.push(['create', a.body]),
        updateComment: async (a) => calls.push(['update', a.comment_id, a.body])
      }
    },
    paginate: async (fn) => fn === 'listFiles' ? files.map(f => ({ filename: f })) : comments,
    graphql: async (q, v) => {
      if (q.includes('disablePullRequestAutoMerge')) { calls.push('disable'); return }
      if (q.includes('reviewDecision')) return { repository: { pullRequest: { reviewDecision: decision } } }
      assert.match(q, /expectedHeadOid: \$head/)
      assert.strictEqual(v.head, 's')
      next(enable, 'enable')
    }
  }
  const core = { info () {}, warning () {}, setFailed (m) { calls.push(`setFailed:${m}`) } }
  const context = { repo: { owner: 'o', repo: 'r' }, serverUrl: 'https://github.com', runId: 99 }
  try {
    await automerge({ github, context, core, run: { head_sha: 's', conclusion: 'success' }, dir, phase2, appSlug: 'eo-review-bot', sleep: async () => {} })
  } finally { process.chdir(cwd) }
  return { calls, err }
}
const err = (status, message) => Object.assign(new Error(message), { status })

const BOT_COMMIT = { sha: 'abc1234', author: { login: 'eo-review-bot[bot]' }, committer: { login: 'eo-review-bot[bot]' } }

// A sync PR: opened by the bot from its own sync/ branch
async function runSync ({ files = ['scripts/gs/other.lic', 'archive/gs/gone.lic'], conclusion = 'success', merge = [], comments = [], owners = OWNERS, mainOwners = [], commits = [BOT_COMMIT] }) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'automerge-'))
  fs.writeFileSync(path.join(dir, 'pr-number'), '8')
  const cwd = process.cwd()
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'automerge-main-'))
  fs.writeFileSync(path.join(work, 'owners.yaml'), owners)
  process.chdir(work)
  const calls = []
  const github = {
    rest: {
      pulls: {
        get: async () => ({ data: { number: 8, node_id: 'N', title: 'sync: server uploads', base: { ref: 'main' }, head: { sha: 's', ref: 'sync/2026-12-19', repo: { full_name: 'o/r' } }, user: { login: 'eo-review-bot[bot]' } } }),
        listFiles: 'listFiles',
        listCommits: 'listCommits',
        createReview: async () => { calls.push('approve'); return { data: { id: 1 } } },
        merge: async () => { const r = merge.shift(); if (r) { calls.push('merge:fail'); throw r } calls.push('merge') }
      },
      // main's owners.yaml at each merge attempt: the next of mainOwners, or
      // the same file the run checked out
      repos: { getContent: async () => { calls.push('recheck'); return { data: { encoding: 'base64', content: Buffer.from(mainOwners.length ? mainOwners.shift() : owners).toString('base64') } } } },
      issues: {
        addLabels: async () => {},
        removeLabel: async () => {},
        listComments: 'listComments',
        createComment: async (a) => calls.push(['create', a.body]),
        updateComment: async (a) => calls.push(['update', a.comment_id, a.body])
      }
    },
    paginate: async (fn) => fn === 'listFiles' ? files.map(f => typeof f === 'string' ? { filename: f } : f) : fn === 'listCommits' ? commits : comments,
    graphql: async (q) => { calls.push(q.includes('enablePullRequestAutoMerge') ? 'enable' : 'graphql') }
  }
  const core = { info () {}, warning () {}, setFailed (m) { calls.push(`setFailed:${m}`) } }
  try {
    await automerge({ github, context: { repo: { owner: 'o', repo: 'r' } }, core, run: { head_sha: 's', conclusion }, dir, phase2: true, appSlug: 'eo-review-bot', sleep: async () => {} })
  } finally { process.chdir(cwd) }
  return { calls }
}
const comment = calls => calls.find(c => Array.isArray(c))

test('an eligible PR is approved and merged straight away when GitHub allows it', async () => {
  const { calls } = await run()
  assert.deepStrictEqual(calls.slice(0, 3), ['label:auto-merge-eligible', 'approve', 'merge'])
  assert.ok(!calls.includes('enable'))
  assert.match(comment(calls)[1], /approved and merged it/)
})

test('auto-merge is armed when the PR cannot merge yet', async () => {
  const { calls } = await run({ merge: [err(405, 'Required status check is expected')] })
  assert.deepStrictEqual(calls.slice(1, 4), ['approve', 'merge:fail', 'enable'])
  assert.match(comment(calls)[1], /turned on auto-merge.*check its review status; see the \[workflow run\]/s)
  assert.doesNotMatch(comment(calls)[1], /required checks pass/)
})

test("the comment says so when GitHub doesn't count the bot's approval", async () => {
  const { calls } = await run({ merge: [err(405, 'At least 1 approving review is required')], decision: 'REVIEW_REQUIRED' })
  assert.deepStrictEqual(calls.slice(1, 4), ['approve', 'merge:fail', 'enable'])
  assert.match(comment(calls)[1], /had not counted that approval.*needs a maintainer to approve it/s)
})

test('a "clean status" refusal is retried until the merge goes through', async () => {
  const { calls } = await run({ merge: [err(405, 'not mergeable')], enable: [new Error('Pull request is in clean status')] })
  assert.deepStrictEqual(calls.slice(1, 5), ['approve', 'merge:fail', 'enable:fail', 'merge'])
  assert.match(comment(calls)[1], /approved and merged it/)
})

test('when nothing works, the comment says so and links the run', async () => {
  const no = () => err(405, 'no')
  const clean = () => new Error('clean status')
  const { calls } = await run({ merge: [no(), no(), no(), no()], enable: [clean(), clean(), clean(), clean()] })
  assert.strictEqual(calls.filter(c => c === 'merge:fail').length, 4)
  assert.match(comment(calls)[1], /would not merge it yet.*actions\/runs\/99/s)
})

test('a head that moved on stops the merge and withdraws the approval', async () => {
  const { calls } = await run({ merge: [err(409, 'Head branch was modified')] })
  assert.ok(!calls.includes('enable'))
  assert.ok(calls.includes('dismiss:55'))
  assert.match(comment(calls)[1], /newer commit arrived first, so its approval was withdrawn/)
})

test('a failed approval still leaves the comment', async () => {
  const { calls } = await run({ approve: err(422, 'Review cannot be requested') })
  assert.ok(calls.includes('approve:fail'))
  assert.match(comment(calls)[1], /could not approve or merge it.*actions\/runs\/99/s)
})

test('the bot disarms only its own auto-merge on an ineligible PR', async () => {
  const files = ['scripts/gs/foo.lic', '.github/workflows/x.yml']
  const mine = await run({ files, autoMerge: { enabled_by: { login: 'eo-review-bot[bot]' } } })
  assert.ok(mine.calls.includes('disable'))
  const human = await run({ files, autoMerge: { enabled_by: { login: 'a-maintainer' } } })
  assert.ok(!human.calls.includes('disable'))
})

test("another bot's marker comment is not edited; the bot posts its own", async () => {
  const theirs = { id: 1, user: { login: 'github-actions[bot]', type: 'Bot' }, body: '<!-- community-scripts-automerge -->\nold' }
  const { calls } = await run({ comments: [theirs] })
  assert.strictEqual(comment(calls)[0], 'create')
  const ours = { id: 2, user: { login: 'eo-review-bot[bot]', type: 'Bot' }, body: '<!-- community-scripts-automerge -->\nold' }
  const again = await run({ comments: [theirs, ours] })
  assert.deepStrictEqual(comment(again.calls).slice(0, 2), ['update', 2])
})

test('phase 1 labels and explains, and never approves', async () => {
  const { calls } = await run({ phase2: false })
  assert.ok(!calls.includes('approve') && !calls.includes('merge'))
  assert.match(comment(calls)[1], /not switched on yet/)
})

test('a push refused with a 405 instead of a 409 is caught by re-reading the head', async () => {
  const { calls } = await run({ merge: [err(405, 'Required status check is expected')], later: 's2' })
  assert.deepStrictEqual(calls.slice(1, 6), ['approve', 'merge:fail', 'enable', 'disable', 'dismiss:55'])
  assert.match(comment(calls)[1], /approval was withdrawn/)
})

test('a pending outcome with a moved head withdraws the approval', async () => {
  const no = () => err(405, 'no')
  const stale = () => new Error('expected head oid did not match')
  const { calls } = await run({ merge: [no(), no(), no(), no()], enable: [stale(), stale(), stale(), stale()], later: 's2' })
  assert.ok(calls.includes('dismiss:55') && !calls.includes('disable'))
  assert.match(comment(calls)[1], /approval was withdrawn/)
})

test('an unmoved head keeps the approval', async () => {
  const no = () => err(405, 'no')
  const clean = () => new Error('clean status')
  const pending = await run({ merge: [no(), no(), no(), no()], enable: [clean(), clean(), clean(), clean()] })
  const armed = await run({ merge: [err(405, 'no')] })
  for (const { calls } of [pending, armed]) assert.ok(!calls.some(c => String(c).startsWith('dismiss')) && !calls.includes('disable'))
})

test('a server sync from the bot merges without an approval once validate passes', async () => {
  const { calls } = await runSync({})
  assert.ok(calls.includes('merge') && !calls.includes('approve'))
})

test('a server sync that touches a claimed script, or failed validate, is not merged', async () => {
  const claimed = await runSync({ files: ['scripts/gs/foo.lic'] })
  assert.ok(!claimed.calls.includes('merge'))
  assert.match(comment(claimed.calls)[1], /gs\/foo\.lic has an owner/)
  const failed = await runSync({ conclusion: 'failure' })
  assert.ok(!failed.calls.includes('merge'))
})

test("a sync/ branch opened by anyone but the bot, or from a fork, is an ordinary PR", () => {
  const base = { me: 'eo-review-bot[bot]', owner: 'o', repo: 'r', files: [], owners: {}, validateConclusion: 'success', commits: [BOT_COMMIT] }
  const pr = (login, full) => ({ user: { login }, head: { ref: 'sync/x', repo: { full_name: full } } })
  assert.strictEqual(automerge.decideSync({ ...base, pr: pr('alice', 'o/r') }).sync, false)
  assert.strictEqual(automerge.decideSync({ ...base, pr: pr('eo-review-bot[bot]', 'alice/r') }).sync, false)
  assert.strictEqual(automerge.decideSync({ ...base, me: 'github-actions[bot]', pr: pr('github-actions[bot]', 'o/r') }).sync, false)
  assert.strictEqual(automerge.decideSync({ ...base, pr: pr('eo-review-bot[bot]', 'o/r') }).eligible, true)
})

test('a sync GitHub refuses to merge never arms auto-merge, and says why', async () => {
  const no = () => err(405, 'Base branch was modified')
  const { calls } = await runSync({ merge: [no(), no(), no(), no()] })
  assert.strictEqual(calls.filter(c => c === 'merge:fail').length, 4)
  assert.ok(!calls.includes('enable'))
  assert.ok(calls.some(c => String(c).startsWith('setFailed:')))
  assert.match(comment(calls)[1], /would not merge it \(pending\)/)
})

test('a sync that merges on a retry still never arms auto-merge', async () => {
  const { calls } = await runSync({ merge: [err(405, 'not mergeable yet')] })
  assert.deepStrictEqual(calls.filter(c => /merge|enable/.test(c)), ['merge:fail', 'merge'])
})

test("a refused sync updates the bot's one status comment instead of adding another", async () => {
  const mine = { id: 5, user: { login: 'eo-review-bot[bot]' }, body: '<!-- community-scripts-automerge -->\nold' }
  const { calls } = await runSync({ files: ['scripts/gs/foo.lic'], comments: [mine] })
  assert.deepStrictEqual(comment(calls).slice(0, 2), ['update', 5])
})

test('a sync is refused for a claim written as a block list, as Ruby\'s to_yaml writes it', async () => {
  const { calls } = await runSync({ files: ['scripts/gs/foo.lic'], owners: 'scripts:\n  gs/foo.lic:\n    owners:\n    - alice\n' })
  assert.ok(!calls.includes('merge'))
  assert.match(comment(calls)[1], /gs\/foo\.lic has an owner/)
  assert.strictEqual(automerge.owned({ owners: [] }), false)
  assert.strictEqual(automerge.owned({}), false)
  assert.strictEqual(automerge.owned(undefined), false)
  assert.strictEqual(automerge.owned({ owners: null }), true, 'unreadable counts as owned')
})

test('a sync renaming a claimed script is refused under its old name', async () => {
  const { calls } = await runSync({ files: [{ filename: 'scripts/gs/newname.lic', previous_filename: 'scripts/gs/foo.lic' }] })
  assert.ok(!calls.includes('merge'))
  assert.match(comment(calls)[1], /gs\/foo\.lic has an owner/)
})

test('a refused sync fails the run, so it is not only a comment', async () => {
  const { calls } = await runSync({ files: ['scripts/gs/foo.lic'] })
  assert.ok(calls.some(c => /^setFailed:.*gs\/foo\.lic has an owner/.test(String(c))))
  assert.match(comment(calls)[1], /opens no new sync while this PR is open/)
})

test('a sync merged after an earlier refusal updates the status comment; a first-try merge posts none', async () => {
  const mine = { id: 5, user: { login: 'eo-review-bot[bot]' }, body: '<!-- community-scripts-automerge -->\nNot merged' }
  const later = await runSync({ comments: [mine] })
  assert.ok(later.calls.includes('merge'))
  assert.deepStrictEqual(comment(later.calls).slice(0, 2), ['update', 5])
  assert.match(comment(later.calls)[2], /Merged by eo-review-bot\[bot\]/)
  assert.ok(!later.calls.some(c => String(c).startsWith('setFailed:')))
  const first = await runSync({})
  assert.strictEqual(comment(first.calls), undefined)
})

test('a claim landing on main while a sync waits to merge stops the merge', async () => {
  const claimed = 'scripts:\n  gs/other.lic:\n    owners: [bob]\n'
  // first attempt: GitHub not ready; before the retry, the claim is on main
  const { calls } = await runSync({ merge: [err(405, 'not mergeable yet')], mainOwners: [OWNERS, claimed] })
  assert.deepStrictEqual(calls.filter(c => /^(merge|recheck)/.test(c)), ['recheck', 'merge:fail', 'recheck'])
  assert.ok(calls.some(c => /^setFailed:.*gs\/other\.lic has an owner/.test(String(c))))
  assert.match(comment(calls)[1], /gs\/other\.lic has an owner \(claimed on main after this sync was checked\)/)
})

test('an unrelated change to main between attempts still merges', async () => {
  const other = 'scripts:\n  gs/foo.lic:\n    owners: [alice]\n  gs/zzz.lic:\n    owners: [carol]\n'
  const { calls } = await runSync({ merge: [err(405, 'not mergeable yet')], mainOwners: [OWNERS, other] })
  assert.deepStrictEqual(calls.filter(c => /^(merge|recheck)/.test(c)), ['recheck', 'merge:fail', 'recheck', 'merge'])
})

test("a sync with a commit that isn't the bot's own gets a normal review", async () => {
  const pushed = { sha: 'def5678', author: { login: 'mallory' }, committer: { login: 'mallory' } }
  const spoofed = { sha: 'fed8765', author: { login: 'eo-review-bot[bot]' }, committer: { login: 'mallory' } }
  for (const extra of [pushed, spoofed]) {
    const { calls } = await runSync({ commits: [BOT_COMMIT, extra] })
    assert.ok(!calls.includes('merge'))
    assert.match(comment(calls)[1], /commit (def5678|fed8765) is not eo-review-bot\[bot\]'s own/)
  }
  const none = await runSync({ commits: [] })
  assert.ok(!none.calls.includes('merge'))
})

test("automerge's reader agrees with validation on every owners.yaml layout it accepts, and fails closed on the rest", () => {
  const yaml = require('../.github/scripts/yaml.cjs')
  const { forms } = JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures', 'owners-forms.json'), 'utf8'))
  for (const form of forms) {
    const got = automerge.owned(yaml.parse(form.text)?.scripts?.['gs/foo.lic'])
    // a refused layout never reaches main; where the reader can tell it's
    // unreadable it also fails closed
    if (form.valid || form.reader_fails_closed) assert.strictEqual(got, form.owned, form.name)
  }
})

test('any/ scripts, data and archive copies map to any/ owners keys', () => {
  const { scriptKey } = require('../.github/scripts/automerge.cjs')
  assert.equal(scriptKey('scripts/any/queen.lic'), 'any/queen.lic')
  assert.equal(scriptKey('archive/any/queen.lic'), 'any/queen.lic')
  assert.equal(scriptKey('data/any/queen/x.yaml'), 'any/queen.lic')
  assert.equal(scriptKey('scripts/other/queen.lic'), null)
})

test('an owner listed as a block list is an owner for the auto-merge decision too', () => {
  const yaml = require('../.github/scripts/yaml.cjs')
  const { forms } = JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures', 'owners-forms.json'), 'utf8'))
  for (const form of forms.filter(f => f.valid && f.owned)) {
    const owners = yaml.parse(form.text)
    assert.ok(Array.isArray(owners.scripts['gs/foo.lic'].owners), form.name)
    const d = automerge.decide({ author: 'alice', files: ['scripts/gs/foo.lic'], owners, findings: [], validateConclusion: 'success' })
    assert.ok(d.eligible, `${form.name}: ${d.reasons.join('; ')}`)
  }
  assert.deepStrictEqual(yaml.parse('scripts:\n  gs/a.lic:\n    owners:\n      - "alice"\n      - bob\n    claimed: 2026-11-02\n').scripts['gs/a.lic'],
    { owners: ['alice', 'bob'], claimed: '2026-11-02' })
})
