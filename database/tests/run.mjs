import { spawn, spawnSync } from 'node:child_process';
import { readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const root = fileURLToPath(new URL('../', import.meta.url));
const schemaPath = 'SET search_path=wm_test,waremap,pg_catalog;';
if (!process.env.PGDATABASE || !/^wm_test_[a-z0-9_]+$/.test(process.env.PGDATABASE)) {
  throw Error('Set PGDATABASE to a new, empty database named wm_test_…');
}
const base = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'];
function call(args, options = {}) {
  const result = spawnSync('psql', [...base, ...args], { encoding: 'utf8', ...options });
  if (result.error || result.status !== 0) throw Error(result.error?.message ?? result.stderr);
  return result.stdout.trim();
}
function sql(command) { return call(['-c', schemaPath + command]); }
function file(filename, { singleTransaction = false } = {}) {
  return call([...(singleTransaction ? ['--single-transaction'] : []), '-f', filename]);
}
function assert(value, message) { if (!value) throw Error(message); }

const clients = new Set();
function session(name) {
  const child = spawn('psql', base, { env: { ...process.env, PGAPPNAME: name }, stdio: 'pipe' });
  clients.add(child);
  let output = '', err = '';
  child.stdout.on('data', data => { output += data; });
  child.stderr.on('data', data => { err += data; });
  const done = new Promise((resolve, reject) => {
    child.on('error', reject);
    child.on('exit', code => { clients.delete(child); resolve({ code, err, output }); });
  });
  child.stdin.write(schemaPath + "\nSET statement_timeout='20s';\n");
  return { child, done, text: () => output, error: () => err };
}
async function until(predicate, msg) {
  for (let n = 0; n < 100; n++) {
    if (predicate()) return;
    await delay(80);
  }
  throw Error(msg);
}
// Keep the winning transaction uncommitted. Check that PostgreSQL reports the second
// backend actually waiting for a lock before allowing the winner to commit.
async function race(name, first, second, expected) {
  const a = session(name + '_a'), b = session(name + '_b');
  try {
    a.child.stdin.write('BEGIN;\n' + first + ";\n\\echo WINNER_READY\n");
    await until(() => a.text().includes('WINNER_READY') || a.error(), 'Winner did not become ready');
    assert(!a.error(), a.error());
    b.child.stdin.end(second + ';\n');
    await until(() => sql("SELECT EXISTS(SELECT FROM pg_stat_activity WHERE datname=current_database() AND application_name='" + name + "_b' AND wait_event_type='Lock')") === 't',
      'Second session did not wait on a PostgreSQL lock: ' + b.error());
    a.child.stdin.end('COMMIT;\n');
    const [one,two] = await Promise.all([a.done,b.done]);
    assert(one.code === 0, one.err);
    if (expected.error) assert(two.code !== 0 && two.err.includes(expected.error), two.err || 'Expected rejection');
    else assert(two.code === 0 && two.output.includes(expected.result), two.err || two.output);
  } finally {
    for (const child of [a.child,b.child]) if (clients.has(child)) child.kill();
  }
}

async function main() {
  const preMigrated = process.argv.includes('--pre-migrated');
  assert(sql("SELECT to_regnamespace('wm_test') IS NULL") === 't', 'Use a fresh test database');
  assert(sql("SELECT to_regnamespace('waremap') IS NOT NULL") === (preMigrated ? 't' : 'f'),
    preMigrated ? 'Apply the migrations to the test database first' : 'Use an empty test database');
  console.log('PostgreSQL ' + sql('SHOW server_version'));
  if (!preMigrated) {
    for (const migration of readdirSync(path.join(root,'migrations')).filter(n=>n.endsWith('.sql')).sort()) {
      file(path.join(root,'migrations',migration), { singleTransaction: true });
      console.log('Applied ' + migration);
    }
  }
  assert(sql("SELECT count(*) FROM pg_tables WHERE schemaname='waremap'") === '37', 'Expected 37 domain tables');
  file(path.join(root,'tests','fixtures.sql'));
  file(path.join(root,'tests','acceptance.sql'));
  sql('SELECT ac01()'); console.log('PASS AC-01  Site roles, cross-organization FK, revocation');
  sql('SELECT ac02_setup()');
  await race('opening',"SELECT opening('ac02','first',10)","SELECT opening('ac02','renamed',10)",{ error:'already posted' });
  sql('SELECT ac02_check()'); console.log('PASS AC-02  Atomic opening, replay, concurrent posting and renamed file');
  sql('SELECT ac03()'); console.log('PASS AC-03  Receipt 9/10, full slot, putaway, close, issue 3 and net 6');
  sql('SELECT ac04_setup()');
  await race('putaway',"SELECT put('ac04','first','first_box','Amain','race1',plan(1))","SELECT put('ac04','second','second_box','Amain','race2',plan(1))->>'result'",{ result:'NO_FIT' });
  sql('SELECT ac04_check()'); console.log('PASS AC-04  Concurrent slot use, loose stock plus carton, stale onsite inspection');
  sql('SELECT ac05()'); console.log('PASS AC-05  Count revision, reservations and positive adjustment fit');
  sql('SELECT ac06()'); console.log('PASS AC-06  Pack 12+8, release, replace label, dispatch once');
  sql('SELECT ac07()'); console.log('PASS AC-07  Unknown/wrong lots, immutable count and verification replay');
  sql('SELECT ac08()'); console.log('PASS AC-08  Receive 12 then 7, shortage approval and close');
  sql("SELECT ac08('ac09')");
  const late = key => "SELECT receive_correction(ref('ac09','dest'),exception_id('ac09','small','SHORT'),'" + key + "',1,'late arrival')";
  await race('late',late('late-a'),late('late-b'),{ error:'remaining allowance' });
  sql('SELECT ac09_check()'); console.log('PASS AC-09  Competing late receipts and acceptance of isolated excess');
  file(path.join(root,'tests','integrity.sql'));
  console.log('PASS additional integrity, empty carton/shell and backend grants');
  sql(`SELECT ok(NOT EXISTS (SELECT FROM stock_buckets b WHERE b.balance_units <>
    (SELECT coalesce(sum(CASE WHEN m.to_bucket_id=b.id THEN m.qty ELSE -m.qty END),0) FROM inventory_movements m
     WHERE b.id IN (m.from_bucket_id,m.to_bucket_id))), 'All balances match ledger');
    SELECT ok(NOT EXISTS (SELECT FROM stock_buckets b WHERE b.kind='SLOT' AND (b.balance_units<>(SELECT coalesce(sum(g.present_qty),0)
      FROM storage_groups g WHERE g.slot_bucket_id=b.id AND g.status='ACTIVE') OR b.reserved_qty<>(SELECT coalesce(sum(h.qty),0)
      FROM stock_holds h JOIN storage_groups g ON g.id=h.storage_group_id WHERE g.slot_bucket_id=b.id AND h.status='ACTIVE'))),'All slot groups and holds reconcile');`);
  console.log('PASS reconciliation across all test organizations');
}
try { await main(); } catch (error) {
  console.error(error.message);
  process.exitCode = 1;
} finally {
  for (const child of clients) child.kill();
}
