// Checks that the rebuilt better-sqlite3-multiple-ciphers works the way
// Granola's sqlite worker uses it: an encrypted database, updateHook() and the
// bytecode() virtual table. It also checks that every native method Granola's
// own JS wrapper calls exists in the binary, so a native change Granola adds
// later (and our patch lacks) fails here, not in the app. If this fails, the
// app would not start.
//
// granola-linux.sh runs it after every install. To check an existing install:
//
//   ELECTRON_RUN_AS_NODE=1 NODE_PATH=~/Applications/granola/resources/app.asar/node_modules \
//     ~/Applications/granola/electron scripts/smoke-test.js ~/Applications/granola
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');

const installDir = process.argv[2];
if (!installDir) {
  console.error('usage: smoke-test.js <install-dir>');
  process.exit(2);
}

const lib = path.join(path.resolve(installDir),
  'resources/app.asar.unpacked/node_modules/better-sqlite3-multiple-ciphers/lib');
const Database = require(path.join(lib, 'index.js'));
const { cppdb } = require(path.join(lib, 'util.js'));

// Every `this[cppdb].name` in Granola's wrapper is a call into the native
// Database object (or one of its getters).
function nativeNamesUsedBy(dir) {
  const names = new Set();
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      for (const n of nativeNamesUsedBy(file)) names.add(n);
    } else if (entry.name.endsWith('.js')) {
      for (const m of fs.readFileSync(file, 'utf8').matchAll(/this\[cppdb\]\.([A-Za-z_$][\w$]*)/g)) {
        names.add(m[1]);
      }
    }
  }
  return names;
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'granola-smoke-'));
try {
  const db = new Database(path.join(tmp, 'smoke.db'));

  const used = nativeNamesUsedBy(lib);
  const missing = [...used].filter((name) => !(name in db[cppdb]));
  if (used.size === 0) {
    throw new Error("found no native calls in Granola's wrapper; the check itself needs updating");
  }
  if (missing.length) {
    throw new Error(`Granola's JS calls native methods the rebuilt module lacks: ${missing.join(', ')}. `
      + 'Port them into patches/better-sqlite3-multiple-ciphers.patch (see "Maintaining" in README.md)');
  }

  // Same cipher choice and key format as Granola's sqlite worker.
  const cipher = db.pragma('mc_aes_info', { simple: true }) === 'hardware' ? 'aegis' : 'chacha20';
  db.pragma(`cipher = '${cipher}'`);
  db.pragma(`key = "raw:hex:${'ab'.repeat(32)}"`);
  db.pragma('journal_mode = WAL');
  db.exec('CREATE TABLE t(a)');

  const events = [];
  db.updateHook((op, schema, table, rowid) => events.push([op, schema, table, rowid].join(':')));
  db.prepare('INSERT INTO t VALUES (1)').run();
  db.prepare('UPDATE t SET a = 2 WHERE a = 1').run();

  if (db.prepare('SELECT count(*) c FROM t').get().c !== 1) {
    throw new Error('insert failed');
  }
  if (events.join() !== 'insert:main:t:1,update:main:t:1') {
    throw new Error(`updateHook reported ${JSON.stringify(events)}`);
  }
  if (!(db.prepare("SELECT count(*) c FROM bytecode('SELECT 1')").get().c > 0)) {
    throw new Error('the bytecode() virtual table is missing');
  }
  db.close();
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
