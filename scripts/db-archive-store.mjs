/**
 * The private bucket's side of the database backups, for backup-db.sh and
 * restore-db.sh. Runs inside the api image (the db-store service), which has
 * Node and aws4fetch; it touches no database.
 *
 *   put <archive> <keep>   upload, check it arrived, then remove this series'
 *                          archives past the newest <keep>
 *   list                   every archive under backup/db/
 *   get <archive>          download into the folder, checked against its hash
 *
 * Exit 3: no R2_* key is set, so there is no bucket. Any other failure is 1.
 *
 * It streams (an archive is over 100 MB and the server is small), where the
 * api's own ObjectStore reads a whole file into memory. It uses nothing from
 * the api's build but the aws4fetch package, so backups keep working when the
 * api is rolled back to an older image.
 *
 * backup/ also holds learning content's bundle (backup/v1/), which a seed
 * needs. Only backup/db/ is listed here, and only names backup-db.sh makes are
 * ever removed.
 */
import { createHash } from 'node:crypto'
import { createReadStream, createWriteStream, existsSync } from 'node:fs'
import { rename, rm, stat } from 'node:fs/promises'
import http from 'node:http'
import https from 'node:https'
import { createRequire } from 'node:module'
import { Transform } from 'node:stream'
import { pipeline } from 'node:stream/promises'

process.umask(0o077)

const { AwsClient } = createRequire('/app/package.json')('aws4fetch')

const FOLDER = '/backups'
const PREFIX = 'backup/db/'
const NAME = /^((?:server|local)-[A-Za-z0-9_-]+)-\d{8}-\d{6}Z\.archive\.gz$/
// The most one PUT may carry, on R2 as on S3.
const MOST_BYTES = 5 * 1024 ** 3
// With nothing moving on the line for this long, give up.
const IDLE_MS = 60_000

const log = (line) => console.log(line)
const megabytes = (bytes) => `${(bytes / 1048576).toFixed(1)} MB`

function bucketConfig() {
  const get = (key) => process.env[key]?.trim() ?? ''
  const account = get('R2_ACCOUNT_ID')
  const config = {
    endpoint: (get('R2_ENDPOINT') || (account && `https://${account}.r2.cloudflarestorage.com`)).replace(/\/+$/, ''),
    accessKeyId: get('R2_ACCESS_KEY_ID'),
    secretAccessKey: get('R2_SECRET_ACCESS_KEY'),
    bucket: get('R2_BUCKET'),
  }
  const missing = [
    !config.endpoint && 'R2_ACCOUNT_ID',
    !config.accessKeyId && 'R2_ACCESS_KEY_ID',
    !config.secretAccessKey && 'R2_SECRET_ACCESS_KEY',
    !config.bucket && 'R2_BUCKET',
  ].filter(Boolean)
  // R2_BUCKET alone is a template's default, not a bucket set up.
  if (!config.accessKeyId && !config.secretAccessKey && !config.endpoint) return null
  if (missing.length) throw new Error(`The bucket is half set up: ${missing.join(', ')} is not set.`)
  return config
}

const config = bucketConfig()
if (!config) {
  log('  No bucket: the R2_* keys are not set.')
  process.exit(3)
}
const onR2 = /\.r2\.cloudflarestorage\.com$/i.test(new URL(config.endpoint).hostname)
const client = new AwsClient({ ...config, service: 's3', region: 'auto' })
const address = (key = '') =>
  `${config.endpoint}/${encodeURIComponent(config.bucket)}${key ? `/${key}` : ''}`

/** One signed request; `body` is a stream with its length in the headers. */
async function send(method, url, headers = {}, body = null) {
  const signed = await client.sign(url, {
    method,
    headers: body ? headers : { 'Accept-Encoding': 'identity', ...headers },
  })
  const target = new URL(signed.url)
  return new Promise((resolve, reject) => {
    const req = (target.protocol === 'http:' ? http : https).request(
      target,
      {
        method,
        headers: {
          ...Object.fromEntries(signed.headers),
          ...(body ? { 'content-length': body.bytes } : {}),
        },
      },
      resolve,
    )
    req.setTimeout(IDLE_MS, () => req.destroy(new Error('The bucket stopped answering.')))
    req.on('error', reject)
    if (body) pipeline(body.stream, req).catch(reject)
    else req.end()
  })
}

async function text(res) {
  let out = ''
  for await (const chunk of res) out += chunk
  return out
}

async function refuse(what, res) {
  const code = /<Code>([^<]+)<\/Code>/.exec(await text(res))?.[1]
  throw new Error(`The bucket refused ${what}: ${res.statusCode}${code ? ` ${code}` : ''}`)
}

