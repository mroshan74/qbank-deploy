/**
 * First-run bootstrap. Drives BOTH stacks: the local prod-parity one
 * (compose.local.yml) and the server (compose.prod.yml), through the `seed`
 * profile in each.
 *
 * The app has never been in production, so there is no migration path: a fresh
 * database is seeded from scratch, by four of the API's own scripts in this
 * order, each a process of its own (API decision 0103). The first touches no
 * database; the rest go straight to MongoDB:
 *
 *   0. seed-pull         every seed file in the mounted folder checked against
 *                        the image's list, missing ones fetched from the bucket;
 *                        stops here, before any write, when one is wrong
 *   1. seed-superadmin   the System organization and the superadmin, at fixed
 *                        _ids; does nothing when they are there
 *   2. apply-taxonomy    the bundled taxonomy, only when its content differs
 *                        from the active version
 *   3. seed-content      the exam papers and questions, the exported
 *                        question-intelligence results and learning content's
 *                        bundle; checks first and refuses to write when the
 *                        database holds questions the files do not list
 *
 * Nothing here calls the API or signs in, so the API need not be running and a
 * changed superadmin password makes no difference. No script starts a worker,
 * polls Telegram or sends an alert.
 *
 * Safe to re-run at any time: a repeat run with nothing edited changes
 * nothing. SEED_FORCE=1 and SEED_WITHOUT_CLASSIFICATION=1 are read by
 * seed-content.
 *
 * Runs inside the API image, which has `dist/scripts/`. No dependencies.
 */
import { execFileSync } from 'node:child_process'

// Where a person should go when this finishes. The local stack passes the
// published admin port; the server passes https://$ADMIN_HOST.
const ADMIN_URL = process.env.ADMIN_URL ?? 'http://localhost:8080'
const USERNAME = process.env.SEED_SUPERADMIN_USERNAME
const PASSWORD = process.env.SEED_SUPERADMIN_PASSWORD

const log = (msg) => console.log(`[seed] ${msg}`)

// The script's output is passed through, and a failure stops the bootstrap.
function runScript(name) {
  execFileSync('node', [`/app/dist/scripts/${name}.js`], {
    stdio: 'inherit',
    cwd: '/app',
  })
}

function main() {
  if (!USERNAME || !PASSWORD) {
    throw new Error(
      'SEED_SUPERADMIN_USERNAME and SEED_SUPERADMIN_PASSWORD must be set.',
    )
  }

  log('Checking the seed files...')
  runScript('seed-pull')
  log('Creating the System organization and superadmin (skipped if present)...')
  runScript('seed-superadmin')
  log('Applying the bundled taxonomy (skipped if it is already the active one)...')
  runScript('apply-taxonomy')
  log('Seeding the content...')
  runScript('seed-content')

  log('')
  log(`Sign in at ${ADMIN_URL} with "${USERNAME}".`)
  log('A new account is asked to set its own password on first sign-in.')
}

try {
  main()
} catch (err) {
  console.error(`[seed] Stopped: ${err.message}`)
  process.exitCode = 1
}
