// The script body uses top-level await and return, so it compiles inside an AsyncFunction.
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'

const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor
const source = readFileSync(process.argv[2], 'utf8').replace(/^export const meta/m, 'const meta')
const flow = new AsyncFunction('args', 'agent', 'workflow', 'phase', 'log', source)
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

// The real indexer, so the step-splitting cases test plan-index.py through the runner. PLAN_INDEX points the suite at a mutated copy.
const INDEXER = process.env.PLAN_INDEX || fileURLToPath(new URL('../../../scripts/plan-index.py', import.meta.url))
const FIXTURES = mkdtempSync(join(tmpdir(), 'execute-runner-'))
process.on('exit', () => rmSync(FIXTURES, { recursive: true, force: true }))
const indexes = new Map()
const indexOf = (text) => {
  if (!indexes.has(text)) {
    const file = join(FIXTURES, `plan-${indexes.size}.md`)
    writeFileSync(file, text)
    indexes.set(text, { error: '', ...JSON.parse(execFileSync('python3', [INDEXER, file], { encoding: 'utf8' })) })
  }
  return indexes.get(text)
}
const POINTER = /read (?:lines (\d+)-(\d+)|from line (\d+) to the end) of the plan note: line \d+ begins "([^"\n]*)"(?: and line \d+ begins "([^"\n]*)")?/g
// What a worker acts on: each range pointer replaced by the fixture lines it names, less a leading ## heading line, trimmed as section text is. A named line that does not begin with its anchor throws.
const readOf = (prompt, text) => prompt.replace(POINTER, (_, from, to, open, first, after) => {
  const lines = text.split('\n')
  const start = Number(from || open)
  const anchored = (n, want) => {
    if (!lines[n - 1].replace(/^#+\s*/, '').startsWith(want)) throw new Error(`line ${n} does not begin with "${want}"`)
  }
  anchored(start, first)
  if (!open) anchored(Number(to) + 1, after)
  const body = lines.slice(start - 1, open ? lines.length : Number(to))
  if (/^##\s/.test(body[0])) body.shift()
  return body.join('\n').trim()
})
// The pointer to the fixture lines from the line equal to first up to the line before the line equal to next, or to the end when next is null.
const pointerTo = (text, first, firstText, next = null, nextText = null) => {
  const lines = text.split('\n')
  const from = lines.indexOf(first) + 1
  if (next == null) return `read from line ${from} to the end of the plan note: line ${from} begins "${firstText}"`
  const after = lines.indexOf(next, from) + 1
  return `read lines ${from}-${after - 1} of the plan note: line ${from} begins "${firstText}" and line ${after} begins "${nextText}"`
}
const PLAN_PATH = '/vault/AI/Projects/demo/plan - widget-export.md'
const SHA_CHECK = "bash /plugin/scripts/vault-fs.sh sha256 'Projects/demo/plan - widget-export.md'"
// The pointer to a ## section that ends before the ## next heading, or at the end of the note when next is null.
const sectionAt = (text, name, next = null) => pointerTo(text, `## ${name}`, name, next && `## ${next}`, next)
const noteRefs = (text) => [`PLAN NOTE: ${PLAN_PATH}`, SHA_CHECK, indexOf(text).sha256]

const FENCE = '`'.repeat(3)
const FENCE4 = '`'.repeat(4)
const VALIDATION_LINES = ['1. Run the unit tests.', '2. Export one widget by hand.']
const ASSUMPTION = '- The export covers active widgets only.'
const RISK = '- A large export holds the request open.'
const plan = (implLines, validationLines = VALIDATION_LINES) => [
  '---', 'type: plan', 'status: approved', '---', '',
  '## Objective', '', 'Export widgets as CSV.', '',
  '## Assumptions', '', ASSUMPTION, '',
  '## Implementation Steps', '', ...implLines, '',
  ...(validationLines ? ['## Validation Steps', '', ...validationLines, ''] : []),
  '## Risks', '', RISK, '',
  '## Related Topics', '', '- [[Widgets]]',
].join('\n')
const THREE_STEPS = ['1. Add the exporter in src/a.js.', '2. Wire the route in src/b.js.', '3. Document it in docs/widgets.md.']
const PLAN = plan(THREE_STEPS)
const FENCED_PLAN = plan(['1. Add the exporter.', '2. Add the doc snippet:', '', FENCE + 'md', '## Validation Steps', '1. Not a step.', FENCE, '', '3. Wire the route.'])
const HEADED_PLAN = plan(['### 1. Add the exporter', '', 'Write src/a.js.', '', '### 2. Wire the route', '', '1. Add the handler.', '2. Register it.', '', '### 3. Document it', '', 'Edit docs/widgets.md.'])
const TILDE_PLAN = plan(['1. Add the exporter.', '2. Add the doc snippet:', '', '~~~md', '## Validation Steps', '### 9. Not a step', '1. Not a step.', '~~~', '', '3. Wire the route.'])
const NESTED_PLAN = plan(['1. Add the exporter.', '2. Add the doc snippet:', '', FENCE4 + 'md', FENCE + 'bash', '## Validation Steps', '1. Not a step.', FENCE, FENCE4, '', '3. Wire the route.'])
const REFERENCE_PLAN = plan(['### Directory layout', '', 'src/a.js', '', '1. Add the exporter.', '', '### Reference', '', 'See src/x.js.', '', '2. Wire the route.', '3. Document it.'])
const INFO_FENCE_PLAN = plan(['1. Add the exporter.', '2. Add the doc snippet:', '', FENCE, FENCE + 'js', '## Validation Steps', '1. Not a step.', FENCE, '', '3. Wire the route.'])
const PROSE_PLAN = plan(['Add the exporter in src/a.js and wire the route.', '', 'Then document it.'])
const PAREN_PLAN = plan(['1) Add the exporter.', '2) Wire the route.'])
const PREAMBLE_PLAN = plan(['Read the exporter notes first.', '', '### 1. Add the exporter', 'Write src/a.js.', '### 2. Wire the route', 'Edit src/b.js.'])
const FENCED_PREAMBLE_PLAN = plan([FENCE, '### 1. not a step', FENCE, '', '### 1. Add the exporter', 'Write src/a.js.', '### 2. Wire the route', 'Edit src/b.js.'])
const LISTED_PREAMBLE_PLAN = plan(['1. Read the notes first.', '', '### 1. Add the exporter', 'Write src/a.js.', '### 2. Wire the route', 'Edit src/b.js.'])
const TIGHT_HEADING_PLAN = plan(['### 1. Add the exporter', 'Write src/a.js.', '### 2.Wire the route', '', '1. Add the handler.', '2. Register it.'])
const STEP_HEADED_PLAN = plan(['### Step 1: Skeleton', '', '1. Create src/a.js.', '2. Export the module.', '', '### Step 2: Schema', '', '1. Add the widgets table.', '2. Seed one widget.'])
const PHASE_PLAN = plan(['### Phase A', '', 'Build the exporter.', '', '### Phase B', '', 'Wire the route.'])
const SUBSTEP_PLAN = plan(['### Step 1: Skeleton', '', '1. Create src/a.js.', '2. Export the module.', '', '### Step 2: Route', '', 'Wire the route in src/b.js.'])
const TRIPWIRE_LINES = [...VALIDATION_LINES, '3. Import the export back.', '', '### Tripwires', '', '1. The export writes no rows.', '2. The import rejects the header row.']
const TRIPWIRE_STEP_3 = '3. Import the export back.\n\n### Tripwires\n\n1. The export writes no rows.\n2. The import rejects the header row.'
const BULLET_HEADED_LINES = ['### Automated', '', '- Run the unit tests.', '', '### Manual', '', '- Export one widget by hand.']
const INTRO_HEADING_PLAN = plan(['### Overview', '', 'The exporter streams rows.', '', ...THREE_STEPS])
const MIXED_HEADING_PLAN = plan(['### 1. Add the exporter', '', '### Notes', '', 'Keep rows streamed.', '', '### 2. Wire the route', '', 'Edit src/b.js.'])
const TWO_TRAILERS_PLAN = plan([...THREE_STEPS, '', '### Tripwires', '', '1. The export writes no rows.', '', '### Rollback', '', '1. Revert src/b.js.'])
const SPACED_HEADING_PLAN = PLAN.replace('## Assumptions', '##  Affected Files\n\n- src/a.js: exporter\n\n## Assumptions')
const TAB_HEADING_PLAN = PLAN.replace('## Risks', '##\tRisks')
const SECTIONED_PLAN = PLAN.replace('## Assumptions', '## Current Context\n\nThe exporter lives in src/a.js.\n\n## Affected Files\n\n- src/a.js: exporter\n\n## Plan Changes During Execution\n\n- Step 1: streamed rows instead.\n\n## Assumptions')

const E2E_PLAN = plan(THREE_STEPS, ['1. Run the unit tests.', '2. [e2e] Load the widget page.'])
const SHOTS_PLAN = plan(THREE_STEPS, ['1. Run the unit tests.', '2. [e2e] [shots] Load the widget page.', '3. [e2e] Load the list page.'])
const INTRO_PLAN = plan(THREE_STEPS, ['Run these against the local site.', '', '1. [e2e] Load the widget page.', '2. Run the unit tests.'])
const SPLIT_LINES = ['1. Run the unit tests.', '2. [e2e] Load the widget page.', '3. Run the lint check.']
const HOME_1 = 'unit tests: pass, made /scratch/home-1'
const SPLIT_PASS = { results: SPLIT_LINES.map((step, i) => ({ step, status: 'pass', evidence: i ? `${step}: pass` : HOME_1 })) }
const verifyLabels = (seq) => seq.map(([k]) => k).filter((k) => k.startsWith('verify:'))

const MODELS = { verifier: { model: 'opus', effort: 'xhigh' }, implementer: { model: 'sonnet', effort: 'high' }, 'code-reviewer': { model: 'fable', effort: 'medium' } }
const ARGS = { planName: 'widget-export', repoRoot: '/repo', repoName: 'demo', planPath: PLAN_PATH, recallHits: 'none', scratchDir: '/scratch', pluginRoot: '/plugin', vaultRoot: '/vault/AI', models: MODELS }
const SEAT_ARGS = { ...ARGS, plan: E2E_PLAN, seatRun: true, baselineFailing: [], diffBase: '0123abcd4567' }
const SEAT_PANEL = { ...SEAT_ARGS, priorChangedPaths: ['src/a.js'] }
const SPLIT_ARGS = { ...ARGS, plan: plan(THREE_STEPS, SPLIT_LINES), seatRun: true, baselineFailing: [], diffBase: '0123abcd4567' }
const GIT_RULE = 'In /repo, git is read-only: git status, git diff, git log, git ls-files, git branch --show-current, git remote get-url, git symbolic-ref with one ref argument, and git merge-base --is-ancestor only. A -c core.quotePath=false prefix on one of these commands keeps it read-only. Never run git stash, add, commit, checkout, switch, reset, clean, rebase, merge or push there. Mutating git is allowed only inside a fresh fixture you create under /scratch.'
const SCRATCH_ONLY = 'Run embedded commands only against scratch fixtures you create under /scratch, never against /repo.'
const HOOK_SENTENCE = 'Remove a scratch fixture with its literal absolute path under /scratch.'
const HOOK_REFUSAL = 'a bare dot or double dot, a bare glob, a path with a /../ segment, the root, the home dir'
const HOOK_WRITE = "must hold a command the hook refuses, such as a script's recursive delete of a variable, create it with the Write tool"
const BLOCKERS_ONLY = 'The runner stops on any blockers entry, so blockers holds only work you could not do and is empty when the work is done.'
const COMMAND_FORM_RULE = "Run a repo command in its plain form, such as <tool> exec <service> scripts/check <paths>, never wrapped in bash -c or sh -c, because the permission checks cannot read a wrapped script. The one exception is the background launch form bash -c 'set -m; <launch> ...' for a long-running local process."
const PROCESS_STOP = 'Stop only a process you started, through Claude Code\'s own stop for its background task, or with kill -- -"$(cat <scratchpad>/<name>.pid)" when the launch form recorded its PID with echo $! > <scratchpad>/<name>.pid. Never stop a process by pkill, killall, a port or a PID read from ps output, because a name or a port can match another session\'s process.'
const STDIN_RULE = 'Run any verify or test suite, such as bash verify.sh, with stdin from /dev/null (bash verify.sh </dev/null), because a suite that reads stdin hangs when stdin is a pipe.'
const REPO_STATE = "The tree at repoRoot is the POST-change state this diff produces. There is no pre-change checkout. Reconstruct the pre-change state from the diff's context and removed lines. A defect the diff introduces is in scope even though it is present in the tree."
const STANDING = ['toolkit:code-reviewer', 'toolkit:silent-failure-hunter', 'toolkit:pr-test-analyzer']
const FULL = STANDING.concat(['toolkit:security-reviewer', 'toolkit:performance-reviewer', 'toolkit:coupling-reviewer'])
const DOCS_ONLY = ['toolkit:code-reviewer']

const stepOf = (changedPaths, extra = {}) => ({ changedPaths, deviations: [], checksRun: ['unit tests'], result: 'Done.', blockers: [], topicMaterial: 'none', ...extra })
const resultOf = (status) => ({ step: '1. Run the unit tests.', status, evidence: `unit tests: ${status}` })
const validationOf = (status) => ({ results: [resultOf(status), { step: '2. Export one widget by hand.', status: 'pass', evidence: 'one row exported' }] })
const preOf = (failingChecks) => ({ results: [{ ...resultOf('pre-existing'), failingChecks }, validationOf('pass').results[1]] })
const FAILING_RULE = 'Return failingChecks for each STEP as the name of each check that failed in it, or an empty list when the STEP passed. When a failing check is one that PRE-EXISTING CHECKS names, copy its name exactly as that list writes it.'
const PASS = validationOf('pass')
const FAIL = validationOf('fail')
const ONCE_STEP = '3. [once] Export one paid widget.'
const ONCE_PLAN = plan(THREE_STEPS, [...VALIDATION_LINES, ONCE_STEP])
const ONCE_PASS = { results: [...PASS.results, { step: ONCE_STEP, status: 'pass', evidence: 'paid export: pass' }] }
const E2E_STEP = '2. [e2e] Load the widget page.'
const e2eValidationOf = (status) => ({ results: [resultOf('pass'), { step: E2E_STEP, status, evidence: `widget page: ${status}` }] })
const introValidationOf = (status) => ({ results: [{ step: '1. [e2e] Load the widget page.', status, evidence: `widget page: ${status}` }, { ...resultOf('pass'), step: '2. Run the unit tests.' }] })
const SEAT_STRAY = 'The seat run left paths that no fix wrote: test-results/x.png.'
const E2E_REQUIRED = "The plan's e2e option is required and no Validation Step carries the [e2e] marker after its number."
const diffOf = (hash12, empty = false, paths = ['src/a.js']) => ({ diffPath: `/scratch/slice-${hash12}.diff`, hash12, empty, paths })
const finding = (file, title, extra = {}) => ({ title, file, line: 4, dimension: 'code-reviewer', tag: 'important', finalTag: 'important', impact: 0.8, likelihood: 0.6, confidence: 0.5, citation: `${file}:4`, score: 0.68, finalScore: 0.7, reproduction: 'node fixture.js printed TypeError at a.js:4', reproduced: true, verdict: 'real', reasoning: 'Reproduced.', detail: 'Evidence at the line.', failure_scenario: 'A null widget throws.', ...extra })
const nit = (file, title) => finding(file, title, { tag: 'nit', finalTag: 'nit', finalScore: 0.4, reproduction: '', reproduced: false })
const unreproduced = (file, title) => finding(file, title, { finalScore: 0.7, reproduction: '', reproduced: false, reason: 'not reproduced' })
const F1 = finding('src/a.js', 'Null widget crashes the export')
const F2 = finding('src/b.js', 'Route skips the auth check')
const F3 = finding('src/c.js', 'Null widget crashes the export')
const N1 = nit('src/d.js', 'Name hides intent')
const L1 = finding('src/a.js', 'Low but reproduced', { finalTag: 'nit', finalScore: 0.4 })
const W1 = finding('src/a.js', 'Weak logic claim', { finalScore: 0.45 })
const reviewOf = (confirmed, extra = {}) => ({ confirmed, nits: [], preExisting: [], refuted: [], unverified: [], dropped: [], openQuestions: [], dead: [], verifierDead: [], panel: STANDING, dimensions: ['cold-read', 'external-reviewer'], ...extra })
const resolvedOf = (...fs) => ({ results: fs.map((f) => ({ file: f.file, title: f.title, resolved: true, evidence: 'Guard added.' })) })
const docPassOf = (extra = {}) => ({ docsUpdated: [], deferred: [], distributed: [], changedPaths: [], blockers: [], topicMaterial: 'none', ...extra })
const coldOf = (...verified) => ({ findings: verified.map((v, i) => ({ file: 'src/a.js', title: `title ${i}`, issue: `issue ${i}`, fix: 'Rename it.', tag: 'important', impact: 0.8, likelihood: 0.6, confidence: 0.5, citation: 'src/a.js:4', verified: v })) })

const DEFAULTS = {
  'prep:baseline': { branch: 'feat/widget-export', status: [], verify: { command: 'npm test', exitCode: 0, failing: [] } },
  'implement:1': stepOf(['src/a.js'], { topicMaterial: 'The exporter streams rows (src/a.js:4).' }),
  'implement:2': stepOf(['src/b.js']),
  'implement:3': stepOf(['src/c.js']),
  // The tree before the first pass matches the post-doc tree, as on a run where no fix and no doc change land.
  'diff:verify:1': diffOf('cccccccccccc'),
  'verify:validation': PASS,
  'fix:validation': stepOf(['src/a.js']),
  'diff:verify:2': diffOf('dddddddddddd'),
  'verify:revalidation': PASS,
  'diff:red-team': diffOf('aaaaaaaaaaaa'),
  'workflow:review-mr': reviewOf([]),
  'workflow:untested': reviewOf([], { panel: [], dimensions: [] }),
  'fix:1': stepOf(['src/a.js']),
  'recheck:1': resolvedOf(),
  'diff:final': diffOf('aaaaaaaaaaaa'),
  'cold:read': coldOf(),
  'doc:pass': docPassOf(),
  'verify:final': PASS,
  'diff:post-doc': diffOf('cccccccccccc'),
  'verify:once': ONCE_PASS,
  'remember:pass': { proposals: [], topicsUpdated: ['[[Widgets]]'], rememberLine: 'Remember: topics updated [[Widgets]]', blockers: [] },
}
// Reaches every agent label once: a validation fix, one resolved fix round, then verify:final.
const FULL_RUN = { 'verify:validation': FAIL, 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1), 'diff:final': diffOf('bbbbbbbbbbbb') }
const V = 'toolkit:verifier'
const I = 'toolkit:implementer'
const AGENT_TYPES = { 'cold:read': 'toolkit:code-reviewer', 'diff:final': V, 'diff:post-doc': V, 'diff:red-team': V, 'diff:verify:1': V, 'diff:verify:2': V, 'doc:pass': I, 'fix:1': I, 'fix:validation': I, 'implement:1': I, 'implement:2': I, 'implement:3': I, 'plan:index': V, 'prep:baseline': V, 'recheck:1': V, 'remember:pass': I, 'verify:final': V, 'verify:once': V, 'verify:revalidation': V, 'verify:validation': V }
const PHASES = { 'cold:read': 'Cold read', 'diff:final': 'Cold read', 'diff:post-doc': 'Doc pass', 'diff:red-team': 'Red team', 'diff:verify:1': 'Verify', 'diff:verify:2': 'Verify', 'doc:pass': 'Doc pass', 'fix:1': 'Fix', 'fix:validation': 'Verify', 'implement:1': 'Implement', 'implement:2': 'Implement', 'implement:3': 'Implement', 'plan:index': 'Prep', 'prep:baseline': 'Prep', 'recheck:1': 'Fix', 'remember:pass': 'Remember', 'verify:final': 'Doc pass', 'verify:once': 'Once', 'verify:revalidation': 'Verify', 'verify:validation': 'Verify' }
const RETURN_KEYS = ['baseline', 'steps', 'validation', 'review', 'held', 'cold', 'tested', 'docPass', 'remember', 'changedPaths', 'planChanges', 'diffHashes', 'diffPaths', 'diffFiles', 'diffParts', 'blocked', 'incomplete', 'blockedAt', 'blockedTree', 'fixRounds']
const REVIEW_KEYS = ['panel', 'panelRule', 'dimensions', 'confirmed', 'nits', 'preExisting', 'fixed', 'open', 'keptForSteps', 'refuted', 'unverified', 'dropped', 'openQuestions', 'dead', 'verifierDead', 'rounds']
const STEP_BACK = (n, total, rounds = 1) => `Fix rounds are exhausted at maxFixRounds ${rounds} with ${n} of ${total} open findings confirmed at or above their bar, so step back and reconsider the approach rather than run another round.`
// The planChanges line of a held finding at the given held count, open count, maxFixRounds and bar.
const heldLine = (f, n = 1, total = 1, rounds = 1, bar = 0.6) => `Finding held: ${f.file}: ${f.title} [${f.finalTag || f.tag}, score ${f.score}, final ${f.finalScore}, bar ${bar}] (${STEP_BACK(n, total, rounds)})`
const INCONSISTENT = `The plan index for ${PLAN_PATH} is inconsistent:`
const changedLine = (text) => `The plan note changed mid-run: sha256 <the printed value>, expected ${indexOf(text).sha256}.`
const MISMATCH_LINE = 'The plan index does not match the plan note at line <its number>, which begins <its first words>.'
// A validation return whose verifier stopped on its plan read, so every step fails with the stop sentence.
const stoppedOf = (why) => ({ results: VALIDATION_LINES.map((step) => ({ step, status: 'fail', evidence: why })) })
const SHA_FAILED_LINE = 'The sha check on the plan note failed: vault-fs: cannot resolve vault root.'
const shotsValidationOf = (status2, shots2, shots3 = []) => ({ results: [resultOf('pass'), { step: '2. [e2e] [shots] Load the widget page.', status: status2, evidence: `widget page: ${status2}`, screenshots: shots2 }, { step: '3. [e2e] Load the list page.', status: 'pass', evidence: 'list page: pass', screenshots: shots3 }] })
const rulesOf = (bullet) => `# Review rules\n## Paths to skip\n- LICENSE\n## High-risk paths\n- ${bullet}\n## Always check\n- docs/x.md`

// A split verify label maps to its base label, as in verify:validation:e2e:2 to verify:validation.
const baseOf = (label) => label.replace(/^(verify:(?:validation|revalidation|final|once)):.+$/, '$1')
const typeOf = (label) => AGENT_TYPES[baseOf(label)]
const phaseOf = (label) => PHASES[baseOf(label)]
const stepsIn = (prompt) => [...prompt.matchAll(/^STEP (\d+):$/gm)].map((m) => Number(m[1]))
// A base verify fixture answers each verifier group with its results for the STEPs that group's prompt names, as a real verifier does. A fixture keyed by the split label answers as given.
const answerOf = (script, label, prompt, total) => {
  if (label !== baseOf(label) && label in script) return script[label]
  const v = script[baseOf(label)]
  const ns = stepsIn(prompt)
  if (!v || !Array.isArray(v.results) || !ns.length || ns.length >= total) return v
  return { ...v, results: v.results.filter((_, i) => ns.includes(i + 1)) }
}

// Runs the flow with per-label overrides. A null override is a dead stage, an Error makes the child workflow throw.
async function run(overrides = {}, args = ARGS, fn = flow) {
  const { plan: text = PLAN, ...flowArgs } = args
  const script = { ...DEFAULTS, 'plan:index': indexOf(text), ...overrides }
  const prompts = {}
  const agents = {}
  const calls = []
  const seq = []
  const total = indexOf(text).validationSteps.length
  const agent = async (prompt, opts) => {
    prompts[opts.label] = prompt
    seq.push([opts.label, prompt])
    agents[opts.label] = { agentType: opts.agentType, phase: opts.phase, schema: opts.schema, model: opts.model, effort: opts.effort }
    return answerOf(script, opts.label, prompt, total) ?? null
  }
  // The verify-only call answers from workflow:untested, a value or a function of its args.
  const workflow = async (ref, wfArgs) => {
    calls.push({ ref, args: wfArgs })
    const w = wfArgs.verifyOnly ? script['workflow:untested'] : script['workflow:review-mr']
    const v = typeof w === 'function' ? w(wfArgs) : w
    if (v instanceof Error) throw v
    return v ?? null
  }
  try {
    const result = await fn(flowArgs, agent, workflow, () => {}, () => {})
    return { result, prompts, reads: Object.fromEntries(Object.entries(prompts).map(([k, p]) => [k, readOf(p, text)])), agents, calls, seq }
  } catch (error) {
    return { error, prompts, agents, calls }
  }
}

const same = (actual, expected) => JSON.stringify(actual) === JSON.stringify(expected)
// Compiles the runner with recorded results the way run-checkpoint.py writes them.
const replayFlow = (replay) => new AsyncFunction('args', 'agent', 'workflow', 'phase', 'log', source.replace(/^const REPLAY = null$/m, `const REPLAY = ${JSON.stringify(replay)}`))
const recordedOf = (runner, child = {}, text = PLAN, args = ARGS) => ({ args, index: indexOf(text), runner, child })
const UP_TO_PANEL = { 'prep:baseline': [DEFAULTS['prep:baseline']], 'implement:1': [DEFAULTS['implement:1']], 'implement:2': [DEFAULTS['implement:2']], 'implement:3': [DEFAULTS['implement:3']], 'diff:verify:1': [DEFAULTS['diff:verify:1']], 'verify:validation': [PASS], 'diff:red-team': [DEFAULTS['diff:red-team']] }
const CHILD_RECORDED = { 'review:code-reviewer': [{ findings: [], open_questions: [] }] }
const UNUSED_LINE = (n) => `The continuation left ${n} of its recorded results unused, so its control flow differs from the recorded run. The likely cause is a review-mr child without replay support.`
const implementLabels = (prompts) => Object.keys(prompts).filter((k) => k.startsWith('implement:'))
const stepText = (prompts, n) => prompts[`implement:${n}`].split('YOUR STEP:\n')[1].split('\n\nALREADY CHANGED:')[0]
const byLabel = (agents, field) => Object.fromEntries(Object.keys(agents).sort().map((k) => [k, agents[k][field]]))
const labelsWhere = (prompts, test) => Object.keys(prompts).filter((k) => test(prompts[k])).sort()
const key = (f) => `${f.file}: ${f.title}`
// Runs with the given capture paths and no implementer paths, so the panel rule sees only these.
const onPaths = (paths, args = ARGS) => run({ 'diff:red-team': diffOf('aaaaaaaaaaaa', false, paths), 'implement:1': stepOf([]), 'implement:2': stepOf([]), 'implement:3': stepOf([]) }, args)

// A several-repos run: two sibling worktrees under the projects root and one module nested in the first.
const BACKEND = '/projects/shop-backend/.claude/worktrees/widget-export'
const PWA = '/projects/shop-pwa/.claude/worktrees/widget-export'
const MODULE = `${BACKEND}/vendor/acme/module-x`
const BACKEND_RULES = ['/projects/shop-backend/CLAUDE.md', '/projects/shop-backend/.claude/rules/10-php.md']
const BACKEND_HOOKS = 'the verify command runs phpcs on every changed PHP file'
const REPOS = [{ name: 'shop-backend', root: BACKEND, rules: BACKEND_RULES, hooks: BACKEND_HOOKS }, { name: 'shop-pwa', root: PWA }, { name: 'module-x', root: MODULE }]
const MULTI_ARGS = { ...ARGS, repoRoot: '/projects', repos: REPOS }
const PART_HASHES = ['111111111111', '222222222222', '333333333333']
const partsOf = (repos) => repos.map((r, i) => ({ root: r.root, hash12: PART_HASHES[i], empty: false }))
const multiDiffOf = (hash12, paths = ['shop-pwa/.claude/worktrees/widget-export/src/a.js'], repos = REPOS) => ({ ...diffOf(hash12, false, paths), parts: partsOf(repos) })
const MULTI_RUN = { 'edit:check': { written: true, removed: true, refusal: '' }, 'diff:red-team': multiDiffOf('aaaaaaaaaaaa'), 'diff:final': multiDiffOf('aaaaaaaaaaaa'), 'diff:post-doc': multiDiffOf('cccccccccccc') }
const MULTI_FULL = { ...FULL_RUN, ...MULTI_RUN, 'diff:final': multiDiffOf('bbbbbbbbbbbb') }
const REPOS_HEAD = 'REPOS (every path in this run is relative to /projects, so /projects/<path> is the file):'
const BACKEND_LINES = `- shop-backend: ${BACKEND}\n  Rules: ${BACKEND_RULES.join(', ')}\n  Hooks this session does not run: ${BACKEND_HOOKS}\n- shop-pwa: ${PWA}\n- module-x: ${MODULE}\n`
const onMultiPaths = (paths) => run({ ...MULTI_RUN, 'diff:red-team': multiDiffOf('aaaaaaaaaaaa', paths), 'implement:1': stepOf([]), 'implement:2': stepOf([]), 'implement:3': stepOf([]) }, MULTI_ARGS)
const SHA40_A = '0123456789abcdef0123456789abcdef01234567'
const SEAT_MULTI_ARGS = { ...MULTI_ARGS, seatRun: true, baselineFailing: [], diffBases: { [BACKEND]: SHA40_A, [PWA]: SHA40_A, [MODULE]: SHA40_A } }
const PWA_FILE = 'shop-pwa/.claude/worktrees/widget-export/src/a.js'
const MODULE_FILE = 'shop-backend/.claude/worktrees/widget-export/vendor/acme/module-x/src/x.php'
const SYNCS = [{ dir: '/projects/shop-backend', command: 'make sync-modules' }, { dir: '/projects/shop-pwa', command: 'make sync-dist' }]
const SYNC_LINES = SYNCS.map((x) => `cd '${x.dir}' && ${x.command}`).join('\n')
const BUDGET_SPENT = (step) => `Validation step failed with the plan's fix budget spent: ${step}.`
const BLOCKED_BY_STEP_2 = { 'implement:2': stepOf(['src/b.js'], { blockers: ['The edit was denied.'] }) }
const throwsOn = async (args, text) => {
  const { error } = await run({}, args)
  return String(error && error.message).includes(text)
}

// Validation scope: steps 1 and 2 declare Covers lines, step 3 declares none.
const COVER_STEPS = ['1. Run the unit tests.', '2. Export one widget by hand.', '3. Lint the route.']
const COVER_PLAN = plan(THREE_STEPS, [COVER_STEPS[0], '   Covers: src/a.js', COVER_STEPS[1], '   Covers: docs/', COVER_STEPS[2]])
const SEEN = ['src/a.js', 'docs/', '']
const coverRes = (n, status = 'pass', extra = {}) => ({ step: COVER_STEPS[n - 1], status, evidence: `step ${n}: ${status}`, screenshots: [], ...extra })
const firstOf = (statuses, seen = SEEN, missing = [[], [], []]) => ({ results: statuses.map((st, i) => coverRes(i + 1, st, { coversSeen: seen[i], coversMissing: missing[i] })) })
const ALL_PASS = { results: COVER_STEPS.map((_, i) => coverRes(i + 1)) }
const hashedOf = (hash12, pairs) => ({ ...diffOf(hash12, false, pairs.map(([p]) => p)), pathHashes: pairs.map(([path, h]) => ({ path, hash12: h })) })
const TREE_1 = hashedOf('111111111111', [['src/a.js', 'a00000000001'], ['src/b.js', 'b00000000001']])
const TREE_B = hashedOf('222222222222', [['src/a.js', 'a00000000001'], ['src/b.js', 'b00000000002']])
const TREE_A = hashedOf('333333333333', [['src/a.js', 'a00000000002'], ['src/b.js', 'b00000000001']])
// Step 2 fails in the first pass and the validation fix changes src/b.js only.
const SCOPED = { 'diff:verify:1': TREE_1, 'verify:validation': firstOf(['pass', 'fail', 'pass']), 'diff:verify:2': TREE_B, 'verify:revalidation': ALL_PASS, 'verify:final': ALL_PASS }
const COVER_ARGS = { ...ARGS, plan: COVER_PLAN }
// Step 2 fails in the first pass and the validation fix adds src/helper.js without reporting it, and no later stage changes the tree.
const TREE_H = hashedOf('555555555555', [['src/a.js', 'a00000000001'], ['src/b.js', 'b00000000001'], ['src/helper.js', 'e00000000001']])
const UNREPORTED_FIX = { ...SCOPED, 'fix:validation': stepOf([]), 'diff:verify:2': TREE_H, 'diff:red-team': TREE_H, 'diff:final': TREE_H, 'diff:post-doc': TREE_H }
const COVER_ONCE = '4. [once] Export one paid widget.'
const COVER_ONCE_PLAN = plan(THREE_STEPS, [COVER_STEPS[0], '   Covers: src/a.js', COVER_STEPS[1], '   Covers: docs/', COVER_STEPS[2], COVER_ONCE])
// Stops the run right after verify:revalidation, so validation holds that pass.
const AFTER_REVALIDATION = { 'diff:red-team': null }
const undeclaredLine = (n, why) => `Validation Step ${n} declares no usable Covers line (${why}), so every middle pass reruns it, and the last pass reruns it only when it has no real result on the final tree.`
const ONCE_HELD = 'Validation step held: 3. [once] Export one paid widget (once step failed)'
const onceResults = (prompts) => ['verify:validation', 'verify:final', 'verify:once'].map((k) => (k in prompts ? stepsIn(prompts[k]) : null))
const PWA_DIR = 'shop-pwa/.claude/worktrees/widget-export/src/'
const BACKEND_DOCS = 'shop-backend/.claude/worktrees/widget-export/docs/'
const MULTI_COVER_PLAN = plan(THREE_STEPS, [COVER_STEPS[0], `   Covers: ${PWA_DIR}`, COVER_STEPS[1], `   Covers: ${BACKEND_DOCS}`])
const multiHashedOf = (hash12, h) => ({ ...hashedOf(hash12, [[PWA_FILE, h]]), parts: partsOf(REPOS) })

// Lower bar and untested findings.
const LB_RULES = (...bullets) => `${rulesOf('lib/')}\n## Lower-bar paths\n${bullets.map((b) => `- ${b}`).join('\n')}`
// A panel finding from the given reviewer cited at the given line of its file.
const citedAt = (f, line, dimension) => ({ ...f, line, citation: `${f.file}:${line}`, dimension })
const sentKeys = (calls) => (calls[1] ? calls[1].args.verifyOnly.map(key) : [])
const coldAt = (title, extra = {}) => ({ file: 'src/a.js', title, issue: `${title} issue`, fix: 'Guard it.', tag: 'important', impact: 0.8, likelihood: 0.6, confidence: 0.5, citation: 'src/a.js:4', verified: true, ...extra })
// A verify-only child that returns each finding it was sent under the bucket its title maps to, as review-mr's routing would.
const childOf = (byTitle) => (w) => {
  const out = reviewOf([], { panel: [], dimensions: [] })
  for (const f of w.verifyOnly) {
    const [bucket, extra = {}] = byTitle[f.title] || []
    if (bucket) out[bucket].push({ ...f, ...extra })
  }
  return out
}
const REAL = { verdict: 'real', reproduction: 'traced the call', reproduced: true, finalScore: 0.6 }
const confirmedLine = (k, tag, score, final, bar = 0.6) => `Finding confirmed: ${k} [${tag}, score ${score}, final ${final}, bar ${bar}] (verify:untested)`

const cases = [
  ['missing arg key throws', async () => {
    const { error } = await run({}, { ...ARGS, vaultRoot: undefined })
    return String(error && error.message).includes('execute-runner requires args')
  }],
  ['a plan with no Implementation Steps blocks before prep:baseline', async () => {
    const { result, prompts } = await run({}, { ...ARGS, plan: plan([]) })
    return same({ blocked: result.blocked, baseline: 'prep:baseline' in prompts }, { blocked: ['The plan has no Implementation Steps.'], baseline: false })
  }],
  ['maxFixRounds as the string "1" throws', async () => {
    const { error } = await run({}, { ...ARGS, maxFixRounds: '1' })
    return String(error && error.message).includes('maxFixRounds must be a non-negative integer')
  }],
  ['baselineFailing as a string throws', async () => {
    const { error } = await run({}, { ...ARGS, baselineFailing: 'lint' })
    return String(error && error.message).includes('baselineFailing must be an array of strings')
  }],
  ['baselineFailing replaces the failing list the validation prompt shows', async () => {
    const { result, prompts } = await run({}, { ...ARGS, baselineFailing: ['lint'] })
    const p = prompts['verify:validation']
    return same({ shown: p.includes('PRE-EXISTING CHECKS:\nNo baseline ran before the build. An earlier run of this plan recorded these checks as failing: lint. Report as fail every step with a failing check that this list does not name, and name each failing check in its evidence. status is pre-existing when a step fails only on a check this list names.\n\nRun each STEP'), unscoped: p.includes('Report every step with a failing check as fail'), permits: p.includes('status is pre-existing when a step fails only on a check this list names.'), none: p.includes('No step is pre-existing.'), failing: result.baseline.verify.failing }, { shown: true, unscoped: false, permits: true, none: false, failing: ['lint'] })
  }],
  ['prep:baseline names the verify command and runs no verify or test command', async () => {
    // The instruction paragraph only, because the REPOS block quotes a repo's hooks text.
    const runs = (p) => p.split('\n\n').pop().split(/(?<=\.)\s+/).filter((s) => /\brun\b[^.]*\b(verify|test)\b/i.test(s) && !s.startsWith('Do not run'))
    const found = (await run()).prompts['prep:baseline']
    const given = (await run({}, { ...ARGS, verifyCommand: 'npm run check' })).prompts['prep:baseline']
    const multi = (await run(MULTI_RUN, MULTI_ARGS)).prompts['prep:baseline']
    return same({ runs: [found, given, multi].map(runs), named: given.includes('npm run check'), told: [found, given].map((p) => p.includes('Do not run the verify command or any test.')), multiTold: multi.includes('Do not run any verify or test command.') }, { runs: [[], [], []], named: true, told: [true, true], multiTold: true })
  }],
  ['the baseline result carries no verify run: exitCode -1 and an empty failing list without baselineFailing', async () => {
    const { result } = await run({ 'prep:baseline': { ...DEFAULTS['prep:baseline'], verify: { command: 'npm test', exitCode: 1, failing: ['lint'] } } })
    return same(result.baseline.verify, { command: 'npm test', exitCode: -1, failing: [] })
  }],
  ['without baselineFailing the validation prompt says no baseline ran, carries no baseline dump and never calls one passed or clean', async () => {
    const p = (await run({ 'prep:baseline': { ...DEFAULTS['prep:baseline'], verify: { command: 'npm test', exitCode: 0, failing: [] } } })).prompts['verify:validation']
    return same({ told: p.includes('PRE-EXISTING CHECKS:\nNo baseline ran before the build. Report every step with a failing check as fail, and name each failing check in its evidence.'), dump: /"(command|exitCode|failing)":/.test(p), passed: /baseline (passed|was clean|is clean)|clean baseline/i.test(p), none: p.includes('No step is pre-existing.') }, { told: true, dump: false, passed: false, none: true })
  }],
  ['priorChangedPaths as a string throws', async () => {
    const { error } = await run({}, { ...ARGS, priorChangedPaths: 'src/z.js' })
    return String(error && error.message).includes('priorChangedPaths must be an array of strings')
  }],
  ['priorChangedPaths seed ALREADY CHANGED, the doc pass and changedPaths', async () => {
    const { result, prompts } = await run({}, { ...ARGS, priorChangedPaths: ['src/z.js'] })
    return same({ implement: prompts['implement:1'].includes('ALREADY CHANGED:\nsrc/z.js\n'), doc: prompts['doc:pass'].includes('CHANGED PATHS:\nsrc/z.js\n'), changedPaths: result.changedPaths },
      { implement: true, doc: true, changedPaths: ['src/z.js', 'src/a.js', 'src/b.js', 'src/c.js'] })
  }],
  ['plan with no Validation Steps blocks and still runs implement:1', async () => {
    const { result, prompts } = await run({}, { ...ARGS, plan: plan(THREE_STEPS, null) })
    return same({ blocked: result.blocked, ran: 'implement:1' in prompts }, { blocked: ['The plan has no Validation Steps, so nothing proves the slice.'], ran: true })
  }],
  ['implement:2 prompt lists the paths implement:1 changed', async () => {
    const { prompts } = await run()
    return prompts['implement:2'].includes('ALREADY CHANGED:\nsrc/a.js\n')
  }],
  ['dead baseline blocks and the run continues to implement:3', async () => {
    const { result, prompts } = await run({ 'prep:baseline': null })
    return same({ blocked: result.blocked, ran: 'implement:3' in prompts }, { blocked: ['The verifier prep:baseline returned nothing.'], ran: true })
  }],
  ['dead implement:2 skips implement:3 and marks incomplete', async () => {
    const { result, prompts } = await run({ 'implement:2': null })
    return same({ ran: 'implement:3' in prompts, incomplete: result.incomplete }, { ran: false, incomplete: ['implement:2'] })
  }],
  ['implement:2 blockers block and skip implement:3', async () => {
    const { result, prompts } = await run({ 'implement:2': stepOf(['src/b.js'], { blockers: ['The test run was denied.'] }) })
    return same({ blocked: result.blocked, ran: 'implement:3' in prompts }, { blocked: ['The implementer implement:2 reported blockers: The test run was denied.'], ran: false })
  }],
  ['every implementer prompt says blockers holds only work the worker could not do', async () => {
    const { prompts } = await run(FULL_RUN)
    const missing = Object.keys(prompts).filter((k) => AGENT_TYPES[k] === I && !prompts[k].includes(BLOCKERS_ONLY))
    return same(missing, [])
  }],
  ['failing validation step runs fix:validation then verify:revalidation, runs 2, child called', async () => {
    const { result, prompts, calls } = await run({ 'verify:validation': FAIL, 'diff:post-doc': diffOf('dddddddddddd') })
    return same({ fix: 'fix:validation' in prompts, reval: 'verify:revalidation' in prompts, runs: result.validation.runs, child: calls.length }, { fix: true, reval: true, runs: 2, child: 1 })
  }],
  ['step still failing after revalidation blocks and skips the child', async () => {
    const { result, calls } = await run({ 'verify:validation': FAIL, 'verify:revalidation': FAIL })
    return same({ blocked: result.blocked, child: calls.length }, { blocked: ['Validation step failed after one fix: 1. Run the unit tests.'], child: 0 })
  }],
  ['a pre-existing step on a check baselineFailing names runs no fix and does not block', async () => {
    const { result, prompts } = await run({ 'verify:validation': preOf(['unit tests']) }, { ...ARGS, baselineFailing: ['unit tests'] })
    return same({ fix: 'fix:validation' in prompts, blocked: result.blocked, preExisting: result.validation.preExisting }, { fix: false, blocked: [], preExisting: ['1. Run the unit tests: unit tests: pre-existing'] })
  }],
  ['a pre-existing step whose failing check baselineFailing does not name turns into fail and goes to fix:validation', async () => {
    const { prompts } = await run({ 'verify:validation': preOf(['unit tests']) }, { ...ARGS, baselineFailing: ['lint'] })
    return (prompts['fix:validation'] || '').includes('FAILING VALIDATION STEPS:\n1. Run the unit tests.\nEVIDENCE: unit tests: pre-existing')
  }],
  ['a pre-existing step whose failing check differs from a baselineFailing name in case or by a suffix turns into fail and goes to fix:validation', async () => {
    const sent = async (names) => 'fix:validation' in (await run({ 'verify:validation': preOf(names) }, { ...ARGS, baselineFailing: ['unit tests'] })).prompts
    return same([await sent(['Unit tests']), await sent(['unit tests e2e'])], [true, true])
  }],
  ['a pre-existing step with an empty failingChecks turns into fail and goes to fix:validation', async () => {
    const { prompts } = await run({ 'verify:validation': preOf([]) }, { ...ARGS, baselineFailing: ['unit tests'] })
    return (prompts['fix:validation'] || '').includes('FAILING VALIDATION STEPS:\n1. Run the unit tests.\nEVIDENCE: unit tests: pre-existing')
  }],
  ['a pre-existing step with one failing check baselineFailing does not name among named ones turns into fail and goes to fix:validation', async () => {
    const { prompts } = await run({ 'verify:validation': preOf(['unit tests', 'lint']) }, { ...ARGS, baselineFailing: ['unit tests'] })
    return (prompts['fix:validation'] || '').includes('FAILING VALIDATION STEPS:\n1. Run the unit tests.\nEVIDENCE: unit tests: pre-existing')
  }],
  ['every validation prompt asks for failingChecks with names copied exactly from PRE-EXISTING CHECKS, and the schema requires it', async () => {
    const listed = await run(FULL_RUN, { ...ARGS, baselineFailing: ['lint'] })
    const none = await run(FULL_RUN)
    const asks = (r) => labelsWhere(r.prompts, (p) => p.includes(FAILING_RULE))
    const labels = ['verify:final', 'verify:revalidation', 'verify:validation']
    return same({ listed: asks(listed), none: asks(none), schema: labels.map((k) => listed.agents[k].schema.properties.results.items.required.includes('failingChecks')) }, { listed: labels, none: labels, schema: [true, true, true] })
  }],
  ['without baselineFailing a step reported pre-existing turns into fail and goes to fix:validation', async () => {
    const { prompts } = await run({ 'verify:validation': preOf(['unit tests']) })
    return 'fix:validation' in prompts && prompts['fix:validation'].includes('FAILING VALIDATION STEPS:\n1. Run the unit tests.\nEVIDENCE: unit tests: pre-existing')
  }],
  ['without baselineFailing a step verify:revalidation reports pre-existing turns into fail and blocks after one fix', async () => {
    const { result } = await run({ 'verify:validation': FAIL, 'verify:revalidation': validationOf('pre-existing') })
    return same(result.blocked, ['Validation step failed after one fix: 1. Run the unit tests.'])
  }],
  ['fix:validation takes a slice-caused failure whose fix lies in an unlisted file with no rule limiting edits to listed files', async () => {
    const renamed = { results: [{ ...FAIL.results[0], evidence: 'tests/legacy.test.js still calls exportRows, which src/a.js renamed' }, FAIL.results[1]] }
    const { prompts } = await run({ 'verify:validation': renamed }, { ...ARGS, plan: SECTIONED_PLAN })
    const p = prompts['fix:validation'] || ''
    return same({ files: p.includes(`AFFECTED FILES:\n${sectionAt(SECTIONED_PLAN, 'Affected Files', 'Plan Changes During Execution')}`), evidence: p.includes('EVIDENCE: tests/legacy.test.js still calls exportRows'), byCause: p.includes('Fix a failing check whose cause lies in the files under AFFECTED FILES or the paths under CHANGED PATHS, and edit whatever file that fix needs, such as a test that still calls a renamed name.'), limited: p.includes('only in the files under AFFECTED FILES') }, { files: true, evidence: true, byCause: true, limited: false })
  }],
  ['fix:validation names a check whose cause lies outside AFFECTED FILES and CHANGED PATHS in blockers and treats doubt as outside', async () => {
    const p = (await run({ 'verify:validation': FAIL })).prompts['fix:validation']
    return p.includes(`Fix only what makes these steps pass, in ${ARGS.repoRoot}. Fix a failing check whose cause lies in the files under AFFECTED FILES or the paths under CHANGED PATHS, and edit whatever file that fix needs, such as a test that still calls a renamed name. When the cause of a failing check lies outside them, change nothing for that check, name it in blockers in one sentence, and go on with the other checks, so a step with two such checks names both. Naming an outside check does not stop the step. If you cannot tell where the cause of a failing check lies, treat it as outside them and name it in blockers, so doubt never becomes an edit of unrelated code. Return changedPaths as`)
  }],
  ['a fix:validation blocker naming a check outside AFFECTED FILES and CHANGED PATHS blocks the run before revalidation', async () => {
    const { result, prompts } = await run({ 'verify:validation': FAIL, 'fix:validation': stepOf(['src/a.js'], { blockers: ['lint: the cause lies outside AFFECTED FILES and CHANGED PATHS'] }) })
    return same({ blocked: result.blocked, reval: 'verify:revalidation' in prompts }, { blocked: ['The implementer fix:validation reported blockers: lint: the cause lies outside AFFECTED FILES and CHANGED PATHS'], reval: false })
  }],
  ['manual step lands in manualChecks and does not block', async () => {
    const { result } = await run({ 'verify:validation': validationOf('manual') })
    return same({ manual: result.validation.manualChecks, blocked: result.blocked }, { manual: ['1. Run the unit tests: unit tests: manual'], blocked: [] })
  }],
  ['deferred step in a worktree run lands in deferred and does not block', async () => {
    const { result } = await run({ 'verify:validation': validationOf('deferred') }, { ...ARGS, inWorktree: true })
    return same({ deferred: result.validation.deferred, blocked: result.blocked }, { deferred: ['1. Run the unit tests'], blocked: [] })
  }],
  ['worktree run offers deferred and carries the seat rule', async () => {
    const { prompts, agents } = await run({}, { ...ARGS, inWorktree: true })
    return same({ deferred: agents['verify:validation'].schema.properties.results.items.properties.status.enum.includes('deferred'), rule: prompts['verify:validation'].includes('Report such a STEP as deferred with needs the seat as evidence') }, { deferred: true, rule: true })
  }],
  ['run outside a worktree offers no deferred and no seat rule', async () => {
    const { prompts, agents } = await run({})
    return same({ deferred: agents['verify:validation'].schema.properties.results.items.properties.status.enum.includes('deferred'), rule: prompts['verify:validation'].includes('needs the seat') }, { deferred: false, rule: false })
  }],
  ['inWorktree as a string throws', async () => {
    const { error } = await run({}, { ...ARGS, inWorktree: 'yes' })
    return String(error && error.message).includes('inWorktree must be a boolean')
  }],
  ['the models map lands on every label by its agent type', async () => {
    const { agents } = await run(FULL_RUN, { ...ARGS, plan: ONCE_PLAN, models: MODELS })
    const labels = Object.keys(AGENT_TYPES)
    const got = Object.fromEntries(labels.map((k) => [k, agents[k] && { model: agents[k].model, effort: agents[k].effort }]))
    return same(got, Object.fromEntries(labels.map((k) => [k, MODELS[AGENT_TYPES[k].replace('toolkit:', '')]])))
  }],
  ['a models map wrapped in agents throws', async () => {
    const { error } = await run({}, { ...ARGS, models: { agents: MODELS } })
    return String(error && error.message).includes('execute-runner models must map agent names to {model, effort} objects')
  }],
  ['a models map with a bare string entry throws', async () => {
    const { error } = await run({}, { ...ARGS, models: { verifier: 'opus' } })
    return String(error && error.message).includes('execute-runner models must map agent names to {model, effort} objects')
  }],
  ['a missing models map throws the requires models sentence', async () => {
    const { error } = await run({}, { ...ARGS, models: undefined })
    return String(error && error.message).includes('execute-runner requires models')
  }],
  ['an empty models map throws', async () => {
    const { error } = await run({}, { ...ARGS, models: {} })
    return String(error && error.message).includes('execute-runner requires models')
  }],
  ['the models map is forwarded to the review-mr child', async () => {
    const { calls } = await run()
    return same(calls[0].args.models, MODELS)
  }],
  ['dead verify:validation blocks and skips the child', async () => {
    const { result, calls } = await run({ 'verify:validation': null })
    return same({ blocked: result.blocked, child: calls.length }, { blocked: ['The verifier verify:validation returned nothing.'], child: 0 })
  }],
  ['empty diff blocks and skips the child', async () => {
    const { result, calls } = await run({ 'diff:red-team': diffOf('e3b0c44298fc', true), 'diff:final': diffOf('e3b0c44298fc', true) })
    return same({ blocked: result.blocked, child: calls.length }, { blocked: ['The diff after implementation is empty.', 'The diff before the cold read is empty.'], child: 0 })
  }],
  ['child is toolkit:review-mr and both cold dimension prompts carry the git rule', async () => {
    const { calls } = await run()
    const dims = calls[0].args.dimensions
    return same({ ref: calls[0].ref, keys: dims.map((d) => d.key), git: dims.every((d) => d.cold && d.prompt.includes(GIT_RULE)) }, { ref: 'toolkit:review-mr', keys: ['cold-read', 'external-reviewer'], git: true })
  }],
  ['child that throws blocks with its message and cold:read still runs', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': new Error('review-mr requires args') })
    return same({ blocked: result.blocked, cold: 'cold:read' in prompts }, { blocked: ['The review-mr child workflow failed: review-mr requires args.'], cold: true })
  }],
  ['child that returns null blocks', async () => {
    const { result } = await run({ 'workflow:review-mr': null })
    return same(result.blocked, ['The review-mr child workflow returned nothing.'])
  }],
  ['finding resolved by file plus title leaves open and blocked empty', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1) })
    return same({ open: result.review.open, blocked: result.blocked }, { open: [], blocked: [] })
  }],
  ['one of two findings resolved at maxFixRounds 1 leaves the other held, not a halt', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1, F2]), 'recheck:1': resolvedOf(F1) })
    return same({ held: result.held.map(key), blocked: result.blocked }, { held: [key(F2)], blocked: [] })
  }],
  ['a held run runs the doc pass, final validation and remember pass', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'diff:post-doc': diffOf('eeeeeeeeeeee') })
    return same({ held: result.held.length, doc: 'doc:pass' in prompts, final: 'verify:final' in prompts, postDoc: 'diff:post-doc' in prompts, remember: result.remember.ran }, { held: 1, doc: true, final: true, postDoc: true, remember: true })
  }],
  ['the held planChanges line names score, final, bar and the step-back sentence', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]) })
    return result.planChanges.includes(heldLine(F1))
  }],
  ['a held entry carries its bar and the step-back sentence', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]) })
    return same([result.held[0].bar, result.held[0].sentence], [0.6, STEP_BACK(1, 1)])
  }],
  ['a held entry at or above its own bar below 0.6 is held at that bar', async () => {
    const low = finding('src/a.js', 'Lower bar', { finalScore: 0.4, bar: 0.3 })
    const { result } = await run({ 'workflow:review-mr': reviewOf([low]) })
    return result.planChanges.includes(heldLine(low, 1, 1, 1, 0.3))
  }],
  ['a doc finding with bar 0 holds at 0.6: final 0.4 stays out of held and final 0.7 is held at bar 0.6', async () => {
    const below = finding('docs/widgets.md', 'Stale export step', { finalScore: 0.4, bar: 0 })
    const above = finding('docs/widgets.md', 'Wrong export flag', { finalScore: 0.7, bar: 0 })
    const { result } = await run({ 'workflow:review-mr': reviewOf([below, above]) })
    return same(result.held.map((f) => [key(f), f.bar]), [[key(above), 0.6]])
  }],
  ['maxFixRounds 0 runs no fix:1 and the confirmed finding is held with no round run', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1]) }, { ...ARGS, maxFixRounds: 0 })
    return same({ fix: 'fix:1' in prompts, held: result.held.map(key), line: result.planChanges.includes(heldLine(F1, 1, 1, 0)), blocked: result.blocked }, { fix: false, held: [key(F1)], line: true, blocked: [] })
  }],
  ['a clean run returns held empty', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1) })
    return same(result.held, [])
  }],
  ['dead fix:1 still halts without the step-back sentence and nothing is held', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'fix:1': null })
    return same({ blocked: result.blocked, held: result.held }, { blocked: ['The implementer fix:1 returned nothing.'], held: [] })
  }],
  ['fix:1 blockers still halt and nothing is held', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'fix:1': stepOf(['src/a.js'], { blockers: ['The edit was denied.'] }) })
    return same({ blocked: result.blocked, held: result.held }, { blocked: ['The implementer fix:1 reported blockers: The edit was denied.'], held: [] })
  }],
  ['dead recheck:1 blocks without the step-back sentence', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': null })
    return same(result.blocked, ['The verifier recheck:1 returned nothing.'])
  }],
  ['changed hash with no fix round blocks naming both hashes', async () => {
    const { result } = await run({ 'diff:final': diffOf('bbbbbbbbbbbb') })
    return same(result.blocked, ['The diff hash changed from aaaaaaaaaaaa to bbbbbbbbbbbb with no fix round.'])
  }],
  ['changed hash after a fix round does not block', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1), 'diff:final': diffOf('bbbbbbbbbbbb') })
    return same(result.blocked, [])
  }],
  ['cold findings land in cold, do not block, and doc:pass runs', async () => {
    const { result, prompts } = await run({ 'cold:read': coldOf(true, false) })
    return same({ cold: result.cold.length, blocked: result.blocked, doc: 'doc:pass' in prompts, remember: 'remember:pass' in prompts }, { cold: 2, blocked: [], doc: true, remember: true })
  }],
  ['COMMAND_FORM_RULE reaches every implementer and verifier prompt that picks its own repo commands', async () => {
    const { prompts, agents } = await run(FULL_RUN)
    const missing = Object.keys(prompts).filter((k) => [I, V].includes(agents[k].agentType) && !prompts[k].includes(COMMAND_FORM_RULE)).sort()
    return same(missing, ['diff:final', 'diff:post-doc', 'diff:red-team', 'diff:verify:1', 'diff:verify:2', 'plan:index', 'remember:pass'])
  }],
  ['every prompt that carries COMMAND_FORM_RULE also carries the process stop sentence', async () => {
    const { prompts } = await run(FULL_RUN)
    const carrying = Object.keys(prompts).filter((k) => prompts[k].includes(COMMAND_FORM_RULE))
    return carrying.length > 0 && same(carrying.filter((k) => !prompts[k].includes(PROCESS_STOP)), [])
  }],
  ['SHARED prompts and verify:validation carry the hook rule, the Write-tool sentence goes to SHARED only', async () => {
    const { prompts } = await run(FULL_RUN)
    const keys = ['implement:1', 'fix:1', 'doc:pass', 'verify:validation', 'recheck:1']
    return same({ refusal: keys.filter((k) => prompts[k].includes(HOOK_REFUSAL)), path: keys.filter((k) => prompts[k].includes(HOOK_SENTENCE)), write: keys.filter((k) => prompts[k].includes(HOOK_WRITE)) }, { refusal: ['implement:1', 'fix:1', 'doc:pass', 'verify:validation'], path: ['implement:1', 'fix:1', 'doc:pass', 'verify:validation'], write: ['implement:1', 'fix:1', 'doc:pass'] })
  }],
  ['panel contextBlock carries the settled decisions with Assumptions and Risks', async () => {
    const { calls } = await run()
    const c = readOf(calls[0].args.contextBlock, PLAN)
    return same(['SETTLED DECISIONS:', 'is not a finding', 'unless the tree contradicts the decision', ASSUMPTION, RISK].filter((s) => !c.includes(s)), [])
  }],
  ['panel contextBlock says a rule breach or contradicted doc line is never settled', async () => {
    const { calls } = await run()
    return calls[0].args.contextBlock.includes('is never settled by an Assumption or Risk')
  }],
  ['panel contextBlock falls back to none for a plan with no Assumptions or Risks', async () => {
    const bare = PLAN.replace(`## Assumptions\n\n${ASSUMPTION}\n\n`, '').replace(`## Risks\n\n${RISK}\n\n`, '')
    const { calls } = await run({}, { ...ARGS, plan: bare })
    const c = readOf(calls[0].args.contextBlock, bare)
    return same(['ASSUMPTIONS:\nnone', 'RISKS:\nnone'].filter((s) => !c.includes(s)), [])
  }],
  ['doc:pass changedPaths trigger verify:final, runs 2', async () => {
    const { result, prompts } = await run({ 'doc:pass': docPassOf({ changedPaths: ['docs/widgets.md'] }), 'diff:post-doc': diffOf('eeeeeeeeeeee') })
    return same({ final: 'verify:final' in prompts, runs: result.validation.runs }, { final: true, runs: 2 })
  }],
  ['failing verify:final blocks with the after-doc-pass sentence', async () => {
    const { result } = await run({ 'doc:pass': docPassOf({ changedPaths: ['docs/widgets.md'] }), 'diff:post-doc': diffOf('eeeeeeeeeeee'), 'verify:final': FAIL })
    return same(result.blocked, ['Validation step failed after the doc pass: 1. Run the unit tests.'])
  }],
  ['clean run returns blocked empty, remember ran, changedPaths as the union', async () => {
    const { result } = await run({ 'implement:3': stepOf(['src/a.js', 'src/c.js']), 'doc:pass': docPassOf({ changedPaths: ['docs/widgets.md'] }) })
    return same({ blocked: result.blocked, ran: result.remember.ran, changedPaths: result.changedPaths }, { blocked: [], ran: true, changedPaths: ['src/a.js', 'src/b.js', 'src/c.js', 'docs/widgets.md'] })
  }],
  ['blocked run skips remember:pass and returns ran false with the material', async () => {
    const { result, prompts } = await run({ 'prep:baseline': null })
    return same({ called: 'remember:pass' in prompts, remember: result.remember }, { called: false, remember: { ran: false, material: ['The exporter streams rows (src/a.js:4).'], proposals: [], topicsUpdated: [], rememberLine: '', reason: '' } })
  }],
  ['FENCED_PLAN yields three steps despite a fenced Validation Steps heading', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: FENCED_PLAN })
    return same(implementLabels(prompts), ['implement:1', 'implement:2', 'implement:3'])
  }],
  ['HEADED_PLAN yields three steps despite a numbered sublist in step 2', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: HEADED_PLAN })
    return same(implementLabels(prompts), ['implement:1', 'implement:2', 'implement:3'])
  }],
  ['dead diff:final blocks, skips cold:read and doc:pass, final hash null', async () => {
    const { result, prompts } = await run({ 'diff:final': null })
    return same({ blocked: result.blocked, cold: 'cold:read' in prompts, doc: 'doc:pass' in prompts, final: result.diffHashes.final }, { blocked: ['The verifier diff:final returned nothing.'], cold: false, doc: false, final: null })
  }],
  ['dead cold:read blocks and leaves cold null', async () => {
    const { result } = await run({ 'cold:read': null })
    return same({ blocked: result.blocked, cold: result.cold }, { blocked: ['The code-reviewer cold:read returned nothing.'], cold: null })
  }],
  ['dead doc:pass blocks and leaves docPass null', async () => {
    const { result } = await run({ 'doc:pass': null })
    return same({ blocked: result.blocked, docPass: result.docPass }, { blocked: ['The implementer doc:pass returned nothing.'], docPass: null })
  }],
  ['doc:pass blockers block', async () => {
    const { result } = await run({ 'doc:pass': docPassOf({ blockers: ['The docs tree is read-only.'] }) })
    return same(result.blocked, ['The implementer doc:pass reported blockers: The docs tree is read-only.'])
  }],
  ['fix:1 blockers block', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'fix:1': stepOf(['src/a.js'], { blockers: ['The edit was denied.'] }), 'recheck:1': resolvedOf(F1) })
    return same(result.blocked, ['The implementer fix:1 reported blockers: The edit was denied.'])
  }],
  ['every label runs as its expected agentType', async () => {
    const { agents } = await run(FULL_RUN, { ...ARGS, plan: ONCE_PLAN })
    return same(byLabel(agents, 'agentType'), AGENT_TYPES)
  }],
  ['every label runs in its expected phase', async () => {
    const { agents } = await run(FULL_RUN, { ...ARGS, plan: ONCE_PLAN })
    return same(byLabel(agents, 'phase'), PHASES)
  }],
  ['capture schema requires paths and remember schema requires blockers', async () => {
    const { agents } = await run(FULL_RUN)
    return same({ diff: agents['diff:red-team'].schema.required, remember: agents['remember:pass'].schema.required.includes('blockers') }, { diff: ['diffPath', 'hash12', 'empty', 'paths', 'pathHashes'], remember: true })
  }],
  ['child call carries the diff path, repo, context rules, repoState, dimensions and panel', async () => {
    const { calls } = await run()
    const c = calls[0].args
    return same({ diffPath: c.diffPath, repoRoot: c.repoRoot, rules: c.contextBlock.includes(SCRATCH_ONLY) && c.contextBlock.includes(GIT_RULE), repoState: c.repoState, keys: c.dimensions.map((d) => d.key), reviewers: c.registryReviewers }, { diffPath: '/scratch/slice-aaaaaaaaaaaa.diff', repoRoot: '/repo', rules: true, repoState: REPO_STATE, keys: ['cold-read', 'external-reviewer'], reviewers: STANDING })
  }],
  ['the scratch-only rule reaches cold:read and both cold dimensions, no other agent prompt', async () => {
    const { prompts, calls } = await run(FULL_RUN)
    return same({ labels: labelsWhere(prompts, (p) => p.includes(SCRATCH_ONLY)), dims: calls[0].args.dimensions.every((d) => d.prompt.includes(SCRATCH_ONLY)) }, { labels: ['cold:read'], dims: true })
  }],
  ['every agent prompt but plan:index and remember:pass carries the git rule', async () => {
    const { prompts } = await run(FULL_RUN)
    return same(labelsWhere(prompts, (p) => !p.includes(GIT_RULE)), ['plan:index', 'remember:pass'])
  }],
  ['capture prompt runs slice-capture.py on the scratch dir, HEAD and repoRoot', async () => {
    const { prompts } = await run()
    return prompts['diff:red-team'].includes("python3 /plugin/scripts/slice-capture.py --scratch '/scratch' --base HEAD --root '/repo'\n")
  }],
  ['a single-root capture prompt asks for no parts', async () => {
    const { prompts } = await run()
    return !prompts['diff:red-team'].includes('parts')
  }],
  ['remember prompt carries the plan Related Topics under RELATED TOPICS', async () => {
    const { reads } = await run()
    return reads['remember:pass'].includes('RELATED TOPICS:\n- [[Widgets]]')
  }],
  ['clean run returns every top-level key', async () => {
    const { result } = await run()
    return same(Object.keys(result), RETURN_KEYS)
  }],
  ['clean run review returns every review key', async () => {
    const { result } = await run()
    return same(Object.keys(result.review), REVIEW_KEYS)
  }],
  ['capture paths land in diffFiles', async () => {
    const { result } = await run({ 'diff:red-team': diffOf('aaaaaaaaaaaa', false, ['src/a.js', 'notes.txt']), 'diff:final': diffOf('aaaaaaaaaaaa', false, ['notes.txt']), 'diff:post-doc': diffOf('cccccccccccc', false, ['src/a.js', 'docs/widgets.md']) })
    return same(result.diffFiles, { redTeam: ['src/a.js', 'notes.txt'], final: ['notes.txt'], postDoc: ['src/a.js', 'docs/widgets.md'] })
  }],
  ['dead reviewers block with their names and land in review.dead', async () => {
    const { result } = await run({ 'workflow:review-mr': { ...reviewOf([]), dead: ['toolkit:pr-test-analyzer', 'cold-read'] } })
    return same({ blocked: result.blocked, dead: result.review.dead }, { blocked: ['The review panel lost 2 reviewers: toolkit:pr-test-analyzer, cold-read.'], dead: ['toolkit:pr-test-analyzer', 'cold-read'] })
  }],
  ['one result for two steps blocks and skips fix:validation', async () => {
    const { result, prompts } = await run({ 'verify:validation': { results: [resultOf('fail')] } })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts }, { blocked: ['Validation returned 1 results for 2 steps.', 'Validation step failed: 1. Run the unit tests.'], fix: false })
  }],
  ['count mismatch at verify:validation stops the run before the child, the cold read and the doc pass', async () => {
    const { result, prompts, calls } = await run({ 'verify:validation': { results: [resultOf('pass')] } })
    return same({ child: calls.length, ran: ['diff:red-team', 'cold:read', 'doc:pass', 'remember:pass'].filter((k) => k in prompts), review: result.review, runs: result.validation.runs }, { child: 0, ran: [], review: null, runs: 1 })
  }],
  ['zero results for two steps blocks', async () => {
    const { result } = await run({ 'verify:validation': { results: [] } })
    return same(result.blocked, ['Validation returned 0 results for 2 steps.'])
  }],
  ['all-manual validation does not block and allPass is false', async () => {
    const { result } = await run({ 'verify:validation': { results: [resultOf('manual'), { ...resultOf('manual'), step: '2. Export one widget by hand.' }] } })
    return same({ blocked: result.blocked, allPass: result.validation.allPass }, { blocked: [], allPass: false })
  }],
  ['empty diff:final after a fix round blocks and skips cold:read', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1), 'diff:final': diffOf('e3b0c44298fc', true) })
    return same({ blocked: result.blocked, cold: 'cold:read' in prompts }, { blocked: ['The diff before the cold read is empty.'], cold: false })
  }],
  ['untested: a cold finding the cold reader did not verify still goes to the verifyOnly child and does not block', async () => {
    const { result, calls } = await run({ 'cold:read': coldOf(false) })
    return same({ sent: calls[1].args.verifyOnly.map((f) => f.detail), blocked: result.blocked }, { sent: ['issue 0'], blocked: [] })
  }],
  ['remember:pass blockers leave the run unblocked with ran false and the reason', async () => {
    const { result } = await run({ 'remember:pass': { ...DEFAULTS['remember:pass'], blockers: ['The vault-fs.sh mv was denied.', 'The topic note changed during the run.'] } })
    return same({ blocked: result.blocked, incomplete: result.incomplete, ran: result.remember.ran, reason: result.remember.reason }, { blocked: [], incomplete: [], ran: false, reason: 'The implementer remember:pass reported blockers: The vault-fs.sh mv was denied. The topic note changed during the run.' })
  }],
  ['a dead remember:pass leaves the run unblocked with ran false, the material and the reason', async () => {
    const { result } = await run({ 'remember:pass': null })
    return same({ blocked: result.blocked, incomplete: result.incomplete, remember: result.remember }, { blocked: [], incomplete: [], remember: { ran: false, material: ['The exporter streams rows (src/a.js:4).'], proposals: [], topicsUpdated: [], rememberLine: '', reason: 'The implementer remember:pass returned nothing.' } })
  }],
  ['a clean run returns an empty remember.reason', async () => (await run()).result.remember.reason === ''],
  ['planChanges carry the validation fix and each fix round deviation', async () => {
    const { result } = await run({ 'verify:validation': FAIL, 'fix:validation': stepOf(['src/a.js'], { result: 'Guarded the null.', deviations: ['Also touched src/d.js.'] }), 'workflow:review-mr': reviewOf([F1]), 'fix:1': stepOf(['src/a.js'], { deviations: ['Renamed the helper.'] }), 'recheck:1': resolvedOf(F1) })
    return same(result.planChanges, ['Validation fix: Guarded the null.', 'Validation fix deviation: Also touched src/d.js.', 'Fix round 1: Renamed the helper.', 'Fix round 1 resolved: src/a.js: Null widget crashes the export'])
  }],
  ['two fix rounds resolve the second finding on round 2', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1, F2]), 'recheck:1': resolvedOf(F1), 'fix:2': stepOf(['src/b.js']), 'recheck:2': resolvedOf(F2) }, { ...ARGS, maxFixRounds: 2 })
    const fix2 = prompts['fix:2']
    return same({ open: result.review.open, fixed: result.review.fixed.map((f) => f.title), blocked: result.blocked, round2: fix2.includes(F2.title) && !fix2.includes(F1.title) }, { open: [], fixed: [F1.title, F2.title], blocked: [], round2: true })
  }],
  ['a fix round alone triggers verify:final, runs 2', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1), 'diff:post-doc': diffOf('eeeeeeeeeeee') })
    return same({ final: 'verify:final' in prompts, runs: result.validation.runs }, { final: true, runs: 2 })
  }],
  ['dead doc:pass skips remember:pass', async () => {
    const { result, prompts } = await run({ 'doc:pass': null })
    return same({ called: 'remember:pass' in prompts, ran: result.remember.ran }, { called: false, ran: false })
  }],
  ['tilde fence hides a Validation Steps heading and a numbered heading', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: TILDE_PLAN })
    return same({ labels: implementLabels(prompts), validation: reads['verify:validation'].includes('Not a step') }, { labels: ['implement:1', 'implement:2', 'implement:3'], validation: false })
  }],
  ['four-backtick fence wrapping a three-backtick block keeps its Validation Steps line in step 2', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: NESTED_PLAN })
    return same({ labels: implementLabels(prompts), step2: stepText(reads, 2).includes('## Validation Steps'), validation: reads['verify:validation'].includes('Not a step') }, { labels: ['implement:1', 'implement:2', 'implement:3'], step2: true, validation: false })
  }],
  ['unnumbered ### subheadings stay inside numbered steps', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: REFERENCE_PLAN })
    return same({ labels: implementLabels(prompts), step1: stepText(reads, 1).includes('### Directory layout') && stepText(reads, 1).includes('### Reference') }, { labels: ['implement:1', 'implement:2', 'implement:3'], step1: true })
  }],
  ['### Step headings over numbered sub-lists split one step per heading', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: STEP_HEADED_PLAN })
    return same({ labels: implementLabels(prompts), steps: prompts['implement:1'].includes('\n\nSTEPS:\nStep 1: Skeleton (your step)\nStep 2: Schema\n\n'), step2: stepText(reads, 2) }, { labels: ['implement:1', 'implement:2'], steps: true, step2: '### Step 2: Schema\n\n1. Add the widgets table.\n2. Seed one widget.' })
  }],
  ['### Phase headings with no numbered lines split one step per phase', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: PHASE_PLAN })
    return same({ labels: implementLabels(prompts), steps: prompts['implement:1'].includes('\n\nSTEPS:\nPhase A (your step)\nPhase B\n\n') }, { labels: ['implement:1', 'implement:2'], steps: true })
  }],
  ['### headings over a numbered list under the first heading split one step per heading', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: SUBSTEP_PLAN })
    return same({ labels: implementLabels(prompts), steps: prompts['implement:1'].includes('\n\nSTEPS:\nStep 1: Skeleton (your step)\nStep 2: Route\n\n') }, { labels: ['implement:1', 'implement:2'], steps: true })
  }],
  ['numbered Validation Steps with a trailing ### Tripwires list render three STEPs with the tripwires in STEP 3', async () => {
    const { reads } = await run({}, { ...ARGS, plan: plan(THREE_STEPS, TRIPWIRE_LINES) })
    const p = reads['verify:validation']
    return same({ step3: p.includes(`STEP 3:\n${TRIPWIRE_STEP_3}`), count: p.includes('Return exactly 3 results, one per STEP, in order') }, { step3: true, count: true })
  }],
  ['numbered Implementation Steps with a trailing ### Tripwires list run three implementers with the tripwires in step 3', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: plan(TRIPWIRE_LINES) })
    return same({ labels: implementLabels(prompts), step3: stepText(reads, 3) }, { labels: ['implement:1', 'implement:2', 'implement:3'], step3: TRIPWIRE_STEP_3 })
  }],
  ['bullets under two ### headings in Validation Steps render two STEPs', async () => {
    const { reads } = await run({}, { ...ARGS, plan: plan(THREE_STEPS, BULLET_HEADED_LINES) })
    const p = reads['verify:validation']
    return same({ steps: p.includes('STEP 1:\n### Automated\n\n- Run the unit tests.\n\nSTEP 2:\n### Manual\n\n- Export one widget by hand.'), count: p.includes('Return exactly 2 results, one per STEP, in order') }, { steps: true, count: true })
  }],
  ['one intro ### heading over a numbered list splits on the numbered lines', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: INTRO_HEADING_PLAN })
    return same({ labels: implementLabels(prompts), step1: stepText(reads, 1) }, { labels: ['implement:1', 'implement:2', 'implement:3'], step1: `### Overview\n\nThe exporter streams rows.\n\n${THREE_STEPS[0]}` })
  }],
  ['an unnumbered ### heading between numbered ### headings stays inside its step', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: MIXED_HEADING_PLAN })
    return same({ labels: implementLabels(prompts), step1: stepText(reads, 1) }, { labels: ['implement:1', 'implement:2'], step1: '### 1. Add the exporter\n\n### Notes\n\nKeep rows streamed.' })
  }],
  ['numbered steps before two ### blocks with their own lists split on the numbered steps', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: TWO_TRAILERS_PLAN })
    return same(implementLabels(prompts), ['implement:1', 'implement:2', 'implement:3'])
  }],
  ['prose-only Implementation Steps run as one step holding the whole text', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: PROSE_PLAN })
    return same({ labels: implementLabels(prompts), step: stepText(reads, 1) }, { labels: ['implement:1'], step: 'Add the exporter in src/a.js and wire the route.\n\nThen document it.' })
  }],
  ['paren markers split the steps', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: PAREN_PLAN })
    return same(implementLabels(prompts), ['implement:1', 'implement:2'])
  }],
  ['the stdin rule reaches every validation run and not the baseline', async () => {
    const { prompts } = await run(FULL_RUN)
    return same(labelsWhere(prompts, (p) => p.includes(STDIN_RULE)), ['verify:final', 'verify:revalidation', 'verify:validation'])
  }],
  ['empty diff:post-doc blocks, nulls postDoc and skips remember:pass', async () => {
    const { result, prompts } = await run({ 'diff:post-doc': diffOf('e3b0c44298fc', true) })
    return same({ blocked: result.blocked, hash: result.diffHashes.postDoc, paths: result.diffFiles.postDoc, remember: 'remember:pass' in prompts }, { blocked: ['The diff after the doc pass is empty.'], hash: null, paths: null, remember: false })
  }],
  ['dead diff:post-doc blocks, nulls postDoc and skips remember:pass', async () => {
    const { result, prompts } = await run({ 'diff:post-doc': null })
    return same({ blocked: result.blocked, hash: result.diffHashes.postDoc, paths: result.diffFiles.postDoc, remember: 'remember:pass' in prompts }, { blocked: ['The verifier diff:post-doc returned nothing.'], hash: null, paths: null, remember: false })
  }],
  ['blocked before the doc pass skips doc:pass, verify:final and diff:post-doc and adds no sentence', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': { ...reviewOf([F1]), dead: ['cold-read'] }, 'recheck:1': resolvedOf(F1) })
    return same({ ran: ['doc:pass', 'verify:final', 'diff:post-doc'].filter((k) => k in prompts), docPass: result.docPass, blocked: result.blocked }, { ran: [], docPass: null, blocked: ['The review panel lost 1 reviewers: cold-read.'] })
  }],
  ['clean run still runs doc:pass and diff:post-doc', async () => {
    const { result, prompts } = await run()
    return same({ ran: ['doc:pass', 'diff:post-doc'].filter((k) => k in prompts), docPass: result.docPass !== null }, { ran: ['doc:pass', 'diff:post-doc'], docPass: true })
  }],
  ['count mismatch with a failing result blocks with both sentences and skips fix:validation', async () => {
    const { result, prompts } = await run({ 'verify:validation': FAIL }, { ...ARGS, plan: plan(THREE_STEPS, [...VALIDATION_LINES, '3. Check the log.']) })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts }, { blocked: ['Validation returned 2 results for 3 steps.', 'Validation step failed: 1. Run the unit tests.'], fix: false })
  }],
  ['fix:1 blockers at maxFixRounds 2 stop the loop before recheck:1 and fix:2', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'fix:1': stepOf(['src/a.js'], { blockers: ['The edit was denied.'] }), 'recheck:1': { results: [] }, 'fix:2': stepOf(['src/a.js']) }, { ...ARGS, maxFixRounds: 2 })
    return same(['recheck:1', 'fix:2'].filter((k) => k in prompts), [])
  }],
  ['dead fix:1 with a changed hash yields the dead-fix sentence only', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'fix:1': null, 'diff:final': diffOf('bbbbbbbbbbbb') })
    return same(result.blocked, ['The implementer fix:1 returned nothing.'])
  }],
  ['same title in another file stays open when only one resolves', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1, F3]), 'recheck:1': resolvedOf(F1) })
    return same(result.review.open.map((f) => f.file), ['src/c.js'])
  }],
  ['count mismatch at verify:revalidation blocks', async () => {
    const { result } = await run({ 'verify:validation': FAIL, 'verify:revalidation': { results: [resultOf('pass')] } })
    return same(result.blocked, ['Validation returned 1 results for 2 steps.'])
  }],
  ['count mismatch at verify:final blocks', async () => {
    const { result } = await run({ 'doc:pass': docPassOf({ changedPaths: ['docs/widgets.md'] }), 'diff:post-doc': diffOf('eeeeeeeeeeee'), 'verify:final': { results: [resultOf('pass')] } })
    return same(result.blocked, ['Validation returned 1 results for 2 steps.'])
  }],
  ['a fence line with an info string does not close the open fence', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: INFO_FENCE_PLAN })
    return same({ labels: implementLabels(prompts), validation: reads['verify:validation'].includes('Not a step') }, { labels: ['implement:1', 'implement:2', 'implement:3'], validation: false })
  }],
  ['remember:pass blockers keep the topicsUpdated the worker reports', async () => {
    const { result } = await run({ 'remember:pass': { ...DEFAULTS['remember:pass'], blockers: ['The vault-fs.sh mv was denied.'] } })
    return same(result.remember.topicsUpdated, ['[[Widgets]]'])
  }],
  ['cold is null when the cold read did not run', async () => {
    const { result } = await run({ 'diff:final': null })
    return same(result.cold, null)
  }],
  ['the git rule allows symbolic-ref, merge-base --is-ancestor and the quotePath prefix', async () => {
    const { prompts } = await run()
    const p = prompts['prep:baseline']
    return same(['git symbolic-ref with one ref argument', 'git merge-base --is-ancestor', 'A -c core.quotePath=false prefix on one of these commands keeps it read-only.'].filter((s) => !p.includes(s)), [])
  }],
  ['a bulleted Validation Steps section with a Tripwires block is one STEP and one result does not block', async () => {
    const { result, reads } = await run({ 'verify:validation': { results: [resultOf('pass')] } }, { ...ARGS, plan: plan(THREE_STEPS, ['- Run the unit tests.', '- Export one widget by hand.', '', 'Tripwires:', '- The export writes no rows.']) })
    const p = reads['verify:validation']
    return same({ blocked: result.blocked, step1: p.includes('STEP 1:\n- Run the unit tests.'), step2: p.includes('STEP 2:'), count: p.includes('Return exactly 1 results') }, { blocked: [], step1: true, step2: false, count: true })
  }],
  ['a numbered Validation Steps section renders one STEP per item and asks for that many results', async () => {
    const { reads } = await run()
    const p = reads['verify:validation']
    return same({ steps: p.includes('STEP 1:\n1. Run the unit tests.\n\nSTEP 2:\n2. Export one widget by hand.'), count: p.includes('Return exactly 2 results, one per STEP, in order') }, { steps: true, count: true })
  }],
  ['a review-mr return without dead blocks', async () => {
    const { result } = await run({ 'workflow:review-mr': { confirmed: [], refuted: [], unverified: [], openQuestions: [] } })
    return same({ blocked: result.blocked, dead: result.review.dead }, { blocked: ['The review panel did not report which reviewers ran.'], dead: [] })
  }],
  ['text before ### 1. joins step 1', async () => {
    const { prompts, reads } = await run({}, { ...ARGS, plan: PREAMBLE_PLAN })
    return same({ labels: implementLabels(prompts), step1: stepText(reads, 1) }, { labels: ['implement:1', 'implement:2'], step1: 'Read the exporter notes first.\n\n### 1. Add the exporter\nWrite src/a.js.' })
  }],
  ['a reviewRules value that is not a string throws', async () => {
    const { error } = await run({}, { ...ARGS, reviewRules: 5 })
    return String(error && error.message).includes('execute-runner reviewRules must be a string when given')
  }],
  ['a reviewMr value that is neither a name nor {scriptPath} throws', async () => {
    const { error } = await run({}, { ...ARGS, reviewMr: { path: '/repo/review-mr.js' } })
    return String(error && error.message).includes('execute-runner reviewMr must be a workflow name or {scriptPath} when given')
  }],
  ['without reviewMr the child ref is toolkit:review-mr', async () => {
    const { calls } = await run()
    return calls[0].ref === 'toolkit:review-mr'
  }],
  ['a reviewMr name is the child ref', async () => {
    const { calls } = await run({}, { ...ARGS, reviewMr: 'x:review-mr' })
    return calls[0].ref === 'x:review-mr'
  }],
  ['a reviewMr {scriptPath} is the child ref', async () => {
    const ref = { scriptPath: '/repo/plugins/toolkit/workflows/review-mr.js' }
    const { calls } = await run({}, { ...ARGS, reviewMr: ref })
    return same(calls[0].ref, ref)
  }],
  ['reviewRules text reaches the contextBlock under its heading', async () => {
    const { calls } = await run({}, { ...ARGS, reviewRules: 'Nit cap five.' })
    return calls[0].args.contextBlock.includes('REVIEW RULES (REVIEW.md on the default branch):\nNit cap five.')
  }],
  ['without reviewRules the contextBlock carries no review rules heading', async () => {
    const { calls } = await run()
    return !calls[0].args.contextBlock.includes('REVIEW RULES')
  }],
  ['docs/a.md and README.md pick the docs-only panel', async () => {
    const { result, calls } = await onPaths(['docs/a.md', 'README.md'])
    return same({ reviewers: calls[0].args.registryReviewers, rule: result.review.panelRule }, { reviewers: DOCS_ONLY, rule: 'docs only' })
  }],
  ['a SKILL.md path alone picks the standing panel', async () => {
    const { result, calls } = await onPaths(['plugins/toolkit/skills/x/SKILL.md'])
    return same({ reviewers: calls[0].args.registryReviewers, rule: result.review.panelRule }, { reviewers: STANDING, rule: 'standing' })
  }],
  ['a hooks path picks the full panel', async () => {
    const { result, calls } = await onPaths(['plugins/toolkit/hooks/x.sh'])
    return same({ reviewers: calls[0].args.registryReviewers, rule: result.review.panelRule }, { reviewers: FULL, rule: 'high-risk path' })
  }],
  ['a scripts path alone picks the full panel', async () => {
    const { result, calls } = await onPaths(['plugins/toolkit/scripts/x.sh'])
    return same({ reviewers: calls[0].args.registryReviewers, rule: result.review.panelRule }, { reviewers: FULL, rule: 'high-risk path' })
  }],
  ['a workflows path alone picks the full panel', async () => {
    const { result, calls } = await onPaths(['plugins/toolkit/workflows/x.js'])
    return same({ reviewers: calls[0].args.registryReviewers, rule: result.review.panelRule }, { reviewers: FULL, rule: 'high-risk path' })
  }],
  ['a .github markdown path picks the full panel, so high risk beats docs only', async () => {
    const { calls } = await onPaths(['.github/workflows/docs.md'])
    return same(calls[0].args.registryReviewers, FULL)
  }],
  ['a REVIEW.md High-risk paths bullet makes a skill path pick the full panel', async () => {
    const { calls } = await onPaths(['plugins/toolkit/skills/x/SKILL.md'], { ...ARGS, reviewRules: rulesOf('plugins/toolkit/skills/') })
    return same(calls[0].args.registryReviewers, FULL)
  }],
  ['a backticked High-risk paths bullet also picks the full panel', async () => {
    const { calls } = await onPaths(['plugins/toolkit/skills/x/SKILL.md'], { ...ARGS, reviewRules: rulesOf('`plugins/toolkit/skills/`') })
    return same(calls[0].args.registryReviewers, FULL)
  }],
  ['a src path picks the standing panel', async () => {
    const { result, calls } = await onPaths(['src/a.js'])
    return same({ reviewers: calls[0].args.registryReviewers, rule: result.review.panelRule }, { reviewers: STANDING, rule: 'standing' })
  }],
  ['a docs path beside a src path picks the standing panel', async () => {
    const { calls } = await onPaths(['docs/a.md', 'src/a.js'])
    return same(calls[0].args.registryReviewers, STANDING)
  }],
  ['an empty path list picks the standing panel', async () => {
    const { calls } = await onPaths([])
    return same(calls[0].args.registryReviewers, STANDING)
  }],
  ['a Paths to skip bullet in REVIEW.md does not pick the full panel', async () => {
    const { calls } = await onPaths(['LICENSE'], { ...ARGS, reviewRules: rulesOf('plugins/toolkit/skills/') })
    return same(calls[0].args.registryReviewers, STANDING)
  }],
  ['an Always check bullet in REVIEW.md does not pick the full panel', async () => {
    const { calls } = await onPaths(['docs/x.md'], { ...ARGS, reviewRules: rulesOf('plugins/toolkit/skills/') })
    return same(calls[0].args.registryReviewers, DOCS_ONLY)
  }],
  ['result.review reports the chosen panel and rule', async () => {
    const { result } = await onPaths(['plugins/toolkit/hooks/x.sh'])
    return same({ panel: result.review.panel, rule: result.review.panelRule }, { panel: FULL, rule: 'high-risk path' })
  }],
  ['a lost verifier blocks with its dimensions and cold:read still runs', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([], { verifierDead: ['toolkit:code-reviewer'] }) })
    return same({ blocked: result.blocked, cold: 'cold:read' in prompts }, { blocked: ['The review panel lost the verifier for 1 dimensions: toolkit:code-reviewer.'], cold: true })
  }],
  ['a lost reviewer and a lost verifier report both sentences', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { dead: ['cold-read'], verifierDead: ['toolkit:code-reviewer'] }) })
    return same(result.blocked, ['The review panel lost 1 reviewers: cold-read.', 'The review panel lost the verifier for 1 dimensions: toolkit:code-reviewer.'])
  }],
  ['a child without a verifierDead array does not block on it and reports an empty list', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { verifierDead: undefined }) })
    return same({ blocked: result.blocked, verifierDead: result.review.verifierDead }, { blocked: [], verifierDead: [] })
  }],
  ['nits with no confirmed finding start fix:1 under the default nits value', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([], { nits: [N1] }) })
    return String(prompts['fix:1']).includes(`NITS:\n${key(N1)} [nit, final score 0.4, bar 0.6, not reproduced]`)
  }],
  ['a nits value other than fix or skip throws the nits sentence', async () => {
    const { error } = await run({}, { ...ARGS, nits: 'later' })
    return String(error && error.message).includes('execute-runner nits must be fix or skip when given, got "later"')
  }],
  ['a nits-only round whose recheck resolves N1 puts N1 in review.fixed', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { nits: [N1] }), 'recheck:1': resolvedOf(N1) })
    return same(result.review.fixed.map(key), [key(N1)])
  }],
  ['nits skip with F1 and N1 renders no nit in fix:1 and keeps N1 out of open and in nits', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1) }, { ...ARGS, nits: 'skip' })
    return same({ none: prompts['fix:1'].includes('NITS:\nnone'), open: result.review.open.map(key), nits: result.review.nits.map(key) }, { none: true, open: [], nits: [key(N1)] })
  }],
  ['nits skip with N1 alone runs no fix:1', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([], { nits: [N1] }) }, { ...ARGS, nits: 'skip' })
    return !('fix:1' in prompts)
  }],
  ['a nits-only round at maxFixRounds 2 that leaves N1 open runs no fix:2', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([], { nits: [N1] }), 'fix:2': stepOf(['src/d.js']) }, { ...ARGS, maxFixRounds: 2 })
    return 'fix:1' in prompts && !('fix:2' in prompts)
  }],
  ['a seat run with N1 alone and no nits arg runs no fix:1', async () => {
    const { prompts, calls } = await run({ 'workflow:review-mr': reviewOf([], { nits: [N1] }) }, SEAT_PANEL)
    return calls.length === 1 && !('fix:1' in prompts)
  }],
  ['a seat run with F1 and N1 and no nits arg carries N1 into fix:1', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1, N1) }, SEAT_PANEL)
    return String(prompts['fix:1']).includes(`NITS:\n${key(N1)} [nit`)
  }],
  ['a seat run with F1 and N1 under nits skip runs fix:1 with no nit', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1) }, { ...SEAT_PANEL, nits: 'skip' })
    return String(prompts['fix:1']).includes('NITS:\nnone')
  }],
  ['a confirmed finding at finalScore 0.4 alone starts fix:1 and resolves', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([L1]), 'recheck:1': resolvedOf(L1) })
    return same({ fix: 'fix:1' in prompts, open: result.review.open, blocked: result.blocked }, { fix: true, open: [], blocked: [] })
  }],
  ['a confirmed nit renders under CONFIRMED FINDINGS with its nit tag and reproduced state', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([L1]), 'recheck:1': resolvedOf(L1) })
    return prompts['fix:1'].includes(`CONFIRMED FINDINGS:\n${key(L1)} [nit, final score 0.4, bar 0.6, cited line read]`)
  }],
  ['fix:1 confines a confirmed nit to its cited line', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([L1]), 'recheck:1': resolvedOf(L1) })
    return prompts['fix:1'].includes('Fix a confirmed finding tagged nit only at its cited line')
  }],
  ['fix:1 applies the class rule only to a confirmed finding tagged important at or above its bar', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([W1]), 'recheck:1': resolvedOf(W1) })
    return prompts['fix:1'].includes('when its tag is important and its finalScore is at or above its bar, fix every instance of that class of defect in the slice')
  }],
  ['fix:1 confines an important confirmed finding at 0.45 to its cited line', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([W1]), 'recheck:1': resolvedOf(W1) })
    const p = prompts['fix:1']
    return same([`${key(W1)} [important, final score 0.45, bar 0.6, cited line read]`, 'fix any confirmed finding below its bar only at its cited line'].filter((s) => !p.includes(s)), [])
  }],
  ['fix:1 lists the confirmed finding and the nit under their own headings with tag, final score and reproduced state', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1, N1) })
    const p = prompts['fix:1']
    return same([`CONFIRMED FINDINGS:\n${key(F1)} [important, final score 0.7, bar 0.6, reproduced]`, `NITS:\n${key(N1)} [nit, final score 0.4, bar 0.6, not reproduced]`].filter((s) => !p.includes(s)), [])
  }],
  ['fix:1 carries the class sentence and the cited-line nit sentence', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1, N1) })
    const p = prompts['fix:1']
    return same(['fix every instance of that class of defect in the slice, not one line', 'For each nit, fix only the cited line'].filter((s) => !p.includes(s)), [])
  }],
  ['a nit left open at maxFixRounds 1 does not block and stays open with bucket nit', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1) })
    return same({ blocked: result.blocked, open: result.review.open.map((f) => [key(f), f.bucket]) }, { blocked: [], open: [[key(N1), 'nit']] })
  }],
  ['a confirmed finding at 0.4 left open after fix:1 passes through in open and does not block', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([L1]), 'recheck:1': resolvedOf() })
    return same({ blocked: result.blocked, open: result.review.open.map((f) => [key(f), f.bucket, f.finalScore]) }, { blocked: [], open: [[key(L1), 'confirmed', 0.4]] })
  }],
  ['a nit left open after the confirmed findings resolve at maxFixRounds 2 runs no fix:2', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1), 'fix:2': stepOf(['src/d.js']) }, { ...ARGS, maxFixRounds: 2 })
    return !('fix:2' in prompts)
  }],
  ['recheck:1 asks about the nit as well as the confirmed finding', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1, N1) })
    return prompts['recheck:1'].includes(`FINDINGS:\n${key(F1)}\nDETAIL: ${F1.detail}\nFAILURE SCENARIO: ${F1.failure_scenario}\n\n${key(N1)}\nDETAIL:`)
  }],
  ['a confirmed finding and a nit left open count only the confirmed one in the held step-back sentence', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }) })
    return same({ held: result.held.map(key), line: result.planChanges.includes(heldLine(F1, 1, 2)), blocked: result.blocked }, { held: [key(F1)], line: true, blocked: [] })
  }],
  ['an open confirmed finding at exactly 0.6 is held, not a halt', async () => {
    const at = finding('src/a.js', 'At the bar', { finalScore: 0.6 })
    const { result } = await run({ 'workflow:review-mr': reviewOf([at]), 'recheck:1': resolvedOf() })
    return same({ held: result.held.map(key), blocked: result.blocked }, { held: [key(at)], blocked: [] })
  }],
  ['an open confirmed finding at 0.59 does not block and is not held', async () => {
    const below = finding('src/a.js', 'Below the bar', { finalScore: 0.59 })
    const { result } = await run({ 'workflow:review-mr': reviewOf([below]), 'recheck:1': resolvedOf() })
    return same({ blocked: result.blocked, held: result.held }, { blocked: [], held: [] })
  }],
  ['the held step-back count excludes open confirmed findings below 0.6', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1, L1]), 'recheck:1': resolvedOf() })
    return same({ held: result.held.map(key), line: result.planChanges.includes(heldLine(F1, 1, 2)), open: result.review.open.length }, { held: [key(F1)], line: true, open: 2 })
  }],
  ['the held step-back sentence counts the open findings at or above their bar out of every open finding', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1, F2, W1], { nits: [N1] }) })
    return same({ held: result.held.map(key), sentence: result.held[0].sentence }, { held: [key(F1), key(F2)], sentence: 'Fix rounds are exhausted at maxFixRounds 1 with 2 of 4 open findings confirmed at or above their bar, so step back and reconsider the approach rather than run another round.' })
  }],
  ['a not-reproduced unverified entry passes through with its reason and adds no blocked sentence', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { unverified: [unreproduced('src/e.js', 'Race on the export lock')] }) })
    return same({ unverified: result.review.unverified.map((f) => [key(f), f.reason]), blocked: result.blocked }, { unverified: [['src/e.js: Race on the export lock', 'not reproduced']], blocked: [] })
  }],
  ['cold:read lists the confirmed, nit and pre-existing keys and the no-repeat sentence', async () => {
    const pre = finding('src/f.js', 'Old export leaks a handle', { tag: 'pre-existing', finalTag: 'pre-existing' })
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1], preExisting: [pre] }), 'recheck:1': resolvedOf(F1, N1) })
    return prompts['cold:read'].includes(`ALREADY REPORTED BY THE PANEL:\n${key(F1)}\n${key(N1)}\n${key(pre)}\n\nA finding already in that list, by file and title, is not reported again.`)
  }],
  ['a refuted key is absent from the cold:read prompt', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([], { refuted: [{ title: 'Export skips paging', file: 'src/g.js', reason: 'The caller pages.' }] }) })
    return !prompts['cold:read'].includes('src/g.js: Export skips paging')
  }],
  ['nit-cap and no-citation drops and unverified entries are absent from the cold:read prompt', async () => {
    const dropped = [{ title: 'Spacing drifts', file: 'src/h.js', reason: 'nit cap' }, { title: 'Export may leak', file: 'src/i.js', reason: 'no citation' }]
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([], { dropped, unverified: [unreproduced('src/e.js', 'Race on the export lock')] }) })
    return same(['src/h.js: Spacing drifts', 'src/i.js: Export may leak', 'src/e.js: Race on the export lock'].filter((k) => prompts['cold:read'].includes(k)), [])
  }],
  ['cold:read schema requires the scored fields and not citation or verified', async () => {
    const { agents } = await run()
    return same(agents['cold:read'].schema.properties.findings.items.required, ['file', 'title', 'issue', 'fix', 'tag', 'impact', 'likelihood', 'confidence'])
  }],
  ['a cold finding lands in cold with score 0.68', async () => {
    const { result } = await run({ 'cold:read': coldOf(true) })
    return same(result.cold.map((f) => [f.title, f.score]), [['title 0', 0.68]])
  }],
  ['a cold finding at score 0.39 lands in cold', async () => {
    const { result } = await run({ 'cold:read': { findings: [{ ...coldOf(true).findings[0], impact: 0.4, likelihood: 0.4, confidence: 0.35 }] } })
    return same(result.cold.map((f) => [f.title, f.score]), [['title 0', 0.39]])
  }],
  ['nits, preExisting and dropped pass through to result.review', async () => {
    const pre = finding('src/f.js', 'Old export leaks a handle', { finalTag: 'pre-existing' })
    const dropped = [{ title: 'Spacing drifts', file: 'src/h.js', reason: 'nit cap' }]
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { nits: [N1], preExisting: [pre], dropped }) })
    return same({ nits: result.review.nits, preExisting: result.review.preExisting, dropped: result.review.dropped }, { nits: [N1], preExisting: [pre], dropped })
  }],
  ['implement:2 carries its own step and the plan sections as ranges, the other steps as headings, and not the plan', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: HEADED_PLAN })
    const p = prompts['implement:2']
    const present = ['STEPS:\n1. Add the exporter\n2. Wire the route (your step)\n3. Document it\n', `YOUR STEP:\n${pointerTo(HEADED_PLAN, '### 2. Wire the route', '2. Wire the route', '### 3. Document it', '3. Document it')}`, `OBJECTIVE:\n${sectionAt(HEADED_PLAN, 'Objective', 'Assumptions')}`, `ASSUMPTIONS:\n${sectionAt(HEADED_PLAN, 'Assumptions', 'Implementation Steps')}`, `VALIDATION STEPS:\n${sectionAt(HEADED_PLAN, 'Validation Steps', 'Risks')}`, `RISKS:\n${sectionAt(HEADED_PLAN, 'Risks', 'Related Topics')}`, 'CURRENT CONTEXT:\nnone', 'AFFECTED FILES:\nnone', 'PLAN CHANGES DURING EXECUTION:\nnone', ...noteRefs(HEADED_PLAN)]
    const absent = ['PLAN:', 'type: plan', 'Write src/a.js.', 'Edit docs/widgets.md.', '[[Widgets]]', 'Export widgets as CSV.']
    return same({ missing: present.filter((s) => !p.includes(s)), leaked: absent.filter((s) => p.includes(s)) }, { missing: [], leaked: [] })
  }],
  ['implement brief carries Current Context, Affected Files and Plan Changes when the plan has them', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: SECTIONED_PLAN })
    const p = prompts['implement:1']
    return same([`CURRENT CONTEXT:\n${sectionAt(SECTIONED_PLAN, 'Current Context', 'Affected Files')}`, `AFFECTED FILES:\n${sectionAt(SECTIONED_PLAN, 'Affected Files', 'Plan Changes During Execution')}`, `PLAN CHANGES DURING EXECUTION:\n${sectionAt(SECTIONED_PLAN, 'Plan Changes During Execution', 'Assumptions')}`, ...noteRefs(SECTIONED_PLAN)].filter((s) => !p.includes(s)), [])
  }],
  ['a section heading with two spaces after ## still reads its section', async () => {
    const { reads } = await run({}, { ...ARGS, plan: SPACED_HEADING_PLAN })
    return reads['implement:1'].includes('AFFECTED FILES:\n- src/a.js: exporter')
  }],
  ['a section heading with a tab after ## ends the section before it and reads its own', async () => {
    const { reads } = await run({}, { ...ARGS, plan: TAB_HEADING_PLAN })
    const p = reads['implement:1']
    return same({ risks: p.includes(`RISKS:\n${RISK}`), validation: p.split('VALIDATION STEPS:\n')[1].split('\n\nRISKS:')[0] }, { risks: true, validation: VALIDATION_LINES.join('\n') })
  }],
  ['a section heading with a no-break space after ## ends the section before it and reads its own', async () => {
    const { reads } = await run({}, { ...ARGS, plan: PLAN.replace('## Risks', '##\u00a0Risks') })
    const p = reads['implement:1']
    return same({ risks: p.includes(`RISKS:\n${RISK}`), validation: p.split('VALIDATION STEPS:\n')[1].split('\n\nRISKS:')[0] }, { risks: true, validation: VALIDATION_LINES.join('\n') })
  }],
  ['PREAMBLE_PLAN maps step 1 by its marker line, not the preamble', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: PREAMBLE_PLAN })
    return prompts['implement:1'].includes('STEPS:\n1. Add the exporter (your step)\n2. Wire the route\n')
  }],
  ['a numbered line in a fenced preamble does not take step 1\'s heading', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: FENCED_PREAMBLE_PLAN })
    return prompts['implement:1'].includes('STEPS:\n1. Add the exporter (your step)\n')
  }],
  ['a plain numbered preamble line does not take step 1\'s heading in a headed plan', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: LISTED_PREAMBLE_PLAN })
    return prompts['implement:1'].includes('STEPS:\n1. Add the exporter (your step)\n')
  }],
  ['a headed marker with no space after the number is the step heading, not a sub-step', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: TIGHT_HEADING_PLAN })
    return prompts['implement:2'].includes('STEPS:\n1. Add the exporter\n2.Wire the route (your step)\n')
  }],
  ['PROSE_PLAN maps its single step by its first line', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: PROSE_PLAN })
    return prompts['implement:1'].includes('STEPS:\nAdd the exporter in src/a.js and wire the route (your step)\n')
  }],
  ['fix:validation carries the objective, assumptions, plan changes, changed paths and failing steps, not the plan', async () => {
    const { prompts } = await run({ 'verify:validation': FAIL }, { ...ARGS, plan: SECTIONED_PLAN })
    const p = prompts['fix:validation']
    const present = [`OBJECTIVE:\n${sectionAt(SECTIONED_PLAN, 'Objective', 'Current Context')}`, `ASSUMPTIONS:\n${sectionAt(SECTIONED_PLAN, 'Assumptions', 'Implementation Steps')}`, `PLAN CHANGES DURING EXECUTION:\n${sectionAt(SECTIONED_PLAN, 'Plan Changes During Execution', 'Assumptions')}`, 'CHANGED PATHS:\nsrc/a.js\nsrc/b.js\nsrc/c.js\n', 'FAILING VALIDATION STEPS:\n1. Run the unit tests.\nEVIDENCE: unit tests: fail', ...noteRefs(SECTIONED_PLAN)]
    const absent = ['PLAN:', 'type: plan', THREE_STEPS[1], RISK, 'Export widgets as CSV.']
    return same({ missing: present.filter((s) => !p.includes(s)), leaked: absent.filter((s) => p.includes(s)) }, { missing: [], leaked: [] })
  }],
  ['fix:1 carries the objective, assumptions and changed paths, not the plan', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1) })
    const p = prompts['fix:1']
    const present = [`OBJECTIVE:\n${sectionAt(PLAN, 'Objective', 'Assumptions')}`, `ASSUMPTIONS:\n${sectionAt(PLAN, 'Assumptions', 'Implementation Steps')}`, 'CHANGED PATHS:\nsrc/a.js\nsrc/b.js\nsrc/c.js\n', `CONFIRMED FINDINGS:\n${key(F1)}`, ...noteRefs(PLAN)]
    const absent = ['PLAN:', 'type: plan', THREE_STEPS[1], RISK, 'Export widgets as CSV.']
    return same({ missing: present.filter((s) => !p.includes(s)), leaked: absent.filter((s) => p.includes(s)) }, { missing: [], leaked: [] })
  }],
  ['doc:pass carries the objective, affected files, related topics and changed paths, not the plan', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: SECTIONED_PLAN })
    const p = prompts['doc:pass']
    const present = [`OBJECTIVE:\n${sectionAt(SECTIONED_PLAN, 'Objective', 'Current Context')}`, `AFFECTED FILES:\n${sectionAt(SECTIONED_PLAN, 'Affected Files', 'Plan Changes During Execution')}`, `RELATED TOPICS:\n${sectionAt(SECTIONED_PLAN, 'Related Topics')}`, 'CHANGED PATHS:\nsrc/a.js\nsrc/b.js\nsrc/c.js\n', ...noteRefs(SECTIONED_PLAN)]
    const absent = ['PLAN:', 'type: plan', THREE_STEPS[1], ASSUMPTION, RISK, 'Export widgets as CSV.']
    return same({ missing: present.filter((s) => !p.includes(s)), leaked: absent.filter((s) => p.includes(s)) }, { missing: [], leaked: [] })
  }],
  ['no agent prompt carries the plan note whole', async () => {
    const { prompts } = await run(FULL_RUN)
    return same(labelsWhere(prompts, (p) => p.includes('type: plan') || p.includes('## Objective') || p.includes('PLAN:\n')), [])
  }],
  ['seatRun as the string yes throws', async () => {
    const { error } = await run({}, { ...ARGS, seatRun: 'yes' })
    return String(error && error.message).includes('seatRun must be a boolean')
  }],
  ['seatRun with inWorktree true throws', async () => {
    const { error } = await run({}, { ...SEAT_ARGS, inWorktree: true })
    return String(error && error.message).includes('cannot both be true')
  }],
  ['seatRun with no baselineFailing throws', async () => {
    const { error } = await run({}, { ...SEAT_ARGS, baselineFailing: undefined })
    return String(error && error.message).includes('seatRun requires baselineFailing')
  }],
  ['seatRun with no diffBase throws', async () => {
    const { error } = await run({}, { ...SEAT_ARGS, diffBase: undefined })
    return String(error && error.message).includes('seatRun requires diffBase')
  }],
  ['seatRun with a diffBase that is not a sha throws', async () => {
    const { error } = await run({}, { ...SEAT_ARGS, diffBase: 'HEAD; touch x' })
    return String(error && error.message).includes('seatRun requires diffBase')
  }],
  ['diffBase with no seatRun throws', async () => {
    const { error } = await run({}, { ...ARGS, diffBase: '0123abcd4567' })
    return String(error && error.message).includes('diffBase is only valid with seatRun')
  }],
  ['e2e as yes throws', async () => {
    const { error } = await run({}, { ...ARGS, e2e: 'yes' })
    return String(error && error.message).includes('e2e must be required or skip')
  }],
  ['a seat run runs no implementer and its validation prompt forbids a pre-existing end-to-end step', async () => {
    const { prompts } = await run({}, SEAT_ARGS)
    const p = prompts['verify:validation']
    return same({ labels: implementLabels(prompts), never: p.includes('An end-to-end STEP is never pre-existing'), seat: p.includes('needs the seat') }, { labels: [], never: true, seat: false })
  }],
  ['a seat run with an empty baselineFailing runs and shows no failing list', async () => {
    const { result, prompts } = await run({ 'prep:baseline': { ...DEFAULTS['prep:baseline'], verify: { command: 'npm test', exitCode: 1, failing: ['lint'] } } }, SEAT_ARGS)
    return same({ shown: prompts['verify:validation'].includes('No step is pre-existing.'), failing: result.baseline.verify.failing }, { shown: true, failing: [] })
  }],
  ['a seat run sends a pre-existing end-to-end step to fix:validation', async () => {
    const { prompts } = await run({ 'verify:validation': e2eValidationOf('pre-existing') }, SEAT_ARGS)
    return prompts['fix:validation'].includes(`FAILING VALIDATION STEPS:\n${E2E_STEP}\nEVIDENCE: widget page: pre-existing`)
  }],
  ['a seat run whose baselineFailing names a check still sends a pre-existing end-to-end step to fix:validation', async () => {
    const { prompts } = await run({ 'verify:validation': { results: [resultOf('pass'), { step: E2E_STEP, status: 'pre-existing', evidence: 'widget page: pre-existing', failingChecks: ['unit tests'] }] } }, { ...SEAT_ARGS, baselineFailing: ['unit tests'] })
    return (prompts['fix:validation'] || '').includes(`FAILING VALIDATION STEPS:\n${E2E_STEP}\nEVIDENCE: widget page: pre-existing`)
  }],
  ['a seat run with an empty baselineFailing turns an unmarked pre-existing step into fail and sends it to fix:validation', async () => {
    const { prompts } = await run({ 'verify:validation': { results: [resultOf('pre-existing'), { step: E2E_STEP, status: 'pass', evidence: 'widget page: pass' }] } }, SEAT_ARGS)
    return (prompts['fix:validation'] || '').includes('FAILING VALIDATION STEPS:\n1. Run the unit tests.\nEVIDENCE: unit tests: pre-existing')
  }],
  ['a seat run captures the diff from diffBase, not HEAD', async () => {
    const { prompts } = await run({}, SEAT_ARGS)
    const p = prompts['diff:red-team']
    return same({ base: p.includes('--base 0123abcd4567 '), head: p.includes('--base HEAD') }, { base: true, head: false })
  }],
  ['a seat run with an empty capture returns no review, no doc pass and no remember pass', async () => {
    const { result } = await run({ 'diff:red-team': diffOf('e3b0c44298fc', true, []) }, SEAT_ARGS)
    return same({ blocked: result.blocked, review: result.review, docPass: result.docPass, remember: result.remember.ran }, { blocked: [], review: null, docPass: null, remember: false })
  }],
  ['a seat run whose capture holds only priorChangedPaths runs the panel', async () => {
    const { result, calls } = await run({}, { ...SEAT_ARGS, priorChangedPaths: ['src/a.js'] })
    return same({ blocked: result.blocked, child: calls.length }, { blocked: [], child: 1 })
  }],
  ['a seat run with a validation fix runs the panel and the cold read but no doc pass or remember pass', async () => {
    const { result, prompts, calls } = await run({ 'verify:validation': FAIL }, SEAT_ARGS)
    return same({ blocked: result.blocked, child: calls.length, ran: ['cold:read', 'doc:pass', 'remember:pass'].filter((k) => k in prompts) }, { blocked: [], child: 1, ran: ['cold:read'] })
  }],
  ['a seat run blocks on a captured path that no fix wrote and skips the panel', async () => {
    const { result, calls } = await run({ 'verify:validation': FAIL, 'diff:red-team': diffOf('aaaaaaaaaaaa', false, ['src/a.js', 'test-results/x.png']) }, SEAT_ARGS)
    return same({ blocked: result.blocked, child: calls.length }, { blocked: [SEAT_STRAY], child: 0 })
  }],
  ['a seat run ignores a captured path under .claude/worktrees/', async () => {
    const { result, calls } = await run({ 'verify:validation': FAIL, 'diff:red-team': diffOf('aaaaaaaaaaaa', false, ['src/a.js', '.claude/worktrees/feat/x/']) }, SEAT_ARGS)
    return same({ blocked: result.blocked, child: calls.length }, { blocked: [], child: 1 })
  }],
  ['a worktree run defers a marked step the verifier passed', async () => {
    const { result } = await run({ 'verify:validation': e2eValidationOf('pass') }, { ...ARGS, plan: E2E_PLAN, inWorktree: true })
    const r = result.validation.results[1]
    return same({ status: r.status, evidence: r.evidence, deferred: result.validation.deferred }, { status: 'deferred', evidence: 'needs the seat', deferred: ['2. [e2e] Load the widget page'] })
  }],
  ['a worktree run reads the marker on step 1 heading under an intro line', async () => {
    const { result } = await run({ 'verify:validation': introValidationOf('pass') }, { ...ARGS, plan: INTRO_PLAN, inWorktree: true })
    return same(result.validation.results.map((r) => [r.status, r.evidence]), [['deferred', 'needs the seat'], ['pass', 'unit tests: pass']])
  }],
  ['e2e skip reports a marked step as manual and names it in the prompt', async () => {
    const { result, prompts } = await run({ 'verify:validation': e2eValidationOf('pass') }, { ...ARGS, plan: E2E_PLAN, e2e: 'skip' })
    return same({ status: result.validation.results[1].status, manual: result.validation.manualChecks, named: prompts['verify:validation'].includes('End-to-end STEPs: 2') }, { status: 'manual', manual: ['2. [e2e] Load the widget page: e2e: skip'], named: true })
  }],
  ['e2e required with no marked step blocks before the baseline', async () => {
    const { result, prompts } = await run({}, { ...ARGS, e2e: 'required' })
    return same({ blocked: result.blocked, ran: Object.keys(prompts).filter((k) => k === 'plan:index' || k === 'prep:baseline' || k.startsWith('implement:')) }, { blocked: [E2E_REQUIRED], ran: ['plan:index'] })
  }],
  ['e2e required with a marked step runs the baseline and does not block', async () => {
    const { result, prompts } = await run({}, { ...ARGS, plan: E2E_PLAN, e2e: 'required' })
    return same({ blocked: result.blocked, ran: 'prep:baseline' in prompts }, { blocked: [], ran: true })
  }],
  ['a seat run keeps an unmarked pre-existing step on a check baselineFailing names pre-existing and runs no validation fix', async () => {
    const { result, prompts } = await run({ 'verify:validation': { results: [{ ...resultOf('pre-existing'), failingChecks: ['unit tests'] }, { step: E2E_STEP, status: 'pass', evidence: 'widget page: pass' }] } }, { ...SEAT_ARGS, baselineFailing: ['unit tests'] })
    return same({ fix: 'fix:validation' in prompts, preExisting: result.validation.preExisting }, { fix: false, preExisting: ['1. Run the unit tests: unit tests: pre-existing'] })
  }],
  ['a worktree run keeps the verifier status of a step that names [e2e] mid-heading', async () => {
    const { result } = await run({ 'verify:validation': PASS }, { ...ARGS, plan: plan(THREE_STEPS, ['1. Run the unit tests.', '2. Check that the guide documents the [e2e] marker.']), inWorktree: true })
    return same(result.validation.results.map((r) => r.status), ['pass', 'pass'])
  }],
  ['a seat run under e2e skip does not tell the verifier to run the end-to-end steps', async () => {
    const { prompts } = await run({}, { ...SEAT_ARGS, e2e: 'skip' })
    return same({ included: prompts['verify:validation'].includes('the end-to-end STEPs included'), apart: prompts['verify:validation'].includes('apart from the end-to-end STEPs named above') }, { included: false, apart: true })
  }],
  ['a seat run over unit, e2e and unit steps calls one verifier per group in written order', async () => {
    const { seq } = await run({ 'verify:validation': SPLIT_PASS }, SPLIT_ARGS)
    return same(verifyLabels(seq), ['verify:validation', 'verify:validation:e2e:2', 'verify:validation:3'])
  }],
  ['a later verifier group carries the evidence of step 1', async () => {
    const { prompts } = await run({ 'verify:validation': SPLIT_PASS }, SPLIT_ARGS)
    return same(['verify:validation:e2e:2', 'verify:validation:3'].filter((k) => prompts[k].includes(`EARLIER STEP RESULTS`) && prompts[k].includes(`1. Run the unit tests: pass: ${HOME_1}`)), ['verify:validation:e2e:2', 'verify:validation:3'])
  }],
  ['the first verifier group carries no earlier step results', async () => {
    const { prompts } = await run({ 'verify:validation': SPLIT_PASS }, SPLIT_ARGS)
    return !prompts['verify:validation'].includes('EARLIER STEP RESULTS')
  }],
  ['each verifier group names only its own STEPs and their count', async () => {
    const { prompts } = await run({ 'verify:validation': SPLIT_PASS }, SPLIT_ARGS)
    return same(['verify:validation', 'verify:validation:e2e:2', 'verify:validation:3'].map((k) => [stepsIn(prompts[k]), prompts[k].includes('Return exactly 1 results')]), [[[1], true], [[2], true], [[3], true]])
  }],
  ['a seat run with two e2e steps calls one verifier per e2e step and one per run of other steps', async () => {
    const lines = ['1. Run the unit tests.', '2. [e2e] Load the widget page.', '3. [e2e] Load the list page.', '4. Run the lint check.']
    const v = { results: lines.map((step) => ({ step, status: 'pass', evidence: 'ok' })) }
    const { seq } = await run({ 'verify:validation': v }, { ...SPLIT_ARGS, plan: plan(THREE_STEPS, lines) })
    return same(verifyLabels(seq), ['verify:validation', 'verify:validation:e2e:2', 'verify:validation:e2e:3', 'verify:validation:4'])
  }],
  ['split verifier results land in step order', async () => {
    const { result } = await run({ 'verify:validation': SPLIT_PASS }, SPLIT_ARGS)
    return same(result.validation.results.map((r) => r.step), SPLIT_LINES)
  }],
  ['a null verifier group ends the run as a dead verifier under its own label and runs no later group', async () => {
    const { result, seq } = await run({ 'verify:validation': SPLIT_PASS, 'verify:validation:e2e:2': null }, SPLIT_ARGS)
    return same({ blocked: result.blocked, incomplete: result.incomplete, labels: verifyLabels(seq) }, { blocked: ['The verifier verify:validation:e2e:2 returned nothing.'], incomplete: ['verify:validation:e2e:2'], labels: ['verify:validation', 'verify:validation:e2e:2'] })
  }],
  ['a verifier group that returns too few results halts before the panel and runs no later group', async () => {
    const { result, calls, seq } = await run({ 'verify:validation': SPLIT_PASS, 'verify:validation:e2e:2': { results: [] } }, SPLIT_ARGS)
    return same({ blocked: result.blocked, child: calls.length, labels: verifyLabels(seq) }, { blocked: ['Validation returned 1 results for 3 steps.'], child: 0, labels: ['verify:validation', 'verify:validation:e2e:2'] })
  }],
  ['a group miscount that still totals the step count halts before the panel and runs no later group', async () => {
    const two = { results: SPLIT_PASS.results.slice(1) }
    const { result, calls, seq } = await run({ 'verify:validation': SPLIT_PASS, 'verify:validation:e2e:2': two }, SPLIT_ARGS)
    return same({ blocked: result.blocked, child: calls.length, labels: verifyLabels(seq) }, { blocked: ['A validation verifier returned a result count other than its step count.'], child: 0, labels: ['verify:validation', 'verify:validation:e2e:2'] })
  }],
  ['a stop in a later verifier group halts the run with no later group called', async () => {
    const why = 'The plan note changed mid-run: sha256 x, expected y.'
    const { result, seq } = await run({ 'verify:validation': SPLIT_PASS, 'verify:validation:e2e:2': { results: [{ step: SPLIT_LINES[1], status: 'fail', evidence: why }] } }, SPLIT_ARGS)
    return same({ blocked: result.blocked, labels: verifyLabels(seq) }, { blocked: [`The verifier verify:validation ran no Validation Step: ${why}`], labels: ['verify:validation', 'verify:validation:e2e:2'] })
  }],
  ['a worktree run with e2e steps keeps one verifier', async () => {
    const { seq } = await run({ 'verify:validation': SPLIT_PASS }, { ...ARGS, plan: SPLIT_ARGS.plan, inWorktree: true })
    return same(verifyLabels(seq), ['verify:validation'])
  }],
  ['the group after the e2e group carries the e2e step evidence', async () => {
    const made = 'page loaded, made /scratch/home-2 and pid 4242'
    const v = { results: SPLIT_PASS.results.map((r, i) => (i === 1 ? { ...r, evidence: made } : r)) }
    const { prompts } = await run({ 'verify:validation': v }, SPLIT_ARGS)
    return prompts['verify:validation:3'].includes(made)
  }],
  ['split verifier prompts tell each verifier to name what it creates, and an e2e skip prompt does not', async () => {
    const rule = 'name in each evidence every path, temp dir and process'
    const split = (await run({ 'verify:validation': SPLIT_PASS }, SPLIT_ARGS)).prompts
    const skip = (await run({ 'verify:validation': SPLIT_PASS }, { ...ARGS, plan: SPLIT_ARGS.plan, e2e: 'skip' })).prompts
    return same([split['verify:validation'].includes(rule), skip['verify:validation'].includes(rule)], [true, false])
  }],
  ['a stop in the first verifier group halts the run with no e2e group called', async () => {
    const why = 'The plan note changed mid-run: sha256 x, expected y.'
    const { result, seq } = await run({ 'verify:validation': { results: SPLIT_LINES.map((step) => ({ step, status: 'fail', evidence: why })) } }, SPLIT_ARGS)
    return same({ blocked: result.blocked, e2e: verifyLabels(seq).filter((k) => k.includes(':e2e:')) }, { blocked: [`The verifier verify:validation ran no Validation Step: ${why}`], e2e: [] })
  }],
  ['split verify labels run as verifiers in their base label phase', async () => {
    const { agents } = await run({ 'verify:validation': { ...SPLIT_PASS, results: SPLIT_PASS.results.map((r, i) => (i === 1 ? { ...r, status: 'fail' } : r)) } }, SPLIT_ARGS)
    const labels = Object.keys(agents).filter((k) => k.startsWith('verify:') && k !== baseOf(k))
    return same({ labels, wrong: labels.filter((k) => agents[k].agentType !== typeOf(k) || agents[k].phase !== phaseOf(k)) }, { labels: ['verify:validation:e2e:2', 'verify:validation:3', 'verify:revalidation:e2e:2', 'verify:revalidation:3'], wrong: [] })
  }],
  ['an e2e skip run keeps one verifier and no earlier results block', async () => {
    const { prompts, seq } = await run({ 'verify:validation': SPLIT_PASS }, { ...ARGS, plan: SPLIT_ARGS.plan, e2e: 'skip' })
    return same({ labels: verifyLabels(seq), earlier: prompts['verify:validation'].includes('EARLIER STEP RESULTS'), steps: stepsIn(prompts['verify:validation']) }, { labels: ['verify:validation'], earlier: false, steps: [1, 2, 3] })
  }],
  ['a capture whose hash12 is not 12 hex characters reads as a dead capture', async () => {
    const { result } = await run({ 'diff:final': diffOf('not-a-hash') })
    return same({ blocked: result.blocked, final: result.diffHashes.final }, { blocked: ['The verifier diff:final returned nothing.'], final: null })
  }],
  ['a run without planPath throws', async () => {
    const { error } = await run({}, { ...ARGS, planPath: undefined })
    return String(error && error.message).includes('execute-runner requires args')
  }],
  ['a planPath outside vaultRoot throws', async () => {
    const { error } = await run({}, { ...ARGS, planPath: '/elsewhere/plan - widget-export.md' })
    return String(error && error.message).includes('planPath must be a .md note under vaultRoot')
  }],
  ['a planPath with a single quote in its vault-relative part throws', async () => {
    const { error } = await run({}, { ...ARGS, planPath: "/vault/AI/Projects/demo/plan - widget's export.md" })
    return String(error && error.message).includes('planPath must be a .md note under vaultRoot')
  }],
  ['a planPath with a .. segment throws', async () => {
    const { error } = await run({}, { ...ARGS, planPath: '/vault/AI/Projects/../plan - widget-export.md' })
    return String(error && error.message).includes('planPath must be a .md note under vaultRoot')
  }],
  ['a planPath with a newline throws', async () => {
    const { error } = await run({}, { ...ARGS, planPath: '/vault/AI/Projects/demo/plan\n - widget-export.md' })
    return String(error && error.message).includes('planPath must be a .md note under vaultRoot')
  }],
  ['a planPath that is not a .md note throws', async () => {
    const { error } = await run({}, { ...ARGS, planPath: '/vault/AI/Projects/demo/plan - widget-export.txt' })
    return String(error && error.message).includes('planPath must be a .md note under vaultRoot')
  }],
  ['plan:index runs the vault-fs index command on the vault-relative path', async () => {
    const { prompts } = await run()
    return prompts['plan:index'].includes("bash /plugin/scripts/vault-fs.sh index 'Projects/demo/plan - widget-export.md'")
  }],
  ['a vaultRoot with a trailing slash still indexes the vault-relative path', async () => {
    const { prompts } = await run({}, { ...ARGS, vaultRoot: '/vault/AI/' })
    return prompts['plan:index'].includes("bash /plugin/scripts/vault-fs.sh index 'Projects/demo/plan - widget-export.md'")
  }],
  ['a dead plan:index blocks before prep:baseline and lands in incomplete', async () => {
    const { result, prompts } = await run({ 'plan:index': null })
    return same({ blocked: result.blocked, incomplete: result.incomplete, keys: Object.keys(result), baseline: 'prep:baseline' in prompts }, { blocked: ['The verifier plan:index returned nothing.'], incomplete: ['plan:index'], keys: RETURN_KEYS, baseline: false })
  }],
  ['a plan:index error blocks before prep:baseline', async () => {
    const { result, prompts } = await run({ 'plan:index': { error: 'refused: unknown command: index', sha256: '', sections: [], implementationSteps: [], validationSteps: [] } })
    return same({ blocked: result.blocked, baseline: 'prep:baseline' in prompts }, { blocked: ['The plan index failed: refused: unknown command: index.'], baseline: false })
  }],
  ['section heading lines that do not rise block as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, sections: ix.sections.map((x, i) => (i === 1 ? { ...x, line: ix.sections[0].line } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['an Implementation Step line outside its section blocks as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, implementationSteps: ix.implementationSteps.map((x, i) => (i === 0 ? { ...x, line: 1 } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['Validation Step lines out of order block as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, validationSteps: [...ix.validationSteps].reverse() } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['an index sha256 that is not 64 hex characters blocks as inconsistent', async () => {
    const { result } = await run({ 'plan:index': { ...indexOf(PLAN), sha256: 'abc123' } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['an Implementation Step line past the next section heading blocks as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const next = ix.sections.find((x) => x.name === 'Validation Steps').line
    const { result } = await run({ 'plan:index': { ...ix, implementationSteps: ix.implementationSteps.map((x, i) => (i === 2 ? { ...x, line: next + 1 } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['a Validation Step line past the next section heading blocks as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const next = ix.sections.find((x) => x.name === 'Risks').line
    const { result } = await run({ 'plan:index': { ...ix, validationSteps: ix.validationSteps.map((x, i) => (i === 1 ? { ...x, line: next + 1 } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['Implementation Step lines out of order block as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, implementationSteps: [...ix.implementationSteps].reverse() } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['a section line that is not an integer blocks as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, sections: ix.sections.map((x, i) => (i === 0 ? { ...x, line: x.line - 0.5 } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['a section line of 0 blocks as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, sections: ix.sections.map((x, i) => (i === 0 ? { ...x, line: 0 } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['Implementation Steps with no Implementation Steps section block as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, sections: ix.sections.filter((x) => x.name !== 'Implementation Steps') } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['a relayed e2e flag that does not match its step heading blocks as inconsistent', async () => {
    const ix = indexOf(E2E_PLAN)
    const { result } = await run({ 'plan:index': { ...ix, validationSteps: ix.validationSteps.map((x, i) => (i === 0 ? { ...x, e2e: true } : x)) } }, { ...ARGS, plan: E2E_PLAN, inWorktree: true })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['a relayed e2e false on a step whose heading carries [e2e] blocks as inconsistent', async () => {
    const ix = indexOf(E2E_PLAN)
    const { result } = await run({ 'plan:index': { ...ix, validationSteps: ix.validationSteps.map((x, i) => (i === 1 ? { ...x, e2e: false } : x)) } }, { ...ARGS, plan: E2E_PLAN, inWorktree: true })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['an Implementation Step line on the next section heading line blocks as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const next = ix.sections.find((x) => x.name === 'Validation Steps').line
    const { result } = await run({ 'plan:index': { ...ix, implementationSteps: ix.implementationSteps.map((x, i) => (i === 2 ? { ...x, line: next } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['an Implementation Step line on its own section heading line blocks as inconsistent', async () => {
    const ix = indexOf(PLAN)
    const own = ix.sections.find((x) => x.name === 'Implementation Steps').line
    const { result } = await run({ 'plan:index': { ...ix, implementationSteps: ix.implementationSteps.map((x, i) => (i === 0 ? { ...x, line: own } : x)) } })
    return same(result.blocked.map((b) => b.startsWith(INCONSISTENT)), [true])
  }],
  ['every plan block travels as a range, Objective included', async () => {
    const { prompts, calls } = await run(FULL_RUN)
    return same({ objective: prompts['implement:1'].includes(`OBJECTIVE:\n${sectionAt(PLAN, 'Objective', 'Assumptions')}`), leaked: labelsWhere({ ...prompts, contextBlock: calls[0].args.contextBlock }, (p) => p.includes('Export widgets as CSV.')) }, { objective: true, leaked: [] })
  }],
  ['step 1 starts at its section heading, so its preamble stays with it', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: PREAMBLE_PLAN })
    return prompts['implement:1'].includes(`YOUR STEP:\n${pointerTo(PREAMBLE_PLAN, '## Implementation Steps', 'Implementation Steps', '### 2. Wire the route', '2. Wire the route')}`)
  }],
  ['each step ends at the line before the next step', async () => {
    const { prompts } = await run()
    return prompts['implement:2'].includes(`YOUR STEP:\n${pointerTo(PLAN, THREE_STEPS[1], THREE_STEPS[1], THREE_STEPS[2], THREE_STEPS[2])}`)
  }],
  ['a section ends at the next heading the runner does not read', async () => {
    const rollback = PLAN.replace('## Related Topics', '## Rollback Notes\n\n- Revert src/b.js.\n\n## Related Topics')
    const { prompts } = await run({}, { ...ARGS, plan: rollback })
    return prompts['implement:1'].includes(`RISKS:\n${sectionAt(rollback, 'Risks', 'Rollback Notes')}`)
  }],
  ['the last section runs to the end of the note', async () => {
    const { prompts } = await run()
    return prompts['doc:pass'].includes(`RELATED TOPICS:\n${sectionAt(PLAN, 'Related Topics')}`)
  }],
  ['every plan-reading prompt carries the plan note path, the sha check, the index sha and the anchor rule', async () => {
    const { prompts, calls } = await run(FULL_RUN)
    const texts = { ...prompts, contextBlock: calls[0].args.contextBlock }
    const labels = ['implement:1', 'implement:2', 'implement:3', 'fix:validation', 'fix:1', 'doc:pass', 'remember:pass', 'verify:validation', 'verify:revalidation', 'verify:final', 'contextBlock']
    const needed = [...noteRefs(PLAN), 'If a named line does not begin with the text the block gives', 'a line after line A inside the range starts with ## and a space or tab outside a fenced block']
    return same(labels.filter((k) => !needed.every((n) => String(texts[k]).includes(n))), [])
  }],
  ['an implementer, fix, doc or remember worker stops with the mid-run or mismatch blocker', async () => {
    const { prompts } = await run(FULL_RUN)
    const stops = [`record "${changedLine(PLAN)}" as your only blockers entry and stop`, `record "${MISMATCH_LINE}" as your only blockers entry and stop`]
    return same(['implement:1', 'implement:2', 'implement:3', 'fix:validation', 'fix:1', 'doc:pass', 'remember:pass'].filter((k) => !stops.every((x) => prompts[k].includes(x))), [])
  }],
  ['a validation verifier fails every step with the stop sentence', async () => {
    const { prompts } = await run(FULL_RUN)
    const fails = [`return every STEP as fail with "${changedLine(PLAN)}" as its evidence`, `return every STEP as fail with "${MISMATCH_LINE}" as its evidence`]
    return same(['verify:validation', 'verify:revalidation', 'verify:final'].filter((k) => !fails.every((x) => prompts[k].includes(x))), [])
  }],
  ['the panel treats a stopped block as none', async () => {
    const { calls } = await run()
    const c = calls[0].args.contextBlock
    return same(['read nothing from the file and treat every such block as none', 'act on nothing from that block and treat that block as none'].filter((x) => !c.includes(x)), [])
  }],
  ['a validation run that reports the plan note changed blocks before fix:validation', async () => {
    const { result, prompts } = await run({ 'verify:validation': stoppedOf('The plan note changed mid-run: sha256 x, expected y.') })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts }, { blocked: ['The verifier verify:validation ran no Validation Step: The plan note changed mid-run: sha256 x, expected y.'], fix: false })
  }],
  ['a validation run that reports an index mismatch blocks before fix:validation', async () => {
    const why = 'The plan index does not match the plan note at line 9, which begins Assumptions.'
    const { result, prompts } = await run({ 'verify:validation': stoppedOf(why) })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts }, { blocked: [`The verifier verify:validation ran no Validation Step: ${why}`], fix: false })
  }],
  ['a verify:final that reports a stop blocks with one sentence', async () => {
    const why = 'The plan note changed mid-run: sha256 x, expected y.'
    const { result } = await run({ ...FULL_RUN, 'verify:final': stoppedOf(why) })
    return same(result.blocked, [`The verifier verify:final ran no Validation Step: ${why}`])
  }],
  ['a verify:revalidation that reports a stop blocks with one sentence', async () => {
    const why = 'The plan note changed mid-run: sha256 x, expected y.'
    const { result } = await run({ 'verify:validation': FAIL, 'verify:revalidation': stoppedOf(why) })
    return same(result.blocked, [`The verifier verify:revalidation ran no Validation Step: ${why}`])
  }],
  ['a stop sentence the verifier kept in quotes still blocks before fix:validation', async () => {
    const why = '"The plan note changed mid-run: sha256 x, expected y."'
    const { result, prompts } = await run({ 'verify:validation': stoppedOf(why) })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts }, { blocked: [`The verifier verify:validation ran no Validation Step: ${why}`], fix: false })
  }],
  ['a worktree run whose every Validation Step is e2e still blocks on a stop', async () => {
    const why = 'The plan note changed mid-run: sha256 x, expected y.'
    const { result } = await run({ 'verify:validation': stoppedOf(why) }, { ...ARGS, plan: plan(THREE_STEPS, ['1. [e2e] Load the widget page.', '2. [e2e] Export one widget in the browser.']), inWorktree: true })
    return same(result.blocked, [`The verifier verify:validation ran no Validation Step: ${why}`])
  }],
  ['a validation run whose sha check failed blocks before fix:validation', async () => {
    const { result, prompts } = await run({ 'verify:validation': stoppedOf(SHA_FAILED_LINE) })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts }, { blocked: [`The verifier verify:validation ran no Validation Step: ${SHA_FAILED_LINE}`], fix: false })
  }],
  ['a verify:revalidation whose sha check failed blocks with one sentence', async () => {
    const { result } = await run({ 'verify:validation': FAIL, 'verify:revalidation': stoppedOf(SHA_FAILED_LINE) })
    return same(result.blocked, [`The verifier verify:revalidation ran no Validation Step: ${SHA_FAILED_LINE}`])
  }],
  ['a verify:final whose sha check failed blocks with one sentence', async () => {
    const { result } = await run({ ...FULL_RUN, 'verify:final': stoppedOf(SHA_FAILED_LINE) })
    return same(result.blocked, [`The verifier verify:final ran no Validation Step: ${SHA_FAILED_LINE}`])
  }],
  ['a worktree run whose every Validation Step is e2e still blocks on a failed sha check', async () => {
    const { result } = await run({ 'verify:validation': stoppedOf(SHA_FAILED_LINE) }, { ...ARGS, plan: plan(THREE_STEPS, ['1. [e2e] Load the widget page.', '2. [e2e] Export one widget in the browser.']), inWorktree: true })
    return same(result.blocked, [`The verifier verify:validation ran no Validation Step: ${SHA_FAILED_LINE}`])
  }],
  ['the panel names its plan blocks before it treats a stopped block as none', async () => {
    const { calls } = await run()
    const c = calls[0].args.contextBlock
    const none = c.indexOf('treat that block as none')
    return same({ objective: c.indexOf('OBJECTIVE:') < none, risks: c.indexOf('RISKS:') < none }, { objective: true, risks: true })
  }],
  ['a passing Validation Step whose evidence quotes a stop sentence does not block', async () => {
    const quoted = { results: [{ ...PASS.results[0], evidence: "grep -l 'The plan note changed mid-run' plugins/toolkit/workflows/execute-runner.js printed plugins/toolkit/workflows/execute-runner.js" }, PASS.results[1]] }
    const { result, prompts } = await run({ 'verify:validation': quoted })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts, redTeam: 'diff:red-team' in prompts }, { blocked: [], fix: false, redTeam: true })
  }],
  ['a passing Validation Step whose evidence opens with a stop sentence does not block', async () => {
    const quoted = { results: [{ ...PASS.results[0], evidence: '"The plan note changed mid-run" appears in plugins/toolkit/workflows/execute-runner.js' }, PASS.results[1]] }
    const { result } = await run({ 'verify:validation': quoted })
    return same(result.blocked, [])
  }],
  ['a failing Validation Step whose evidence quotes a stop sentence runs fix:validation', async () => {
    const quoted = { results: [{ ...FAIL.results[0], evidence: "grep -qF 'The plan note changed mid-run' plugins/toolkit/workflows/execute-runner.js exited 1" }, FAIL.results[1]] }
    const { result, prompts } = await run({ 'verify:validation': quoted })
    return same({ blocked: result.blocked, fix: 'fix:validation' in prompts }, { blocked: [], fix: true })
  }],
  ['fix:1 carries the Validation Steps range and the skip rule', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1, N1) })
    const p = prompts['fix:1']
    return same([`VALIDATION STEPS:\n${sectionAt(PLAN, 'Validation Steps', 'Risks')}`, 'unfixed when its fix would make a step under VALIDATION STEPS fail', 'return each one in skipped'].filter((x) => !p.includes(x)), [])
  }],
  ['fix:<round> runs with the FIX schema', async () => {
    const { agents } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1) })
    return agents['fix:1'].schema.properties.skipped.type === 'array'
  }],
  ['a nit the fix round skips for a Validation Step leaves open and lands in keptForSteps', async () => {
    const step = 'STEP 1: Run the unit tests'
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { nits: [N1] }), 'fix:1': stepOf(['src/a.js'], { skipped: [{ key: key(N1), step }] }) })
    return same({ open: result.review.open.map(key), kept: result.review.keptForSteps.map((f) => [key(f), f.round, f.step]), line: result.planChanges.includes(`Fix round 1 kept for a Validation Step: src/d.js: Name hides intent [nit, score 0.68, final 0.4] (${step})`) },
      { open: [], kept: [[key(N1), 1, step]], line: true })
  }],
  ['a finding the second fix round skips lands in keptForSteps with round 2', async () => {
    const step = 'STEP 1: Run the unit tests'
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1, L1]), 'recheck:1': resolvedOf(F1), 'fix:2': stepOf(['src/a.js'], { skipped: [{ key: key(L1), step }] }) }, { ...ARGS, maxFixRounds: 2 })
    return same(result.review.keptForSteps.map((f) => [key(f), f.round, f.step]), [[key(L1), 2, step]])
  }],
  ['a skipped confirmed finding below the threshold starts no recheck and no second round', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([L1]), 'fix:1': stepOf(['src/a.js'], { skipped: [{ key: key(L1), step: 'STEP 1: Run the unit tests' }] }) }, { ...ARGS, maxFixRounds: 2 })
    return same({ recheck: 'recheck:1' in prompts, fix2: 'fix:2' in prompts, kept: result.review.keptForSteps.map(key), blocked: result.blocked }, { recheck: false, fix2: false, kept: [key(L1)], blocked: [] })
  }],
  ['a skipped confirmed finding at or above the threshold stays open and is held', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'fix:1': stepOf(['src/a.js'], { skipped: [{ key: key(F1), step: 'STEP 1: Run the unit tests' }] }) })
    return same({ open: result.review.open.map(key), kept: result.review.keptForSteps, held: result.held.map(key), blocked: result.blocked }, { open: [key(F1)], kept: [], held: [key(F1)], blocked: [] })
  }],
  ['a skipped key that names no open finding changes nothing', async () => {
    const plain = await run({ 'workflow:review-mr': reviewOf([F1]) })
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'fix:1': stepOf(['src/a.js'], { skipped: [{ key: 'src/z.js: Not a finding', step: 'STEP 1: Run the unit tests' }] }) })
    return same({ open: result.review.open, kept: result.review.keptForSteps }, { open: plain.result.review.open, kept: [] })
  }],
  ['fix:1 reads the plan\'s Validation Steps and no step body', async () => {
    const { reads } = await run({ 'workflow:review-mr': reviewOf([F1], { nits: [N1] }), 'recheck:1': resolvedOf(F1, N1) })
    const r = reads['fix:1']
    return same({ validation: r.includes(`VALIDATION STEPS:\n${VALIDATION_LINES.join('\n')}`), leaked: [THREE_STEPS[1], RISK].filter((x) => r.includes(x)) }, { validation: true, leaked: [] })
  }],
  ['a step heading over 120 characters reaches STEPS cut at 120', async () => {
    const long = '1. ' + 'w'.repeat(200)
    const { prompts } = await run({}, { ...ARGS, plan: plan([long, '2. Wire the route.']) })
    const p = prompts['implement:1']
    return same({ cut: p.includes(`STEPS:\n${long.slice(0, 120)} (your step)\n`), whole: p.includes(long.slice(0, 121)) }, { cut: true, whole: false })
  }],
  ['the plan index marks only the [e2e] [shots] step with shots', async () => {
    return same(indexOf(SHOTS_PLAN).validationSteps.map((s) => s.shots), [false, true, false])
  }],
  ['the validation schema requires screenshots', async () => {
    const { agents } = await run()
    return agents['verify:validation'].schema.properties.results.items.required.includes('screenshots')
  }],
  ['the validation prompt names the Screenshot STEPs and forbids opening an image', async () => {
    const shots = (await run({ 'verify:validation': shotsValidationOf('pass', []) }, { ...ARGS, plan: SHOTS_PLAN })).prompts['verify:validation']
    const plain = (await run()).prompts['verify:validation']
    return same({ named: shots.includes('Screenshot STEPs: 2.'), forbids: shots.includes('Never open, Read or describe an image file'), plain: plain.includes('Screenshot STEPs:') }, { named: true, forbids: true, plain: false })
  }],
  ['a [shots] step returns its first five screenshots', async () => {
    const seven = ['1', '2', '3', '4', '5', '6', '7'].map((n) => `shots/${n}.png`)
    const { result } = await run({ 'verify:validation': shotsValidationOf('pass', seven) }, { ...ARGS, plan: SHOTS_PLAN })
    return same(result.validation.results[1].screenshots, seven.slice(0, 5))
  }],
  ['a [shots] step drops a screenshot path that holds a single quote, a newline or a carriage return', async () => {
    const { result } = await run({ 'verify:validation': shotsValidationOf('pass', ["shots/it's.png", 'shots/a\nb.png', 'shots/c\rd.png', 'shots/ok.png']) }, { ...ARGS, plan: SHOTS_PLAN })
    return same(result.validation.results[1].screenshots, ['shots/ok.png'])
  }],
  ['an unmarked [e2e] step returns no screenshots', async () => {
    const { result } = await run({ 'verify:validation': shotsValidationOf('pass', [], ['shots/a.png', 'shots/b.png']) }, { ...ARGS, plan: SHOTS_PLAN })
    return same(result.validation.results[2].screenshots, [])
  }],
  ['a manual [shots] step returns no screenshots', async () => {
    const { result } = await run({ 'verify:validation': shotsValidationOf('manual', ['shots/1.png']) }, { ...ARGS, plan: SHOTS_PLAN })
    return same(result.validation.results[1].screenshots, [])
  }],
  ['e2e skip returns no screenshots for a [shots] step', async () => {
    const { result } = await run({ 'verify:validation': shotsValidationOf('pass', ['shots/1.png']) }, { ...ARGS, plan: SHOTS_PLAN, e2e: 'skip' })
    return same(result.validation.results[1].screenshots, [])
  }],
  ['a result with no screenshots key reads as no screenshots', async () => {
    const { screenshots, ...bare } = shotsValidationOf('pass', ['shots/1.png']).results[1]
    const v = shotsValidationOf('pass', [])
    const { result } = await run({ 'verify:validation': { results: [v.results[0], bare, v.results[2]] } }, { ...ARGS, plan: SHOTS_PLAN })
    return same(result.validation.results[1].screenshots, [])
  }],
  ['an index with no shots key names no Screenshot STEPs and returns no screenshots', async () => {
    const ix = indexOf(SHOTS_PLAN)
    const { result, prompts } = await run({ 'plan:index': { ...ix, validationSteps: ix.validationSteps.map(({ shots, ...s }) => s) }, 'verify:validation': shotsValidationOf('pass', ['shots/1.png']) }, { ...ARGS, plan: SHOTS_PLAN })
    return same({ named: prompts['verify:validation'].includes('Screenshot STEPs:'), shots: result.validation.results[1].screenshots }, { named: false, shots: [] })
  }],
  ['a relayed shots flag that the heading does not carry fails the index check', async () => {
    const ix = indexOf(SHOTS_PLAN)
    const { result } = await run({ 'plan:index': { ...ix, validationSteps: ix.validationSteps.map((s, i) => (i === 2 ? { ...s, shots: true } : s)) } }, { ...ARGS, plan: SHOTS_PLAN })
    return same(result.blocked, [`${INCONSISTENT} a Validation Step shots flag does not match its heading.`])
  }],
  ['a stop result on a [shots] step returns no screenshots', async () => {
    const why = 'The plan note changed mid-run: sha256 x, expected y.'
    const v = shotsValidationOf('fail', ['shots/1.png'])
    const { result } = await run({ 'verify:validation': { results: v.results.map((r, i) => (i ? { ...r, status: 'fail', evidence: why } : r)) } }, { ...ARGS, plan: SHOTS_PLAN })
    return same(result.validation.results[1].screenshots, [])
  }],
  ['a replay makes no agent call for a recorded label', async () => {
    const { prompts } = await run({}, ARGS, replayFlow(recordedOf(UP_TO_PANEL)))
    return same(Object.keys(prompts).sort(), ['cold:read', 'diff:final', 'diff:post-doc', 'doc:pass', 'plan:index', 'remember:pass'])
  }],
  ['a replay of a full run past the panel makes no agent call but plan:index', async () => {
    const live = await run(FULL_RUN)
    const recorded = Object.fromEntries(Object.keys(live.prompts).filter((k) => k !== 'plan:index').map((k) => [k, [{ ...DEFAULTS, ...FULL_RUN }[k]]]))
    const { result, prompts } = await run({ 'workflow:review-mr': FULL_RUN['workflow:review-mr'] }, ARGS, replayFlow(recordedOf(recorded)))
    return same({ prompts: Object.keys(prompts), blocked: result.blocked, fix: 'fix:1' in recorded && 'recheck:1' in recorded && 'cold:read' in recorded && 'fix:validation' in recorded }, { prompts: ['plan:index'], blocked: [], fix: true })
  }],
  ['a replay calls agent() from the first label it holds no result for', async () => {
    const { prompts } = await run({}, ARGS, replayFlow(recordedOf({ 'prep:baseline': [DEFAULTS['prep:baseline']], 'implement:1': [DEFAULTS['implement:1']] })))
    return same(implementLabels(prompts), ['implement:2', 'implement:3'])
  }],
  ['plan:index runs live on a replay', async () => {
    const { prompts } = await run({}, ARGS, replayFlow(recordedOf(UP_TO_PANEL)))
    return same({ index: 'plan:index' in prompts, implement: implementLabels(prompts) }, { index: true, implement: [] })
  }],
  ['a replay whose step headings differ from the recorded index blocks before prep:baseline', async () => {
    const other = plan(['1. Add the importer in src/a.js.', ...THREE_STEPS.slice(1)])
    const { result, prompts } = await run({}, ARGS, replayFlow(recordedOf(UP_TO_PANEL, {}, other)))
    return same({ blocked: result.blocked, baseline: 'prep:baseline' in prompts }, { blocked: ["The plan's step headings differ from the recorded run's plan:index, so the run cannot continue from its journal."], baseline: false })
  }],
  ['a recorded result left unused blocks the run', async () => {
    const { result } = await run({}, ARGS, replayFlow(recordedOf({ 'implement:1': [DEFAULTS['implement:1']] })))
    return same(result.blocked, [UNUSED_LINE(1)])
  }],
  ['a replay passes the review-mr child its recorded results', async () => {
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { replayed: 1 }) }, ARGS, replayFlow(recordedOf(UP_TO_PANEL, CHILD_RECORDED)))
    return same(calls[0].args.replay, CHILD_RECORDED)
  }],
  ['a child that replays fewer results than were recorded blocks the run', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { replayed: 0 }) }, ARGS, replayFlow(recordedOf(UP_TO_PANEL, CHILD_RECORDED)))
    return result.blocked.includes(UNUSED_LINE(1))
  }],
  ['a run with no recorded results passes the child no replay arg', async () => {
    const { calls } = await run({}, ARGS, replayFlow(recordedOf({})))
    return !('replay' in calls[0].args)
  }],
  ['a replay runs on the recorded args with the launch scratchDir', async () => {
    const { prompts } = await run({}, ARGS, replayFlow(recordedOf(UP_TO_PANEL, {}, PLAN, { ...ARGS, planName: 'recorded-plan', scratchDir: '/old-scratch' })))
    return same({ plan: prompts['doc:pass'].includes('Plan name: recorded-plan.'), scratch: prompts['diff:final'].includes("--scratch '/scratch' "), old: prompts['diff:final'].includes('/old-scratch') }, { plan: true, scratch: true, old: false })
  }],
  ['several repos: edit:check runs before the baseline once per top-level root and never for a nested root', async () => {
    const { seq } = await run(MULTI_RUN, MULTI_ARGS)
    const labels = seq.map(([l]) => l)
    const files = seq.filter(([l]) => l === 'edit:check').map(([, p]) => p.split('create ')[1].split(' holding')[0])
    return same({ files, before: labels.lastIndexOf('edit:check') < labels.indexOf('prep:baseline') }, { files: [`${BACKEND}/toolkit-edit-check-widget-export.tmp`, `${PWA}/toolkit-edit-check-widget-export.tmp`], before: true })
  }],
  ['several repos: an edit check that wrote nothing blocks at edit:check and runs no baseline', async () => {
    const { result, prompts } = await run({ ...MULTI_RUN, 'edit:check': { written: false, refusal: 'Write denied.' } }, MULTI_ARGS)
    return same({ blocked: result.blocked, blockedAt: result.blockedAt, baseline: 'prep:baseline' in prompts },
      { blocked: [`Claude Code refused a worker's edit in ${BACKEND} from a session started in the projects root: Write denied. A permissions.allow rule does not pre-approve a protected-path write, so the plan is built by hand until the harness allows it.`], blockedAt: 'edit:check', baseline: false })
  }],
  ['several repos: an edit check whose file stayed blocks at edit:check and runs no baseline', async () => {
    const { result, prompts } = await run({ ...MULTI_RUN, 'edit:check': { written: true, removed: false, refusal: '' } }, MULTI_ARGS)
    return same({ blocked: result.blocked, blockedAt: result.blockedAt, baseline: 'prep:baseline' in prompts },
      { blocked: [`The edit check could not remove ${BACKEND}/toolkit-edit-check-widget-export.tmp, so remove it by hand before a rerun.`], blockedAt: 'edit:check', baseline: false })
  }],
  ['several repos: a dead edit check blocks at edit:check', async () => {
    const { result } = await run({ ...MULTI_RUN, 'edit:check': null }, MULTI_ARGS)
    return same({ blocked: result.blocked, blockedAt: result.blockedAt }, { blocked: ['The implementer edit:check returned nothing.'], blockedAt: 'edit:check' })
  }],
  ['a single-repo run runs no edit check and returns blockedAt null', async () => {
    const { result, prompts } = await run()
    return same({ check: 'edit:check' in prompts, blockedAt: result.blockedAt }, { check: false, blockedAt: null })
  }],
  ['several repos: every worker prompt carries the REPOS block, apart from the index, the edit checks and the captures', async () => {
    const { prompts } = await run(MULTI_FULL, MULTI_ARGS)
    return same(labelsWhere(prompts, (p) => !p.includes(REPOS_HEAD)), ['diff:final', 'diff:post-doc', 'diff:red-team', 'diff:verify:1', 'diff:verify:2', 'edit:check', 'plan:index'])
  }],
  ['a single-repo run carries no REPOS block', async () => {
    const { prompts } = await run(FULL_RUN)
    return labelsWhere(prompts, (p) => p.includes('REPOS (')).length === 0
  }],
  ['several repos: each Rules path and Hooks text sits under its repo, and an entry with neither gets no line', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    return prompts['implement:1'].includes(`${REPOS_HEAD}\n${BACKEND_LINES}Before a worker edits`)
  }],
  ['several repos: the review-mr repoState carries the REPOS block and review-mr gets the common root', async () => {
    const { calls } = await run(MULTI_RUN, MULTI_ARGS)
    const st = calls[0].args.repoState
    return same({ repos: st.includes(`${REPOS_HEAD}\n${BACKEND_LINES}`), rel: st.includes('A diff path is relative to /projects.'), root: calls[0].args.repoRoot }, { repos: true, rel: true, root: '/projects' })
  }],
  ['several repos: the cold read takes the REPOS repoState', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    return prompts['cold:read'].includes('The trees under REPOS are the POST-change state this diff produces.')
  }],
  ['several repos: the review context names the Rules lines in place of the files under repoRoot', async () => {
    const { calls } = await run(MULTI_RUN, MULTI_ARGS)
    const c = calls[0].args.contextBlock
    return same({ rules: c.includes('Apply the project rules in the files each Rules line under REPOS names'), single: c.includes('.claude/rules files under /projects') }, { rules: true, single: false })
  }],
  ['several repos: the git rule covers every repo under REPOS', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    return prompts['implement:1'].includes('Mutating git is allowed only inside a fresh fixture you create under /scratch. This holds in every repo under REPOS, each its own git repo.')
  }],
  ['several repos: workers return paths relative to the common root', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    return same({ step: prompts['implement:1'].includes('Return changedPaths as paths relative to /projects,'), doc: prompts['doc:pass'].includes('changedPaths as every path you changed, as paths relative to /projects,') }, { step: true, doc: true })
  }],
  ['several repos: the baseline reads each root and folds the results', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    const p = prompts['prep:baseline']
    return same({ each: p.includes('In each root under REPOS, run git branch --show-current'), cmd: p.includes(`verify with command as the cd '<root>' && <command> parts you found joined by " ; "`), branch: p.includes('branch as <name>=<branch> pairs') }, { each: true, cmd: true, branch: true })
  }],
  ['several repos in worktrees: the seat rule names each main checkout and the trees under REPOS', async () => {
    const { prompts } = await run(MULTI_RUN, { ...MULTI_ARGS, inWorktree: true })
    return prompts['verify:validation'].includes("This run sits in git worktrees, and the running local stack serves each repo's main checkout, not the trees under REPOS.")
  }],
  ['several repos: the capture prompt carries one --repo per root and asks for parts', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    const p = prompts['diff:red-team']
    return same({ repos: p.includes(`--root '/projects' --repo '${BACKEND}' --repo '${PWA}' --repo '${MODULE}'\n`), parts: p.includes('and parts as printed') }, { repos: true, parts: true })
  }],
  ['several repos: a capture with no parts reads as a dead capture', async () => {
    const { result } = await run({ ...MULTI_RUN, 'diff:final': diffOf('aaaaaaaaaaaa', false, ['shop-pwa/.claude/worktrees/widget-export/src/a.js']) }, MULTI_ARGS)
    return result.blocked.includes('The verifier diff:final returned nothing.')
  }],
  ['several repos: a capture with fewer parts than repos reads as a dead capture', async () => {
    const { result } = await run({ ...MULTI_RUN, 'diff:final': multiDiffOf('aaaaaaaaaaaa', undefined, REPOS.slice(0, 2)) }, MULTI_ARGS)
    return result.blocked.includes('The verifier diff:final returned nothing.')
  }],
  ['several repos: diffParts.postDoc names each repo with its part hash', async () => {
    const { result } = await run(MULTI_RUN, MULTI_ARGS)
    return same(result.diffParts.postDoc, [{ name: 'shop-backend', hash12: PART_HASHES[0], empty: false }, { name: 'shop-pwa', hash12: PART_HASHES[1], empty: false }, { name: 'module-x', hash12: PART_HASHES[2], empty: false }])
  }],
  ['a single-repo run returns diffParts entries of null', async () => {
    const { result } = await run()
    return same(result.diffParts, { redTeam: null, final: null, postDoc: null })
  }],
  ['several repos: docs under each root pick the docs-only panel after the root prefix strip', async () => {
    const { calls } = await onMultiPaths(['shop-backend/.claude/worktrees/widget-export/docs/x.md', 'shop-pwa/.claude/worktrees/widget-export/README.md'])
    return same(calls[0].args.registryReviewers, DOCS_ONLY)
  }],
  ["several repos: a path under one root's plugins/toolkit/workflows/ picks the full panel", async () => {
    const { calls } = await onMultiPaths(['shop-pwa/.claude/worktrees/widget-export/plugins/toolkit/workflows/x.js'])
    return same(calls[0].args.registryReviewers, FULL)
  }],
  ["several repos: one repo's High-risk paths bullet picks the full panel only for a path under that repo's root", async () => {
    const rules = `REVIEW.md of shop-backend:\n${rulesOf('app/')}`
    const run2 = (path) => run({ ...MULTI_RUN, 'diff:red-team': multiDiffOf('aaaaaaaaaaaa', [path]), 'implement:1': stepOf([]), 'implement:2': stepOf([]), 'implement:3': stepOf([]) }, { ...MULTI_ARGS, reviewRules: rules })
    const own = (await run2('shop-backend/.claude/worktrees/widget-export/app/x.js')).calls[0].args.registryReviewers
    const other = (await run2('shop-pwa/.claude/worktrees/widget-export/app/x.js')).calls[0].args.registryReviewers
    return same({ own, other }, { own: FULL, other: STANDING })
  }],
  ['a second High-risk paths section in the review rules also counts', async () => {
    const { calls } = await onPaths(['lib/y.js'], { ...ARGS, reviewRules: `${rulesOf('plugins/toolkit/skills/')}\n## High-risk paths\n- lib/` })
    return same(calls[0].args.registryReviewers, FULL)
  }],
  ['several repos: the doc pass prompt keeps each repo doc under its own root', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    return prompts['doc:pass'].includes("apply it to this slice across the roots under REPOS. A repo doc belongs to the repo it describes, so it lives under that repo's root")
  }],
  ['several repos: a doc pass path under no root blocks', async () => {
    const { result, prompts } = await run({ ...MULTI_RUN, 'doc:pass': docPassOf({ docsUpdated: ['docs/x.md'], changedPaths: ['docs/x.md'] }) }, MULTI_ARGS)
    return same({ blocked: result.blocked, remember: 'remember:pass' in prompts }, { blocked: ['The doc pass returned docs/x.md, which sits under no repo root.'], remember: false })
  }],
  ['several repos: the remember prompt routes a class (a) fact to its own repo root', async () => {
    const { prompts } = await run(MULTI_RUN, MULTI_ARGS)
    return prompts['remember:pass'].includes("In this run a class (a) fact is about one repo under REPOS and routes only to a docs/context/ doc under that repo's root, a fact about how two repos work together is class (b)")
  }],
  ['several repos: a remember proposal under no root blocks with remember.ran false', async () => {
    const rem = { proposals: [{ path: 'docs/context/context-x.md', action: 'created', scratch: '/scratch/remember-x.md', factsFrom: [] }], topicsUpdated: [], rememberLine: 'Remember: repo docs docs/context/context-x.md', blockers: [] }
    const { result } = await run({ ...MULTI_RUN, 'remember:pass': rem }, MULTI_ARGS)
    return same({ blocked: result.blocked, ran: result.remember.ran }, { blocked: ['The remember pass proposed docs/context/context-x.md, which sits under no repo root.'], ran: false })
  }],
  ['a nested-only run accepts a doc path with no prefix under the root equal to repoRoot', async () => {
    const nested = [{ name: 'shop', root: BACKEND }, { name: 'module-x', root: MODULE }]
    const d = (h) => multiDiffOf(h, ['src/a.js'], nested)
    const { result } = await run({ 'edit:check': { written: true, removed: true, refusal: '' }, 'diff:red-team': d('aaaaaaaaaaaa'), 'diff:final': d('aaaaaaaaaaaa'), 'diff:post-doc': d('cccccccccccc'), 'doc:pass': docPassOf({ docsUpdated: ['docs/x.md'], changedPaths: ['docs/x.md'] }) }, { ...ARGS, repoRoot: BACKEND, repos: nested })
    return same({ blocked: result.blocked, ran: result.remember.ran }, { blocked: [], ran: true })
  }],
  ['repos with one entry throws', async () => throwsOn({ ...MULTI_ARGS, repos: REPOS.slice(0, 1) }, 'repos must list at least two')],
  ['a repos root outside repoRoot throws', async () => throwsOn({ ...MULTI_ARGS, repos: [REPOS[0], { name: 'other', root: '/elsewhere/other' }] }, 'equal to repoRoot or under it')],
  ['a duplicate repos name throws', async () => throwsOn({ ...MULTI_ARGS, repos: [REPOS[0], { name: 'shop-backend', root: PWA }] }, 'names and roots must be unique')],
  ['a repos rules path with a line break throws', async () => throwsOn({ ...MULTI_ARGS, repos: [{ ...REPOS[0], rules: ['/projects/shop-backend/CLAUDE.md\nx'] }, REPOS[1]] }, 'entry rules must list')],
  ['a repos hooks string over 300 characters throws', async () => throwsOn({ ...MULTI_ARGS, repos: [{ ...REPOS[0], hooks: 'x'.repeat(301) }, REPOS[1]] }, 'entry hooks must be one line')],
  ['repos with seatRun and no diffBases throws', async () => throwsOn({ ...MULTI_ARGS, seatRun: true, baselineFailing: [] }, 'repos with seatRun requires diffBases')],
  ['repos with seatRun and a diffBases that misses a root throws', async () => throwsOn({ ...SEAT_MULTI_ARGS, diffBases: { [BACKEND]: SHA40_A, [PWA]: SHA40_A } }, 'repos with seatRun requires diffBases')],
  ['repos with seatRun and a diffBases sha that is not 40 characters throws', async () => throwsOn({ ...SEAT_MULTI_ARGS, diffBases: { ...SEAT_MULTI_ARGS.diffBases, [PWA]: '0123abcd4567' } }, 'repos with seatRun requires diffBases')],
  ['repos with seatRun and a diffBase throws', async () => throwsOn({ ...SEAT_MULTI_ARGS, diffBase: '0123abcd4567' }, 'diffBase cannot be set with repos and seatRun')],
  ['diffBases with no seatRun throws', async () => throwsOn({ ...MULTI_ARGS, diffBases: SEAT_MULTI_ARGS.diffBases }, 'diffBases is only valid with seatRun and repos')],
  ['diffBases with no repos throws', async () => throwsOn({ ...SEAT_ARGS, diffBases: SEAT_MULTI_ARGS.diffBases }, 'diffBases is only valid with seatRun and repos')],
  ['a several-repos seat run passes one --repo-base per root with --base HEAD', async () => {
    const { prompts } = await run(MULTI_RUN, SEAT_MULTI_ARGS)
    const p = prompts['diff:red-team']
    const flags = REPOS.map((r) => ` --repo '${r.root}' --repo-base '${r.root}=${SEAT_MULTI_ARGS.diffBases[r.root]}'`).join('')
    return same({ base: p.includes('--base HEAD --root \'/projects\''), flags: p.includes(`${flags}\n`) }, { base: true, flags: true })
  }],
  ['a several-repos seat run runs no implementer and says the stack serves the main checkouts and the installed copies', async () => {
    const { prompts } = await run(MULTI_RUN, SEAT_MULTI_ARGS)
    const p = prompts['verify:validation']
    return same({ labels: implementLabels(prompts), rule: p.includes("The running local stack serves the main checkouts under REPOS, and serves each module from its installed copy in the project's main checkout. No worker edits an installed copy, and a module fix goes to that module's root under REPOS. Run every STEP") }, { labels: [], rule: true })
  }],
  ['a single-repo seat run keeps its stack sentence and carries no sync text', async () => {
    const { prompts } = await run({}, SEAT_ARGS)
    const p = prompts['verify:validation']
    return same({ rule: p.includes('The running local stack serves /repo. Run every STEP'), sync: p.includes('sync commands') }, { rule: true, sync: false })
  }],
  ['the sync commands run before the STEPs in the validation prompt and again in the rerun', async () => {
    const { prompts } = await run({ ...MULTI_RUN, 'verify:validation': FAIL }, { ...SEAT_MULTI_ARGS, seatSync: SYNCS, priorChangedPaths: [PWA_FILE] })
    const rule = `Before the first STEP, run each of these sync commands in order, each as its own Bash call, and run them no other time:\n${SYNC_LINES}\nThey write the installed module files by design, so running them edits no file of the slice. If one exits non-zero, run no STEP and return every STEP as fail with the sync output as evidence. `
    return same(['verify:validation', 'verify:revalidation'].map((l) => prompts[l].includes(rule)), [true, true])
  }],
  ['only the first verifier group of a split seat run carries the sync commands', async () => {
    const { prompts } = await run({ ...MULTI_RUN, 'verify:validation': SPLIT_PASS }, { ...SEAT_MULTI_ARGS, plan: plan(THREE_STEPS, SPLIT_LINES), seatSync: SYNCS, priorChangedPaths: [PWA_FILE] })
    return same(['verify:validation', 'verify:validation:e2e:2', 'verify:validation:3'].map((k) => prompts[k].includes('sync commands')), [true, false, false])
  }],
  ['a panel fix round under a seatCommitRoots root halts with the commit sentence and runs no verify:final', async () => {
    const { result, prompts } = await run({ ...MULTI_RUN, 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1), 'diff:final': multiDiffOf('bbbbbbbbbbbb'), 'fix:1': stepOf([MODULE_FILE]) }, { ...SEAT_MULTI_ARGS, seatCommitRoots: [MODULE], priorChangedPaths: [PWA_FILE] })
    return same({ blocked: result.blocked, final: 'verify:final' in prompts }, { blocked: [`A fix round changed ${MODULE}, whose files reach the running local stack only after the seat run commits them, so the next seat run validates the fix.`], final: false })
  }],
  ['a panel fix round under a top-level main checkout root runs verify:final', async () => {
    const { result, prompts } = await run({ ...MULTI_RUN, 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1), 'diff:final': multiDiffOf('bbbbbbbbbbbb'), 'fix:1': stepOf([PWA_FILE]) }, { ...SEAT_MULTI_ARGS, seatCommitRoots: [MODULE], priorChangedPaths: [PWA_FILE] })
    return same({ blocked: result.blocked, final: 'verify:final' in prompts }, { blocked: [], final: true })
  }],
  ['a run with no seatSync carries no sync text', async () => {
    const { prompts } = await run(MULTI_RUN, { ...SEAT_MULTI_ARGS, priorChangedPaths: [PWA_FILE] })
    return !prompts['verify:validation'].includes('sync commands')
  }],
  ['seatSync with no seatRun throws', async () => throwsOn({ ...MULTI_ARGS, seatSync: SYNCS }, 'seatSync is only valid with seatRun')],
  ['a seatSync dir outside repoRoot throws', async () => throwsOn({ ...SEAT_MULTI_ARGS, seatSync: [{ dir: '/elsewhere/shop', command: 'make sync' }] }, 'seatSync must list')],
  ['a seatSync command over 500 characters throws', async () => throwsOn({ ...SEAT_MULTI_ARGS, seatSync: [{ dir: SYNCS[0].dir, command: 'x'.repeat(501) }] }, 'seatSync must list')],
  ['a seatSync command with a line break throws', async () => throwsOn({ ...SEAT_MULTI_ARGS, seatSync: [{ dir: SYNCS[0].dir, command: 'make sync\nmake more' }] }, 'seatSync must list')],
  ['a validation fix under a seatCommitRoots root halts with the commit sentence and runs no verify:revalidation', async () => {
    const { result, prompts } = await run({ ...MULTI_RUN, 'verify:validation': FAIL, 'fix:validation': stepOf([MODULE_FILE]) }, { ...SEAT_MULTI_ARGS, seatCommitRoots: [MODULE] })
    return same({ blocked: result.blocked, revalidation: 'verify:revalidation' in prompts, changed: result.changedPaths }, { blocked: [`The validation fix changed ${MODULE}, whose files reach the running local stack only after the seat run commits them, so the next seat run validates the fix.`], revalidation: false, changed: [MODULE_FILE] })
  }],
  ['a validation fix under a top-level main checkout root runs verify:revalidation', async () => {
    const { result, prompts } = await run({ ...MULTI_RUN, 'verify:validation': FAIL, 'fix:validation': stepOf([PWA_FILE]) }, { ...SEAT_MULTI_ARGS, seatCommitRoots: [MODULE] })
    return same({ blocked: result.blocked, revalidation: 'verify:revalidation' in prompts }, { blocked: [], revalidation: true })
  }],
  ['a seatCommitRoots entry that is not a repos root throws', async () => throwsOn({ ...SEAT_MULTI_ARGS, seatCommitRoots: [`${PWA}/vendor/acme/module-y`] }, 'seatCommitRoots must list repos roots')],
  ['seatCommitRoots with no seatRun throws', async () => throwsOn({ ...MULTI_ARGS, seatCommitRoots: [MODULE] }, 'seatCommitRoots is only valid with seatRun and repos')],
  ['seatCommitRoots with no repos throws', async () => throwsOn({ ...SEAT_ARGS, seatCommitRoots: [MODULE] }, 'seatCommitRoots is only valid with seatRun and repos')],
  ['fixBudget as the string "1" throws', async () => throwsOn({ ...ARGS, fixBudget: '1' }, 'fixBudget must be a non-negative integer')],
  ['fixBudget 0 with a failing step starts no fix:validation and blocks with the budget sentence', async () => {
    const { result, prompts } = await run({ 'verify:validation': FAIL }, { ...ARGS, fixBudget: 0 })
    return same({ fix: 'fix:validation' in prompts, blocked: result.blocked, fixRounds: result.fixRounds }, { fix: false, blocked: [BUDGET_SPENT('1. Run the unit tests')], fixRounds: 0 })
  }],
  ['fixBudget 0 with a confirmed finding starts no fix:1, pushes no step-back sentence and leaves the finding open', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1]) }, { ...ARGS, fixBudget: 0 })
    return same({ fix: 'fix:1' in prompts, blocked: result.blocked, line: result.planChanges.includes('Fix budget spent: 1 confirmed findings go to adjudication.'), open: result.review.open.map(key) },
      { fix: false, blocked: [], line: true, open: [key(F1)] })
  }],
  ['fixBudget 1 with a failing step and a confirmed finding runs fix:validation and no fix:1', async () => {
    const { result, prompts } = await run({ 'verify:validation': FAIL, 'workflow:review-mr': reviewOf([F1]) }, { ...ARGS, fixBudget: 1 })
    return same({ validation: 'fix:validation' in prompts, panel: 'fix:1' in prompts, fixRounds: result.fixRounds }, { validation: true, panel: false, fixRounds: 1 })
  }],
  ['fixBudget 1 with a finding still open after recheck:1 starts no fix:2 and sends it to adjudication', async () => {
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'diff:final': diffOf('bbbbbbbbbbbb') }, { ...ARGS, fixBudget: 1, maxFixRounds: 3 })
    return same({ second: 'fix:2' in prompts, fixRounds: result.fixRounds, line: result.planChanges.includes('Fix budget spent: 1 confirmed findings go to adjudication.') }, { second: false, fixRounds: 1, line: true })
  }],
  ['fixBudget 1 with a finding still open after recheck:1 keeps the adjudication line and nothing is held', async () => {
    const { result } = await run({ 'workflow:review-mr': reviewOf([F1]), 'diff:final': diffOf('bbbbbbbbbbbb') }, { ...ARGS, fixBudget: 1, maxFixRounds: 3 })
    return same({ held: result.held, blocked: result.blocked, line: result.planChanges.includes('Fix budget spent: 1 confirmed findings go to adjudication.') }, { held: [], blocked: [], line: true })
  }],
  ['no fixBudget keeps the validation round and the panel round', async () => {
    const { result, prompts } = await run(FULL_RUN)
    return same({ validation: 'fix:validation' in prompts, panel: 'fix:1' in prompts, fixRounds: result.fixRounds }, { validation: true, panel: true, fixRounds: 2 })
  }],
  ['fixRounds counts a live round and not a replayed one, which costs no budget', async () => {
    const recorded = { ...UP_TO_PANEL, 'verify:validation': [FAIL], 'fix:validation': [DEFAULTS['fix:validation']], 'verify:revalidation': [PASS] }
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1) }, { ...ARGS, fixBudget: 1 }, replayFlow(recordedOf(recorded)))
    return same({ validation: 'fix:validation' in prompts, panel: 'fix:1' in prompts, fixRounds: result.fixRounds }, { validation: false, panel: true, fixRounds: 1 })
  }],
  ['a launch fixBudget replaces the recorded one on a continuation', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1]), 'recheck:1': resolvedOf(F1) }, { ...ARGS, fixBudget: 1 }, replayFlow(recordedOf(UP_TO_PANEL, {}, PLAN, { ...ARGS, fixBudget: 0 })))
    return 'fix:1' in prompts
  }],
  ['a continuation launched with no fixBudget keeps the recorded one', async () => {
    const { prompts } = await run({ 'workflow:review-mr': reviewOf([F1]) }, ARGS, replayFlow(recordedOf(UP_TO_PANEL, {}, PLAN, { ...ARGS, fixBudget: 0 })))
    return !('fix:1' in prompts)
  }],
  ['a seat run with fixBudget 0 and a failing deferred step starts no fix:validation', async () => {
    const { result, prompts } = await run({ 'verify:validation': e2eValidationOf('fail') }, { ...SEAT_ARGS, fixBudget: 0 })
    return same({ fix: 'fix:validation' in prompts, blocked: result.blocked }, { fix: false, blocked: [BUDGET_SPENT('2. [e2e] Load the widget page')] })
  }],
  ['blockedAt reads implement:2 for an implementer blocker', async () => (await run(BLOCKED_BY_STEP_2)).result.blockedAt === 'implement:2'],
  ['blockedAt reads verify:revalidation for a step that fails after one fix', async () => (await run({ 'verify:validation': FAIL, 'verify:revalidation': FAIL })).result.blockedAt === 'verify:revalidation'],
  ['blockedAt reads review for a lost reviewer', async () => (await run({ 'workflow:review-mr': reviewOf([], { dead: ['cold-read'] }) })).result.blockedAt === 'review'],
  ['blockedAt is null when the remember worker reports blockers', async () => (await run({ 'remember:pass': { ...DEFAULTS['remember:pass'], blockers: ['The vault-fs.sh mv was denied.'] } })).result.blockedAt === null],
  ['blockedAt reads the dead stage label for a dead stage', async () => (await run({ 'diff:final': null })).result.blockedAt === 'diff:final'],
  ['blockedAt keeps the first halt, review, when a later stage halts too', async () => (await run({ 'workflow:review-mr': reviewOf([], { dead: ['cold-read'] }), 'diff:final': diffOf('bbbbbbbbbbbb') })).result.blockedAt === 'review'],
  ['blockedAt is null on a clean run', async () => (await run()).result.blockedAt === null],
  ['a blocked worktree run runs diff:blocked once and returns its hash as blockedTree', async () => {
    const { result, seq } = await run({ ...BLOCKED_BY_STEP_2, 'diff:blocked': diffOf('dddddddddddd') }, { ...ARGS, inWorktree: true })
    return same({ captures: seq.filter(([l]) => l === 'diff:blocked').length, tree: result.blockedTree, blockedAt: result.blockedAt }, { captures: 1, tree: 'dddddddddddd', blockedAt: 'implement:2' })
  }],
  ['a clean run runs no diff:blocked and returns blockedTree null', async () => {
    const { result, prompts } = await run({ 'diff:blocked': diffOf('dddddddddddd') })
    return same({ capture: 'diff:blocked' in prompts, tree: result.blockedTree }, { capture: false, tree: null })
  }],
  ['a dead remember:pass runs no diff:blocked and returns blockedAt and blockedTree null', async () => {
    const { result, prompts } = await run({ 'remember:pass': null, 'diff:blocked': diffOf('dddddddddddd') }, { ...ARGS, inWorktree: true })
    return same({ capture: 'diff:blocked' in prompts, blockedAt: result.blockedAt, tree: result.blockedTree }, { capture: false, blockedAt: null, tree: null })
  }],
  ['a blocked seat run runs no diff:blocked', async () => {
    const { result, prompts } = await run({ 'verify:validation': FAIL, 'diff:red-team': diffOf('aaaaaaaaaaaa', false, ['src/a.js', 'test-results/x.png']), 'diff:blocked': diffOf('dddddddddddd') }, SEAT_ARGS)
    return same({ capture: 'diff:blocked' in prompts, tree: result.blockedTree, blocked: result.blocked }, { capture: false, tree: null, blocked: [SEAT_STRAY] })
  }],
  ['a dead diff:blocked leaves blocked and incomplete as they were and blockedTree null', async () => {
    const { result, prompts } = await run({ ...BLOCKED_BY_STEP_2, 'diff:blocked': null })
    return same({ capture: 'diff:blocked' in prompts, tree: result.blockedTree, blocked: result.blocked, incomplete: result.incomplete },
      { capture: true, tree: null, blocked: ['The implementer implement:2 reported blockers: The edit was denied.'], incomplete: [] })
  }],
  ['covers: the first pass runs every step that is not once', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: ONCE_PLAN })
    return same(stepsIn(prompts['verify:validation']), [1, 2])
  }],
  ['covers: the first pass asks the verifier for coversSeen and coversMissing', async () => {
    const { prompts, agents } = await run({}, COVER_ARGS)
    return same({ prompt: prompts['verify:validation'].includes('return coversSeen as the text after Covers:'), schema: agents['verify:validation'].schema.properties.results.items.required.slice(-2) }, { prompt: true, schema: ['coversSeen', 'coversMissing'] })
  }],
  ['covers: a middle pass reruns a step with no Covers line', async () => {
    const { prompts } = await run(SCOPED, COVER_ARGS)
    return stepsIn(prompts['verify:revalidation']).includes(3)
  }],
  ['covers: a middle pass reruns a step that failed although no changed path reaches it', async () => {
    const { prompts } = await run(SCOPED, COVER_ARGS)
    return stepsIn(prompts['verify:revalidation']).includes(2)
  }],
  ['covers: a middle pass reruns a step whose entry a changed path reaches', async () => {
    const { prompts } = await run({ ...SCOPED, 'diff:verify:2': TREE_A }, COVER_ARGS)
    return same(stepsIn(prompts['verify:revalidation']), [1, 2, 3])
  }],
  ['covers: a middle pass skips a passed step no changed path reaches', async () => {
    const { prompts } = await run(SCOPED, COVER_ARGS)
    return same(stepsIn(prompts['verify:revalidation']), [2, 3])
  }],
  ['carriedFrom: a middle pass carries an unreached step forward naming its pass', async () => {
    const { result } = await run({ ...SCOPED, ...AFTER_REVALIDATION }, COVER_ARGS)
    return same(result.validation.results[0], { ...coverRes(1), carriedFrom: 'verify:validation' })
  }],
  ['carriedFrom: a carriedFrom result never counts toward allPass', async () => {
    const { result } = await run({ ...SCOPED, ...AFTER_REVALIDATION }, COVER_ARGS)
    return same({ statuses: result.validation.results.map((r) => r.status), allPass: result.validation.allPass }, { statuses: ['pass', 'pass', 'pass'], allPass: false })
  }],
  ['carriedFrom: the last pass reruns every step without a real result on the final tree', async () => {
    const { prompts } = await run({ ...SCOPED, 'diff:post-doc': hashedOf('eeeeeeeeeeee', []) }, COVER_ARGS)
    return same(stepsIn(prompts['verify:final']), [1, 2, 3])
  }],
  ['carriedFrom: a validation fix with no panel round and no doc change still reruns the carried step in verify:final', async () => {
    const { prompts, result } = await run({ ...SCOPED, 'diff:post-doc': TREE_B }, COVER_ARGS)
    return same({ ran: stepsIn(prompts['verify:final']), rounds: result.review.rounds.length, allPass: result.validation.allPass }, { ran: [1], rounds: 0, allPass: true })
  }],
  ['carriedFrom: a run with no validation fix, no panel round and no doc change runs no verify:final', async () => {
    const { prompts } = await run({}, COVER_ARGS)
    return !('verify:final' in prompts)
  }],
  ['covers: a missing post-doc capture blocks the run and runs no verify:final', async () => {
    const { prompts, result } = await run({ 'diff:post-doc': null }, { ...ARGS, plan: ONCE_PLAN })
    return !('verify:final' in prompts) && result.blocked.length > 0
  }],
  ['covers: an empty post-doc capture runs no verify:final', async () => {
    const { prompts } = await run({ 'diff:post-doc': { ...diffOf('333333333333'), empty: true } }, { ...ARGS, plan: ONCE_PLAN })
    return !('verify:final' in prompts)
  }],
  ['covers: a capture without pathHashes reruns every step', async () => {
    const { prompts } = await run({ ...SCOPED, 'diff:verify:2': diffOf('222222222222') }, COVER_ARGS)
    return same(stepsIn(prompts['verify:revalidation']), [1, 2, 3])
  }],
  ['covers: a covers line the first-pass verifier read differently makes the step undeclared', async () => {
    const { result } = await run({ ...SCOPED, 'verify:validation': firstOf(['pass', 'fail', 'pass'], ['src/b.js', 'docs/', '']) }, COVER_ARGS)
    return result.planChanges.includes(undeclaredLine(1, 'the verifier read Covers: src/b.js'))
  }],
  ['covers: an undeclared step reruns in a middle pass no changed path reaches', async () => {
    const { prompts } = await run({ ...SCOPED, 'verify:validation': firstOf(['pass', 'fail', 'pass'], ['src/b.js', 'docs/', '']) }, COVER_ARGS)
    return same(stepsIn(prompts['verify:revalidation']), [1, 2, 3])
  }],
  ['covers: a missing covers entry makes the step undeclared', async () => {
    const { result } = await run({ ...SCOPED, 'verify:validation': firstOf(['pass', 'fail', 'pass'], SEEN, [['src/a.js'], [], []]) }, COVER_ARGS)
    return result.planChanges.includes(undeclaredLine(1, 'missing entry src/a.js'))
  }],
  ['covers: a Covers line with a glob makes the step undeclared at launch', async () => {
    const { result } = await run({}, { ...ARGS, plan: plan(THREE_STEPS, [COVER_STEPS[0], '   Covers: src/*.js', COVER_STEPS[1]]) })
    return result.planChanges.includes(undeclaredLine(1, "glob character in 'src/*.js'"))
  }],
  ['covers: verify:final carries an undeclared step whose last real result is on the final tree', async () => {
    const text = plan(THREE_STEPS, [COVER_STEPS[0], '   Covers: src/*.js', COVER_STEPS[1], '   Covers: docs/', COVER_STEPS[2], '   Covers: src/c.js'])
    const first = firstOf(['pass', 'fail', 'pass'], ['src/*.js', 'docs/', 'src/c.js'])
    const { result, prompts } = await run({ 'diff:verify:1': TREE_1, 'verify:validation': first, 'diff:verify:2': TREE_B, 'verify:revalidation': ALL_PASS, 'diff:post-doc': TREE_B, 'verify:final': ALL_PASS }, { ...ARGS, plan: text })
    return same({ line: result.planChanges.includes(undeclaredLine(1, "glob character in 'src/*.js'")), revalidation: stepsIn(prompts['verify:revalidation']), final: stepsIn(prompts['verify:final']) }, { line: true, revalidation: [1, 2], final: [3] })
  }],
  ['several repos: a covers entry under no root makes the step undeclared', async () => {
    const { result } = await run(MULTI_RUN, { ...MULTI_ARGS, plan: plan(THREE_STEPS, [COVER_STEPS[0], '   Covers: other/src/', COVER_STEPS[1]]) })
    return result.planChanges.includes(undeclaredLine(1, 'other/src/ sits under no repo root'))
  }],
  ['several repos: a root-prefixed covers entry is reached by a root-prefixed changed path', async () => {
    const seen = [PWA_DIR, BACKEND_DOCS]
    const over = { ...MULTI_RUN, 'diff:verify:1': multiHashedOf('111111111111', 'a00000000001'), 'verify:validation': { results: [coverRes(1, 'pass', { coversSeen: seen[0], coversMissing: [] }), coverRes(2, 'fail', { coversSeen: seen[1], coversMissing: [] })] }, 'diff:verify:2': multiHashedOf('222222222222', 'a00000000002') }
    const { prompts, result } = await run(over, { ...MULTI_ARGS, plan: MULTI_COVER_PLAN })
    return same({ ran: stepsIn(prompts['verify:revalidation']), undeclared: result.planChanges.filter((l) => l.startsWith('Validation Step ')) }, { ran: [1, 2], undeclared: [] })
  }],
  ['the passes report lists ran and carried steps per pass', async () => {
    const { result } = await run({ ...SCOPED, 'diff:post-doc': TREE_B }, COVER_ARGS)
    return same(result.validation.passes, [
      { label: 'verify:validation', tree: '111111111111', ran: [1, 2, 3], carried: [] },
      { label: 'verify:revalidation', tree: '222222222222', ran: [2, 3], carried: [{ step: 1, from: 'verify:validation' }] },
      { label: 'verify:final', tree: '222222222222', ran: [1], carried: [{ step: 2, from: 'verify:revalidation' }, { step: 3, from: 'verify:revalidation' }] },
    ])
  }],
  ['verify:once: a once step runs only in verify:once', async () => {
    const { prompts } = await run({ 'doc:pass': docPassOf({ changedPaths: ['docs/widgets.md'] }), 'diff:post-doc': diffOf('eeeeeeeeeeee') }, { ...ARGS, plan: ONCE_PLAN })
    return same(onceResults(prompts), [[1, 2], [1, 2], [3]])
  }],
  ['verify:once: a once step reads not-run until verify:once runs', async () => {
    const { result } = await run({ 'diff:post-doc': null }, { ...ARGS, plan: ONCE_PLAN })
    return same(result.validation.results[2], { step: ONCE_STEP, status: 'not-run', evidence: 'a once step runs only in verify:once', screenshots: [] })
  }],
  ['verify:once: a passing once step makes allPass true and joins the passes report', async () => {
    const { result } = await run({}, { ...ARGS, plan: ONCE_PLAN })
    return same({ allPass: result.validation.allPass, last: result.validation.passes[result.validation.passes.length - 1] }, { allPass: true, last: { label: 'verify:once', tree: 'cccccccccccc', ran: [3], carried: [{ step: 1, from: 'verify:validation' }, { step: 2, from: 'verify:validation' }] } })
  }],
  ['verify:once: a failed once step is held not blocked', async () => {
    const fail = { results: [...PASS.results, { step: ONCE_STEP, status: 'fail', evidence: 'paid export: fail' }] }
    const { result } = await run({ 'verify:once': fail }, { ...ARGS, plan: ONCE_PLAN })
    return same({ blocked: result.blocked, status: result.validation.results[2].status, held: result.planChanges.includes(ONCE_HELD), remember: result.remember.ran }, { blocked: [], status: 'fail', held: true, remember: true })
  }],
  ['onceRan keeps a once step from running again', async () => {
    const { result, prompts } = await run({}, { ...ARGS, plan: ONCE_PLAN, onceRan: [ONCE_STEP] })
    return same({ once: 'verify:once' in prompts, evidence: result.validation.results[2].evidence, allPass: result.validation.allPass }, { once: false, evidence: 'ran in an earlier run of this plan', allPass: true })
  }],
  ['onceRan: an empty list runs every once step in verify:once', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: ONCE_PLAN, onceRan: [] })
    return same(stepsIn(prompts['verify:once']), [3])
  }],
  ['onceRan naming no once step throws', async () => throwsOn({ ...ARGS, plan: ONCE_PLAN, onceRan: [VALIDATION_LINES[0]] }, 'names no once step')],
  ['onceRan: a repeated entry throws', async () => throwsOn({ ...ARGS, plan: ONCE_PLAN, onceRan: [ONCE_STEP, ONCE_STEP] }, 'names once step 3 twice')],
  ['onceRan: an entry that holds a whole malformed Once step ran: line throws, because it names no once step', async () => throwsOn({ ...ARGS, plan: ONCE_PLAN, onceRan: [`Once step ran: ${ONCE_STEP}`] }, 'names no once step')],
  ['onceRan as a string throws', async () => throwsOn({ ...ARGS, plan: ONCE_PLAN, onceRan: ONCE_STEP }, 'onceRan must be an array of strings')],
  ['a relayed once flag the heading lacks fails the index check', async () => {
    const ix = indexOf(PLAN)
    const { result } = await run({ 'plan:index': { ...ix, validationSteps: ix.validationSteps.map((s, i) => (i ? s : { ...s, once: true })) } })
    return same(result.blocked, [`${INCONSISTENT} a Validation Step once flag does not match its heading.`])
  }],
  ['lowerBarPaths: the lower-bar list from REVIEW.md reaches review-mr as lowerBarPaths', async () => {
    const { calls } = await run({}, { ...ARGS, reviewRules: LB_RULES('src/grant.sh', '`scripts/`') })
    return same(calls[0].args.lowerBarPaths, ['src/grant.sh', 'scripts/'])
  }],
  ['lowerBarPaths: no Lower-bar paths section passes no lowerBarPaths', async () => {
    const { calls } = await run({ 'cold:read': coldOf(true) }, { ...ARGS, reviewRules: rulesOf('lib/') })
    return same(calls.map((c) => 'lowerBarPaths' in c.args), [false, false])
  }],
  ["lowerBarPaths: a slice that deletes the section from its own REVIEW.md is still reviewed with the base branch's list", async () => {
    const { calls } = await run({ 'implement:1': stepOf(['REVIEW.md']), 'diff:red-team': diffOf('aaaaaaaaaaaa', false, ['REVIEW.md', 'src/a.js']), 'cold:read': coldOf(true) }, { ...ARGS, reviewRules: LB_RULES('src/grant.sh') })
    return same(calls.map((c) => c.args.lowerBarPaths), [['src/grant.sh'], ['src/grant.sh']])
  }],
  ["lowerBarPaths: a slice that edits (not deletes) the Lower-bar paths section in its own REVIEW.md is still reviewed with the base branch's list", async () => {
    const { calls } = await run({ 'implement:1': stepOf(['REVIEW.md'], { result: 'Added src/a.js to Lower-bar paths.' }), 'diff:red-team': diffOf('aaaaaaaaaaaa', false, ['REVIEW.md']) }, { ...ARGS, reviewRules: LB_RULES('src/grant.sh') })
    return same({ list: calls[0].args.lowerBarPaths, rules: calls[0].args.contextBlock.includes(`REVIEW RULES (REVIEW.md on the default branch):\n${LB_RULES('src/grant.sh')}`) }, { list: ['src/grant.sh'], rules: true })
  }],
  ['lowerBarPaths: several repos: a scoped lower-bar entry applies under its root only', async () => {
    const { calls } = await run(MULTI_RUN, { ...MULTI_ARGS, reviewRules: `REVIEW.md of shop-backend:\n${LB_RULES('app/grant.php')}` })
    return same(calls[0].args.lowerBarPaths, ['shop-backend/.claude/worktrees/widget-export/app/grant.php'])
  }],
  ['lowerBarPaths: several repos: an unscoped lower-bar entry applies under every root', async () => {
    const { calls } = await run(MULTI_RUN, { ...MULTI_ARGS, reviewRules: LB_RULES('bin/') })
    return same(calls[0].args.lowerBarPaths, [`${MODULE.slice('/projects/'.length)}/bin/`, 'shop-backend/.claude/worktrees/widget-export/bin/', 'shop-pwa/.claude/worktrees/widget-export/bin/'])
  }],
  ["lowerBarPaths: a hold uses the finding's own bar", async () => {
    const low = finding('src/grant.sh', 'Empty token grants', { finalScore: 0.4, bar: 0.3 })
    const { result, prompts } = await run({ 'workflow:review-mr': reviewOf([low]) }, { ...ARGS, reviewRules: LB_RULES('src/grant.sh') })
    return same({ held: result.held.map((f) => [key(f), f.bar]), entry: prompts['fix:1'].includes(`${key(low)} [important, final score 0.4, bar 0.3, reproduced]`) }, { held: [[key(low), 0.3]], entry: true })
  }],
  ['untested: verify:untested tests every cold read finding once', async () => {
    const { calls } = await run({ 'cold:read': coldOf(true, false) })
    return same({ children: calls.length, sent: sentKeys(calls), only: calls[1].args.verifyOnly.length }, { children: 2, sent: ['src/a.js: title 0', 'src/a.js: title 1'], only: 2 })
  }],
  ['untested: verify:untested tests a no-verdict panel entry and not an uncorroborated unreproduced one', async () => {
    const nv = { ...unreproduced('src/e.js', 'Lock never released'), reason: 'no verdict' }
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { unverified: [nv, unreproduced('src/f.js', 'Race on the export lock')] }) })
    return same(sentKeys(calls), [key(nv)])
  }],
  ['untested: a verifier-died panel entry is tested too', async () => {
    const vd = { ...unreproduced('src/e.js', 'Lock never released'), reason: 'verifier died' }
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { unverified: [vd] }) })
    return same(sentKeys(calls), [key(vd)])
  }],
  ['corroborat: corroboration within three lines across two reviewers sends a below-bar finding to verify:untested', async () => {
    const a1 = citedAt(nit('src/d.js', 'Count skips the last row'), 10, 'code-reviewer')
    const a2 = citedAt(nit('src/d.js', 'Off by one in the loop'), 12, 'silent-failure-hunter')
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { nits: [a1, a2] }) }, { ...ARGS, nits: 'skip' })
    return same(sentKeys(calls), [key(a1), key(a2)])
  }],
  ['corroborat: two citations exactly three lines apart join', async () => {
    const a1 = citedAt(nit('src/d.js', 'Count skips the last row'), 10, 'code-reviewer')
    const a2 = citedAt(nit('src/d.js', 'Off by one in the loop'), 13, 'pr-test-analyzer')
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { nits: [a1, a2] }) }, { ...ARGS, nits: 'skip' })
    return same(sentKeys(calls), [key(a1), key(a2)])
  }],
  ['corroborat: lines four apart do not corroborate', async () => {
    const a1 = citedAt(nit('src/d.js', 'Count skips the last row'), 10, 'code-reviewer')
    const a2 = citedAt(nit('src/d.js', 'Off by one in the loop'), 14, 'pr-test-analyzer')
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { nits: [a1, a2] }) }, { ...ARGS, nits: 'skip' })
    return calls.length === 1
  }],
  ['corroborat: the same reviewer twice does not corroborate', async () => {
    const a1 = citedAt(nit('src/d.js', 'Count skips the last row'), 10, 'code-reviewer')
    const a2 = citedAt(nit('src/d.js', 'Off by one in the loop'), 11, 'code-reviewer')
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { nits: [a1, a2] }) }, { ...ARGS, nits: 'skip' })
    return calls.length === 1
  }],
  ['corroborat: a cold finding near a panel finding corroborates it', async () => {
    const a1 = citedAt(nit('src/a.js', 'Count skips the last row'), 6, 'code-reviewer')
    const child = childOf({ [a1.title]: ['confirmed', REAL] })
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { nits: [a1] }), 'cold:read': coldOf(true), 'workflow:untested': child }, { ...ARGS, nits: 'skip' })
    return same(result.tested.confirmed.map((f) => [key(f), f.corroboratedBy]), [[key(a1), ['cold read']]])
  }],
  ['corroborat: a fixed corroborated finding is not sent', async () => {
    const c1 = citedAt(L1, 10, 'code-reviewer')
    const a2 = citedAt(N1, 11, 'pr-test-analyzer')
    const near = { ...a2, file: 'src/a.js' }
    const { calls } = await run({ 'workflow:review-mr': reviewOf([c1], { nits: [near] }), 'recheck:1': resolvedOf(c1, near) })
    return same(sentKeys(calls), [])
  }],
  ['corroborat: two defects close together keep their own verdicts', async () => {
    const a1 = citedAt(nit('src/d.js', 'Count skips the last row'), 10, 'code-reviewer')
    const a2 = citedAt(nit('src/d.js', 'Off by one in the loop'), 11, 'silent-failure-hunter')
    const child = childOf({ [a1.title]: ['confirmed', REAL], [a2.title]: ['refuted', { reason: 'The loop bound is inclusive.' }] })
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { nits: [a1, a2] }), 'workflow:untested': child }, { ...ARGS, nits: 'skip' })
    const t = result.tested
    return same({ confirmed: t.confirmed.map((f) => [key(f), f.corroboratedBy]), refuted: t.refuted.map((f) => [key(f), f.corroboratedBy]) }, { confirmed: [[key(a1), ['silent-failure-hunter']]], refuted: [[key(a2), ['code-reviewer']]] })
  }],
  ['untested: more than 16 candidates go important first and the rest are untested', async () => {
    const many = Array.from({ length: 16 }, (_, i) => coldAt(`important ${i}`, { impact: 0.4 + i * 0.03 })).concat([coldAt('nit high', { tag: 'nit', impact: 1 }), coldAt('nit low', { tag: 'nit', impact: 0.9 })])
    const { result, calls } = await run({ 'cold:read': { findings: many } })
    const sent = calls[1].args.verifyOnly
    return same({ n: sent.length, tags: [...new Set(sent.map((f) => f.tag))], falling: sent.every((f, i) => !i || sent[i - 1].score >= f.score), rest: result.tested.untested.map((f) => [f.title, f.reason]) }, { n: 16, tags: ['important'], falling: true, rest: [['nit high', 'over the untested cap'], ['nit low', 'over the untested cap']] })
  }],
  ['corroborated cold finding below bar on a lower-bar path ends reproduced at the lower bar with both reviewers named', async () => {
    const file = 'plugins/toolkit/scripts/worker-records.py'
    const coldF = coldAt('Recovery reads a stale record', { file, citation: `${file}:40`, impact: 0.62, likelihood: 0.5, confidence: 0.5 })
    const panelF = citedAt({ ...nit(file, 'Stale record after a wake'), bar: 0.3, finalScore: 0.2 }, 42, 'silent-failure-hunter')
    const child = childOf({ [coldF.title]: ['confirmed', { ...REAL, finalScore: 0.56, bar: 0.3 }] })
    const { result, calls } = await run({ 'workflow:review-mr': reviewOf([], { nits: [panelF] }), 'cold:read': { findings: [coldF] }, 'workflow:untested': child }, { ...ARGS, nits: 'skip', reviewRules: LB_RULES(file) })
    const hit = result.tested.confirmed.find((f) => f.title === coldF.title)
    return same({ score: calls[1].args.verifyOnly.find((f) => f.title === coldF.title).score, lower: calls[1].args.lowerBarPaths, bar: hit && hit.bar, by: hit && hit.corroboratedBy }, { score: 0.56, lower: [file], bar: 0.3, by: ['silent-failure-hunter'] })
  }],
  ['untested: a journal replay of the untested child consumes its recorded results', async () => {
    const recordedRunner = { ...UP_TO_PANEL, 'diff:final': [DEFAULTS['diff:final']], 'cold:read': [coldOf(true)] }
    const child = { ...CHILD_RECORDED, 'untested:verify': [{ verdicts: [] }] }
    const { result, calls } = await run({ 'workflow:review-mr': reviewOf([], { replayed: 1 }), 'workflow:untested': reviewOf([], { panel: [], dimensions: [], replayed: 1 }) }, ARGS, replayFlow(recordedOf(recordedRunner, child)))
    return same({ replay: calls[1].args.replay, blocked: result.blocked }, { replay: child, blocked: [] })
  }],
  ['untested: an untested child that replays fewer results than were recorded blocks the run', async () => {
    const recordedRunner = { ...UP_TO_PANEL, 'diff:final': [DEFAULTS['diff:final']], 'cold:read': [coldOf(true)] }
    const child = { ...CHILD_RECORDED, 'untested:verify': [{ verdicts: [] }] }
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { replayed: 1 }), 'workflow:untested': reviewOf([], { replayed: 0 }) }, ARGS, replayFlow(recordedOf(recordedRunner, child)))
    return result.blocked.includes(UNUSED_LINE(1))
  }],
  ['untested: a blocked run skips verify:untested and reports cold findings untested', async () => {
    const { result, calls } = await run({ 'diff:final': diffOf('bbbbbbbbbbbb'), 'cold:read': coldOf(true) })
    return same({ children: calls.length, untested: result.tested.untested.map((f) => [f.title, f.reason]), blocked: result.blocked.length }, { children: 1, untested: [['title 0', 'run blocked']], blocked: 1 })
  }],
  ['untested: the result holds no coldResidual or coldUnverified key', async () => {
    const { result } = await run({ 'cold:read': coldOf(true, false) })
    return same(['coldResidual', 'coldUnverified', 'cold', 'tested'].map((k) => k in result), [false, false, true, true])
  }],
  ['untested: a cold finding reaches the verifyOnly child with detail its issue, failure_scenario none given and its fix', async () => {
    const { calls } = await run({ 'cold:read': coldOf(true) })
    return same(calls[1].args.verifyOnly, [{ file: 'src/a.js', line: 4, title: 'title 0', tag: 'important', score: 0.68, citation: 'src/a.js:4', detail: 'issue 0', failure_scenario: 'none given', dimension: 'cold read', fix: 'Rename it.' }])
  }],
  ['untested: the verifyOnly child reads the final diff and the same review context', async () => {
    const { calls } = await run({ 'cold:read': coldOf(true) })
    return same({ diff: calls[1].args.diffPath, context: calls[1].args.contextBlock === calls[0].args.contextBlock, panel: 'registryReviewers' in calls[1].args }, { diff: '/scratch/slice-aaaaaaaaaaaa.diff', context: true, panel: false })
  }],
  ['untested: a cold finding the child retags pre-existing lands in tested.preExisting', async () => {
    const child = childOf({ 'title 0': ['preExisting', { ...REAL, finalTag: 'pre-existing' }] })
    const { result } = await run({ 'cold:read': coldOf(true), 'workflow:untested': child })
    return same({ pre: result.tested.preExisting.map(key), confirmed: result.tested.confirmed }, { pre: ['src/a.js: title 0'], confirmed: [] })
  }],
  ['untested: an uncited cold finding the child drops lands in tested.untested with reason no citation', async () => {
    const child = (w) => ({ ...reviewOf([]), dropped: w.verifyOnly.filter((f) => !f.citation).map((f) => ({ ...f, reason: 'no citation' })) })
    const { result, calls } = await run({ 'cold:read': { findings: [{ ...coldOf(true).findings[0], citation: '' }] }, 'workflow:untested': child })
    return same({ line: 'line' in calls[1].args.verifyOnly[0], untested: result.tested.untested.map((f) => [key(f), f.reason]) }, { line: false, untested: [['src/a.js: title 0', 'no citation']] })
  }],
  ['untested: the child unreproduced and no-verdict entries land in tested.unreproduced and tested.untested', async () => {
    const child = childOf({ 'title 0': ['nits'], 'title 1': ['unverified', { reason: 'not reproduced' }], 'title 2': ['unverified', { reason: 'no verdict' }] })
    const { result } = await run({ 'cold:read': { findings: [coldAt('title 0'), coldAt('title 1'), coldAt('title 2')] }, 'workflow:untested': child })
    return same({ unreproduced: result.tested.unreproduced.map((f) => f.title), untested: result.tested.untested.map((f) => [f.title, f.reason]) }, { unreproduced: ['title 0', 'title 1'], untested: [['title 2', 'no verdict']] })
  }],
  ['untested: a verify:untested child that throws puts every pool finding under tested.untested with reason verifier died and does not halt', async () => {
    const { result, prompts } = await run({ 'cold:read': coldOf(true, false), 'workflow:untested': new Error('boom') })
    return same({ untested: result.tested.untested.map((f) => [f.title, f.reason]), line: result.planChanges.includes('The verify:untested child workflow failed: boom.'), blocked: result.blocked, doc: 'doc:pass' in prompts, remember: result.remember.ran }, { untested: [['title 0', 'verifier died'], ['title 1', 'verifier died']], line: true, blocked: [], doc: true, remember: true })
  }],
  ['untested: a verify:untested child that returns nothing records its line and does not halt', async () => {
    const { result } = await run({ 'cold:read': coldOf(true), 'workflow:untested': null })
    return same({ untested: result.tested.untested.map((f) => f.reason), line: result.planChanges.includes('The verify:untested child workflow failed: it returned nothing.'), blocked: result.blocked }, { untested: ['verifier died'], line: true, blocked: [] })
  }],
  ['untested: an untested entry keeps its bar', async () => {
    const { result } = await run({ 'cold:read': { findings: [coldAt('Doc drift', { file: 'docs/x.md', citation: 'docs/x.md:3' }), coldAt('Grant path', { file: 'src/grant.sh', citation: 'src/grant.sh:2' })] }, 'workflow:untested': new Error('boom') }, { ...ARGS, reviewRules: LB_RULES('src/grant.sh') })
    return same(result.tested.untested.map((f) => [f.title, f.bar]), [['Doc drift', 0], ['Grant path', 0.3]])
  }],
  ['verify:once: an [e2e] [shots] [once] step keeps its screenshots, because its result maps to step 3', async () => {
    const step3 = '3. [e2e] [shots] [once] Export one paid widget.'
    const once = { results: [...PASS.results, { step: step3, status: 'pass', evidence: 'paid export: pass', screenshots: ['shots/once.png'] }] }
    const { result } = await run({ 'verify:once': once }, { ...ARGS, plan: plan(THREE_STEPS, [...VALIDATION_LINES, step3]) })
    return same(result.validation.results[2].screenshots, ['shots/once.png'])
  }],
  ['a seat run turns a pre-existing e2e step that verify:revalidation runs alone into fail', async () => {
    const steps = ['1. Run the unit tests.', '2. [e2e] Load the widget page.']
    const text = plan(THREE_STEPS, [steps[0], '   Covers: src/a.js', steps[1], '   Covers: src/b.js'])
    const first = { results: [{ step: steps[0], status: 'pass', evidence: 'pass', screenshots: [], coversSeen: 'src/a.js', coversMissing: [] }, { step: steps[1], status: 'fail', evidence: 'fail', screenshots: [], coversSeen: 'src/b.js', coversMissing: [] }] }
    const again = { results: [{ step: steps[0], status: 'pass', evidence: 'pass', screenshots: [] }, { step: steps[1], status: 'pre-existing', evidence: 'old failure', screenshots: [] }] }
    const { result, prompts } = await run({ 'diff:verify:1': TREE_1, 'verify:validation': first, 'diff:verify:2': TREE_B, 'verify:revalidation': again }, { ...SEAT_ARGS, plan: text })
    return same({ ran: stepsIn(prompts['verify:revalidation:e2e:2']), blocked: result.blocked.includes('Validation step failed after one fix: 2. [e2e] Load the widget page.') }, { ran: [2], blocked: true })
  }],
  ['untested: a child whose own verifier died returns unverified entries that land in tested.untested as verifier died', async () => {
    const child = childOf({ 'title 0': ['unverified', { reason: 'verifier died' }] })
    const { result } = await run({ 'cold:read': coldOf(true), 'workflow:untested': child })
    return same(result.tested.untested.map((f) => [f.title, f.reason]), [['title 0', 'verifier died']])
  }],
  ['untested: a cold finding and a no-verdict panel entry under one key are sent once', async () => {
    const nv = { ...unreproduced('src/a.js', 'title 0'), reason: 'no verdict' }
    const { calls } = await run({ 'workflow:review-mr': reviewOf([], { unverified: [nv] }), 'cold:read': coldOf(true) })
    return same(sentKeys(calls), ['src/a.js: title 0'])
  }],
  ['untested: a below-bar confirmed finding still open after its round is not sent again', async () => {
    const { calls } = await run({ 'workflow:review-mr': reviewOf([W1]), 'cold:read': coldOf(true) })
    return same(sentKeys(calls), ['src/a.js: title 0'])
  }],
  ['untested: a cold finding the child confirms gets a Finding confirmed line and no held entry', async () => {
    const coldF = coldAt('Undo drops the last row', { impact: 0.9, likelihood: 0.7, confidence: 0.7 })
    const child = childOf({ [coldF.title]: ['confirmed', { ...REAL, finalTag: 'important', finalScore: 0.72 }] })
    const { result } = await run({ 'cold:read': { findings: [coldF] }, 'workflow:untested': child })
    return same({ lines: result.planChanges.filter((l) => l.startsWith('Finding confirmed:')), held: result.held }, { lines: [confirmedLine(key(coldF), 'important', 0.8, 0.72)], held: [] })
  }],
  ['untested: a corroborated panel finding the child confirms gets a Finding confirmed line and no held entry', async () => {
    const a1 = citedAt(nit('src/d.js', 'Count skips the last row'), 10, 'code-reviewer')
    const a2 = citedAt(nit('src/d.js', 'Off by one in the loop'), 12, 'silent-failure-hunter')
    const child = childOf({ [a1.title]: ['confirmed', { ...REAL, finalTag: 'important', finalScore: 0.7 }] })
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { nits: [a1, a2] }), 'workflow:untested': child }, { ...ARGS, nits: 'skip' })
    return same({ lines: result.planChanges.filter((l) => l.startsWith('Finding confirmed:')), held: result.held }, { lines: [confirmedLine(key(a1), 'important', 0.68, 0.7)], held: [] })
  }],
  ['untested: a no-verdict panel finding the child confirms gets a Finding confirmed line and no held entry', async () => {
    const nv = { ...unreproduced('src/e.js', 'Lock never released'), reason: 'no verdict' }
    const child = childOf({ [nv.title]: ['confirmed', { ...REAL, finalTag: 'important', finalScore: 0.66, reason: undefined }] })
    const { result } = await run({ 'workflow:review-mr': reviewOf([], { unverified: [nv] }), 'workflow:untested': child })
    return same({ lines: result.planChanges.filter((l) => l.startsWith('Finding confirmed:')), held: result.held }, { lines: [confirmedLine(key(nv), 'important', 0.68, 0.66)], held: [] })
  }],
  ['untested: a refuted or unreproduced finding gets no Finding confirmed line', async () => {
    const child = childOf({ 'title 0': ['refuted', { reason: 'The guard exists.' }], 'title 1': ['unverified', { reason: 'not reproduced' }] })
    const { result } = await run({ 'cold:read': { findings: [coldAt('title 0'), coldAt('title 1')] }, 'workflow:untested': child })
    return same({ lines: result.planChanges.filter((l) => l.startsWith('Finding confirmed:')), refuted: result.tested.refuted.length, unreproduced: result.tested.unreproduced.length }, { lines: [], refuted: 1, unreproduced: 1 })
  }],
  ['verify:once: a once step that never ran keeps allPass false', async () => {
    const { result } = await run({ 'verify:once': null }, { ...ARGS, plan: ONCE_PLAN })
    return same({ status: result.validation.results[2].status, allPass: result.validation.allPass }, { status: 'not-run', allPass: false })
  }],
  ['verify:once: a stop on its plan read blocks the run', async () => {
    const why = changedLine(ONCE_PLAN)
    const stop = { results: [...VALIDATION_LINES, ONCE_STEP].map((step) => ({ step, status: 'fail', evidence: why })) }
    const { result } = await run({ 'verify:once': stop }, { ...ARGS, plan: ONCE_PLAN })
    return same({ blocked: result.blocked, held: result.planChanges.includes(ONCE_HELD) }, { blocked: [`The verifier verify:once ran no Validation Step: ${why}`], held: false })
  }],
  ['onceRan: an entry with the verifier STEP n: prefix names its once step', async () => {
    const { prompts } = await run({}, { ...ARGS, plan: ONCE_PLAN, onceRan: [`STEP 3: ${ONCE_STEP}`] })
    return !('verify:once' in prompts)
  }],
  ['onceRan: the full first line of a once step past 120 characters names it', async () => {
    const long = `3. [once] Run the paid sandbox export of every widget type and confirm each ledger row, total and currency matches the fixture rows.`
    const { prompts, error } = await run({}, { ...ARGS, plan: plan(THREE_STEPS, [...VALIDATION_LINES, long]), onceRan: [long] })
    return long.length > 120 && !error && !('verify:once' in prompts)
  }],
  ['covers: an untracked file a Validation Step wrote, such as a test cache, makes verify:final rerun every step that is not once', async () => {
    const red = { ...hashedOf('444444444444', [['src/a.js', 'a00000000001'], ['src/b.js', 'b00000000001'], ['.phpunit.result.cache', 'c00000000001']]), untracked: ['.phpunit.result.cache'] }
    const { prompts } = await run({ 'diff:verify:1': TREE_1, 'verify:validation': firstOf(['pass', 'pass', 'pass']), 'diff:red-team': red, 'diff:final': red, 'diff:post-doc': red }, COVER_ARGS)
    return same('verify:final' in prompts ? stepsIn(prompts['verify:final']) : null, [1, 2, 3])
  }],
  ['covers: a new untracked file no worker reported that enters the tree after the last worker capture makes verify:final rerun the earlier steps', async () => {
    const red = { ...hashedOf('444444444444', [['src/a.js', 'a00000000001'], ['src/b.js', 'b00000000001'], ['src/new.js', 'e00000000001']]), untracked: ['src/new.js'] }
    const { prompts } = await run({ 'diff:verify:1': TREE_1, 'verify:validation': firstOf(['pass', 'pass', 'pass']), 'diff:red-team': red, 'diff:final': red, 'diff:post-doc': red }, COVER_ARGS)
    return same('verify:final' in prompts ? stepsIn(prompts['verify:final']) : null, [1, 2, 3])
  }],
  ['covers: a tracked file a Validation Step changed that no worker reported still starts verify:final', async () => {
    const red = hashedOf('444444444444', [['src/a.js', 'a00000000001'], ['src/b.js', 'b00000000001'], ['tests/fixtures/rows.json', 'f00000000001']])
    const { prompts } = await run({ 'diff:verify:1': TREE_1, 'verify:validation': firstOf(['pass', 'pass', 'pass']), 'diff:red-team': red, 'diff:final': red, 'diff:post-doc': red }, COVER_ARGS)
    return same('verify:final' in prompts ? stepsIn(prompts['verify:final']) : null, [1, 2, 3])
  }],
  ['covers: a path a worker changed after the passes still starts verify:final', async () => {
    const red = hashedOf('444444444444', [['src/a.js', 'a00000000002'], ['src/b.js', 'b00000000001']])
    const { prompts } = await run({ 'diff:verify:1': TREE_1, 'verify:validation': firstOf(['pass', 'pass', 'pass']), 'diff:red-team': red, 'diff:final': red, 'diff:post-doc': red }, COVER_ARGS)
    return same(stepsIn(prompts['verify:final']), [1, 2, 3])
  }],
  ['covers: a validation fix that adds a file it does not report still reruns a carried step in verify:final', async () => {
    const { prompts, result } = await run(UNREPORTED_FIX, COVER_ARGS)
    return same({ ran: 'verify:final' in prompts ? stepsIn(prompts['verify:final']) : null, allPass: result.validation.allPass }, { ran: [1], allPass: true })
  }],
  ['covers: with a once step, a validation fix that adds a file it does not report still reruns a carried step in verify:final', async () => {
    const once = { results: [...ALL_PASS.results, { step: COVER_ONCE, status: 'pass', evidence: 'paid export: pass', screenshots: [] }] }
    const { prompts, result } = await run({ ...UNREPORTED_FIX, 'verify:once': once }, { ...ARGS, plan: COVER_ONCE_PLAN })
    return same({ ran: 'verify:final' in prompts ? stepsIn(prompts['verify:final']) : null, step1: result.validation.results[0], allPass: result.validation.allPass }, { ran: [1], step1: coverRes(1), allPass: true })
  }],
  ['a dead diff:verify:1 capture records its plan change', async () => {
    const { result } = await run({ 'diff:verify:1': null })
    return result.planChanges.includes('The verifier diff:verify:1 returned nothing, so later passes rerun every step.')
  }],
]

let passed = 0
let failed = 0
for (const [name, test] of cases) {
  let ok = false
  try {
    ok = await test()
  } catch (e) {
    console.log(`  ERROR ${name}: ${e.message}`)
  }
  console.log(`  ${ok ? 'PASS' : 'FAIL'}  ${name}`)
  if (ok) passed += 1
  else failed += 1
}
console.log('')
console.log(`RESULT: ${passed} passed, ${failed} failed`)
process.exit(failed ? 1 : 0)