async function list(prefix = PREFIX) {
  // A thousand keys at most, the oldest first. Were there ever more, a prune
  // would only remove old ones, and the rest at the next backup.
  const res = await send('GET', `${address()}?list-type=2&prefix=${encodeURIComponent(prefix)}`)
  if (res.statusCode !== 200) await refuse('the list', res)
  return [...(await text(res)).matchAll(/<Contents>(.*?)<\/Contents>/gs)]
    .map(([, item]) => ({
      name: (/<Key>([^<]+)<\/Key>/.exec(item)?.[1] ?? '').slice(PREFIX.length),
      bytes: Number(/<Size>(\d+)<\/Size>/.exec(item)?.[1]),
    }))
    .filter((file) => NAME.test(file.name))
    .sort((a, b) => (a.name < b.name ? -1 : 1))
}

async function put(name, keep) {
  const file = `${FOLDER}/${name}`
  const { size } = await stat(file)
  if (size > MOST_BYTES) throw new Error('The archive is over 5 GB, more than one upload may carry.')
  const hash = createHash('sha256')
  for await (const chunk of createReadStream(file)) hash.update(chunk)
  const sha256 = hash.digest('hex')

  // A stand-in's bucket is made here; R2's is the owner's.
  if (!onR2) {
    const made = await send('PUT', address())
    if (made.statusCode >= 300 && made.statusCode !== 409) await refuse('making the bucket', made)
    made.resume()
  }
  log(`  To ${PREFIX}${name} in the bucket ${config.bucket}${onR2 ? ' on R2' : ` at ${config.endpoint}`}`)
  const res = await send(
    'PUT',
    address(PREFIX + name),
    {
      'content-type': 'application/gzip',
      'if-none-match': '*',
      // The bucket checks the bytes against it.
      'x-amz-content-sha256': sha256,
      'x-amz-meta-sha256': sha256,
    },
    { stream: createReadStream(file), bytes: size },
  )
  if (res.statusCode === 412) throw new Error(`${name} is already in the bucket, and nothing there is overwritten.`)
  if (res.statusCode !== 200) await refuse('the archive', res)
  res.resume()

  // Nothing older goes until the new one is seen there, whole.
  const series = NAME.exec(name)[1]
  const there = (await list(`${PREFIX}${series}-`)).filter((f) => NAME.exec(f.name)[1] === series)
  if (there.find((f) => f.name === name)?.bytes !== size)
    throw new Error('The archive is not in the bucket at its full size. No older one was removed.')
  for (const old of there.slice(0, -keep)) {
    const gone = await send('DELETE', address(PREFIX + old.name))
    if (gone.statusCode >= 300 && gone.statusCode !== 404) await refuse(`removing ${old.name}`, gone)
    gone.resume()
    log(`  Removed ${old.name} from the bucket, past the last ${keep}.`)
  }
}

async function get(name) {
  const file = `${FOLDER}/${name}`
  if (existsSync(file)) throw new Error(`${name} is already in the folder.`)
  const res = await send('GET', address(PREFIX + name))
  if (res.statusCode === 404) throw new Error(`${name} is not in the bucket.`)
  if (res.statusCode !== 200) await refuse('the download', res)
  const hash = createHash('sha256')
  const partial = `${file}.partial`
  try {
    await pipeline(
      res,
      new Transform({
        transform(chunk, _encoding, done) {
          hash.update(chunk)
          done(null, chunk)
        },
      }),
      createWriteStream(partial),
    )
    if (hash.digest('hex') !== res.headers['x-amz-meta-sha256'])
      throw new Error('What came down is not what was uploaded, so it was not kept.')
    await rename(partial, file)
  } finally {
    await rm(partial, { force: true })
  }
  log(`  ${name}  ${megabytes((await stat(file)).size)}`)
}

const [command, name, keep] = process.argv.slice(2)
try {
  if (command !== 'list' && !NAME.test(name ?? '')) throw new Error(`Not an archive's name: ${name}`)
  if (command === 'put') {
    if (!(Number(keep) >= 1)) throw new Error('How many to keep must be 1 or more.')
    await put(name, Number(keep))
  } else if (command === 'get') await get(name)
  else if (command === 'list') {
    const files = await list()
    for (const file of files) log(`  ${file.name}  ${megabytes(file.bytes)}`)
    if (!files.length) log('  none')
  } else throw new Error(`Unknown command '${command}'.`)
} catch (error) {
  console.error(`✗ ${error.message}`)
  process.exitCode = 1
}
