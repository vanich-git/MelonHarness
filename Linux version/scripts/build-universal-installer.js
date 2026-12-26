#!/usr/bin/env node
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const outDir = path.resolve(process.argv[2] || process.env.MELON_LINUX_OUT || path.join(ROOT, 'dist'));
const version = process.argv[3] || require(path.join(ROOT, 'package.json')).version;
const githubRepo = process.env.MELON_GITHUB_REPO || 'vanich-git/MelonHarness';
const baseURL = (process.argv[4] || process.env.MELON_UPDATE_BASE_URL || `https://github.com/${githubRepo}/releases/download/v${version}`).replace(/\/+$/, '');
const templateFile = path.join(__dirname, 'universal-installer.template.sh');

const ARCHS = ['x64', 'arm64', 'armv7l'];

function sha256(buffer) {
  return crypto.createHash('sha256').update(buffer).digest('hex');
}

function fileInfo(file) {
  const buffer = fs.readFileSync(file);
  return { file, name: path.basename(file), bytes: buffer.length, sha: sha256(buffer) };
}

function renderScript(info, embedded, payloadLine = 0) {
  let text = fs.readFileSync(templateFile, 'utf8');
  const values = {
    VERSION: version,
    BASE_URL: baseURL,
    EMBEDDED: embedded ? '1' : '0',
    PAYLOAD_LINE: String(payloadLine),
    SHA_X64: info.x64.sha,
    SHA_ARM64: info.arm64.sha,
    SHA_ARMV7L: info.armv7l.sha,
    SIZE_X64: String(info.x64.bytes),
    SIZE_ARM64: String(info.arm64.bytes),
    SIZE_ARMV7L: String(info.armv7l.bytes)
  };
  for (const [key, value] of Object.entries(values)) {
    text = text.split('@@' + key + '@@').join(value);
  }
  if (/@@[A-Z0-9_]+@@/.test(text)) throw new Error('Unresolved template placeholder remains');
  if (!text.endsWith('\n')) text += '\n';
  return text;
}

function writeSha256(file) {
  const digest = sha256(fs.readFileSync(file));
  fs.writeFileSync(file + '.sha256', `${digest}  ${path.basename(file)}\n`, 'utf8');
  return digest;
}

function main() {
  if (!fs.existsSync(outDir)) throw new Error(`Output directory not found: ${outDir}`);
  if (!fs.existsSync(templateFile)) throw new Error(`Template not found: ${templateFile}`);
  const info = {};
  const missing = [];
  for (const arch of ARCHS) {
    const file = path.join(outDir, `MelonHarness-${version}-linux-${arch}.tar.gz`);
    if (!fs.existsSync(file)) missing.push(path.basename(file));
    else info[arch] = fileInfo(file);
  }
  if (missing.length) {
    throw new Error(`Для универсального установщика нужны архивы всех архитектур. Не найдены: ${missing.join(', ')}`);
  }

  // Small online installer: downloads the archive for the detected architecture.
  const onlineName = `MelonHarness-${version}-linux-installer.sh`;
  const onlinePath = path.join(outDir, onlineName);
  const onlineScript = renderScript(info, false);
  fs.writeFileSync(onlinePath, onlineScript, { encoding: 'utf8', mode: 0o755 });
  fs.chmodSync(onlinePath, 0o755);
  const onlineSha = writeSha256(onlinePath);

  // Self-contained offline installer: shell header + tar.gz payload containing all
  // three architecture archives, so one file installs on every supported Linux arch.
  const offlineName = `MelonHarness-${version}-linux-universal-installer.run`;
  const offlinePath = path.join(outDir, offlineName);
  const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-universal-'));
  const payloadPath = path.join(tempDir, 'payload.tar.gz');
  try {
    const tarArgs = ['-czf', payloadPath, '-C', outDir, ...ARCHS.map((arch) => `MelonHarness-${version}-linux-${arch}.tar.gz`)];
    const result = spawnSync('tar', tarArgs, { encoding: 'utf8' });
    if (result.error) throw new Error('tar: ' + result.error.message);
    if (result.status !== 0) throw new Error('tar failed: ' + String(result.stderr || result.stdout || '').trim());
    let header = renderScript(info, true, 0);
    const lineCount = (header.match(/\n/g) || []).length;
    const payloadLine = lineCount + 1;
    header = header.replace('MELON_PAYLOAD_LINE="0"', `MELON_PAYLOAD_LINE="${payloadLine}"`);
    if (!header.includes(`MELON_PAYLOAD_LINE="${payloadLine}"`)) throw new Error('Failed to set payload line');
    const payload = fs.readFileSync(payloadPath);
    const fd = fs.openSync(offlinePath, 'w', 0o755);
    try {
      fs.writeSync(fd, Buffer.from(header, 'utf8'));
      let offset = 0;
      while (offset < payload.length) {
        const written = fs.writeSync(fd, payload, offset, Math.min(1024 * 1024, payload.length - offset));
        offset += written;
      }
    } finally {
      fs.closeSync(fd);
    }
    fs.chmodSync(offlinePath, 0o755);
    const offlineSha = writeSha256(offlinePath);
    const offlineStat = fs.statSync(offlinePath);
    console.log(`Universal installer: ${offlinePath}`);
    console.log(`  size ${(offlineStat.size / 1024 / 1024).toFixed(1)} MB · sha256 ${offlineSha}`);
    console.log(`Online installer: ${onlinePath}`);
    console.log(`  size ${fs.statSync(onlinePath).size} B · sha256 ${onlineSha}`);
    console.log(`Archives: ${ARCHS.map((arch) => `${arch} (${(info[arch].bytes / 1024 / 1024).toFixed(1)} MB, ${info[arch].sha.slice(0, 12)}…)`).join(', ')}`);
  } finally {
    fs.rmSync(tempDir, { recursive: true, force: true });
  }
}

try {
  main();
} catch (error) {
  console.error('build-universal-installer: ' + (error && error.message ? error.message : String(error)));
  process.exit(1);
}
