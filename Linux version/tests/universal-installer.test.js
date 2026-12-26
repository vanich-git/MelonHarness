'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const VERSION = require('../package.json').version;

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { encoding: 'utf8', ...options });
  if (result.error) throw result.error;
  return result;
}

function makeFakeArchive(distDir, arch) {
  const base = `MelonHarness-${VERSION}-linux-${arch}`;
  const srcName = `${base}-src`;
  const root = path.join(path.dirname(distDir), srcName);
  fs.rmSync(root, { recursive: true, force: true });
  fs.mkdirSync(path.join(root, 'resources', 'app', 'assets'), { recursive: true });
  const binary = path.join(root, 'melon-harness');
  fs.writeFileSync(binary, `#!/bin/sh\nprintf "MELON_FAKE_${arch}\\n"\n`, { mode: 0o755 });
  fs.chmodSync(binary, 0o755);
  fs.writeFileSync(path.join(root, 'resources', 'app', 'assets', 'icon.png'), Buffer.from([0x89, 0x50, 0x4e, 0x47]));
  const archive = path.join(distDir, `${base}.tar.gz`);
  const r = run('tar', ['-czf', archive, '-C', path.dirname(root), srcName]);
  assert.equal(r.status, 0, r.stderr);
  fs.rmSync(root, { recursive: true, force: true });
}

test('universal installer builder produces offline .run and online .sh that install and uninstall', () => {
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-universal-test-'));
  const dist = path.join(work, 'dist');
  fs.mkdirSync(dist);
  try {
    for (const arch of ['x64', 'arm64', 'armv7l']) makeFakeArchive(dist, arch);
    const build = run(process.execPath, [path.join(ROOT, 'scripts', 'build-universal-installer.js'), dist], { cwd: ROOT });
    assert.equal(build.status, 0, build.stderr || build.stdout);
    const offline = path.join(dist, `MelonHarness-${VERSION}-linux-universal-installer.run`);
    const online = path.join(dist, `MelonHarness-${VERSION}-linux-installer.sh`);
    assert.equal(fs.existsSync(offline), true);
    assert.equal(fs.existsSync(online), true);
    assert.equal(fs.statSync(offline).mode & 0o111, 0o111);
    assert.match(fs.readFileSync(online, 'utf8'), /MELON_EMBEDDED="0"/);
    assert.match(fs.readFileSync(offline, 'utf8').slice(0, 20000), /MELON_EMBEDDED="1"/);
    for (const file of [offline, online]) {
      const shaFile = file + '.sha256';
      assert.equal(fs.existsSync(shaFile), true);
      const listed = fs.readFileSync(shaFile, 'utf8').trim().split(/\s+/)[0];
      const actual = crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
      assert.equal(listed, actual);
    }

    const env = { ...process.env, MELON_INSTALLER_ALLOW_NON_LINUX: '1', TMPDIR: work };
    const version = run(offline, ['--version'], { env });
    assert.equal(version.status, 0, version.stderr);
    assert.match(version.stdout, new RegExp(VERSION.replace(/\./g, '\\.') + '$', 'm'));
    const help = run(offline, ['--help'], { env });
    assert.equal(help.status, 0, help.stderr);
    assert.match(help.stdout, /--system/);
    const check = run(offline, ['--arch', 'x64', '--check'], { env });
    assert.equal(check.status, 0, check.stderr);
    assert.match(check.stdout, /Архитектура: x64/);

    const home = path.join(work, 'home');
    const tmp = path.join(work, 'tmp');
    fs.mkdirSync(home);
    fs.mkdirSync(tmp);
    const install = run(offline, ['--arch', 'x64', '--no-desktop', '--no-link'], { env: { ...env, HOME: home, TMPDIR: tmp } });
    assert.equal(install.status, 0, install.stderr || install.stdout);
    const appDir = path.join(home, '.local', 'share', 'melon-harness');
    assert.equal(fs.existsSync(path.join(appDir, 'melon-harness')), true);
    assert.match(fs.readFileSync(path.join(appDir, '.melon-install'), 'utf8'), new RegExp(`ARCH=x64`));
    const packed = run(path.join(appDir, 'melon-harness'), [], { env });
    assert.equal(packed.status, 0, packed.stderr);
    assert.equal(packed.stdout.trim(), 'MELON_FAKE_x64');
    const uninstall = run(offline, ['--arch', 'x64', '--uninstall'], { env: { ...env, HOME: home, TMPDIR: tmp } });
    assert.equal(uninstall.status, 0, uninstall.stderr || uninstall.stdout);
    assert.equal(fs.existsSync(appDir), false);

    const custom = path.join(work, 'custom-app');
    const fromFile = run(offline, ['--arch', 'arm64', '--dir', custom, '--from-file', path.join(dist, `MelonHarness-${VERSION}-linux-arm64.tar.gz`), '--no-desktop', '--no-link'], { env: { ...env, HOME: home, TMPDIR: tmp } });
    assert.equal(fromFile.status, 0, fromFile.stderr || fromFile.stdout);
    assert.equal(fs.existsSync(path.join(custom, 'melon-harness')), true);
    assert.match(fs.readFileSync(path.join(custom, '.melon-install'), 'utf8'), /ARCH=arm64/);
    const removeCustom = run(offline, ['--arch', 'arm64', '--dir', custom, '--uninstall'], { env: { ...env, HOME: home, TMPDIR: tmp } });
    assert.equal(removeCustom.status, 0, removeCustom.stderr || removeCustom.stdout);
    assert.equal(fs.existsSync(custom), false);
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
});
