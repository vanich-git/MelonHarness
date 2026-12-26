'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { RunManager, suggestRunCommand, detectLocalURL, sanitizeRunOutput } = require('../src/main/run');

function waitFor(predicate, timeoutMs = 5000) {
  return new Promise((resolve, reject) => {
    const start = Date.now();
    const timer = setInterval(() => {
      let ok = false;
      try { ok = !!predicate(); } catch {}
      if (ok) { clearInterval(timer); resolve(true); return; }
      if (Date.now() - start > timeoutMs) { clearInterval(timer); reject(new Error('timeout')); }
    }, 30);
  });
}

test('RunManager streams output, detects local URL and stops a running process', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-run-'));
  const outputs = [];
  const urls = [];
  const states = [];
  const run = new RunManager({ onOutput: (chunk) => outputs.push(chunk), onState: (status) => states.push(status), onURL: (url) => urls.push(url) });
  try {
    const status = run.start("printf 'listening http://0.0.0.0:4321/\\n'; sleep 20", dir, { projectName: 'Demo' });
    assert.equal(status.running, true);
    assert.equal(status.projectName, 'Demo');
    await waitFor(() => urls.length > 0 && run.output.includes('listening'));
    assert.equal(urls[0], 'http://localhost:4321/');
    assert.equal(run.status().detectedURL, 'http://localhost:4321/');
    assert.ok(outputs.length > 0);
    assert.ok(states.some((s) => s.running === true));
    run.stop();
    await waitFor(() => !run.running, 4000);
    const final = run.status();
    assert.equal(final.running, false);
    assert.match(final.output, /остановка процесса/);
    assert.ok(states.some((s) => s.running === false));
  } finally {
    run.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('RunManager validates command/workspace and detects URLs', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-run-validate-'));
  const run = new RunManager();
  try {
    assert.throws(() => run.start('', dir), /команда/i);
    assert.throws(() => run.start('echo hi', path.join(dir, 'missing')), /не найдена/i);
    assert.equal(detectLocalURL('ready at http://127.0.0.1:3000/app.'), 'http://127.0.0.1:3000/app');
    assert.equal(detectLocalURL('http://[::1]:8080/'), 'http://localhost:8080/');
    assert.equal(detectLocalURL('no url here'), null);
    assert.equal(sanitizeRunOutput('a\r\nb\rprogress'), 'a\nprogress');
  } finally {
    run.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('suggestRunCommand detects package scripts, package managers and common projects', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-run-suggest-'));
  try {
    const pkgDir = path.join(root, 'web');
    fs.mkdirSync(pkgDir);
    fs.writeFileSync(path.join(pkgDir, 'package.json'), JSON.stringify({ scripts: { dev: 'vite', start: 'node .' } }));
    assert.equal(suggestRunCommand(pkgDir), 'npm run dev');
    fs.writeFileSync(path.join(pkgDir, 'pnpm-lock.yaml'), 'lock');
    assert.equal(suggestRunCommand(pkgDir), 'pnpm dev');
    fs.rmSync(path.join(pkgDir, 'pnpm-lock.yaml'));
    fs.writeFileSync(path.join(pkgDir, 'yarn.lock'), 'lock');
    assert.equal(suggestRunCommand(pkgDir), 'yarn dev');

    const cargoDir = path.join(root, 'cargo');
    fs.mkdirSync(cargoDir);
    fs.writeFileSync(path.join(cargoDir, 'Cargo.toml'), '[package]');
    assert.equal(suggestRunCommand(cargoDir), 'cargo run');

    const staticDir = path.join(root, 'static');
    fs.mkdirSync(staticDir);
    fs.writeFileSync(path.join(staticDir, 'index.html'), '<html>');
    assert.equal(suggestRunCommand(staticDir), 'python3 -m http.server 8080');

    const emptyDir = path.join(root, 'empty');
    fs.mkdirSync(emptyDir);
    assert.equal(suggestRunCommand(emptyDir), '');
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});
