#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const outDir = path.resolve(process.argv[2] || 'dist');
const version = process.argv[3];
const githubRepo = process.env.MELON_GITHUB_REPO || 'vanich-git/MelonHarness';
const baseURL = (process.argv[4] || `https://github.com/${githubRepo}/releases/download/v${version}`).replace(/\/+$/, '');
if (!version) {
  console.error('usage: make-linux-manifest.js <distDir> <version> [baseURL]');
  process.exit(2);
}

const ARCH_ALIASES = {
  x64: ['x64', 'x86_64', 'amd64'],
  arm64: ['arm64', 'aarch64'],
  armv7l: ['armv7l', 'armhf']
};
const EXT_RE = /(tar\.gz|AppImage|deb)$/i;

function sha256(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function archForSuffix(suffix) {
  for (const [arch, aliases] of Object.entries(ARCH_ALIASES)) {
    if (aliases.includes(suffix)) return arch;
  }
  return null;
}

function normalizeArtifacts() {
  const files = fs.readdirSync(outDir);
  const prefix = `MelonHarness-${version}-linux-`;
  const artifacts = [];
  for (const file of files) {
    if (!file.startsWith(prefix)) continue;
    if (file.endsWith('.sha256')) continue;
    const extMatch = file.match(EXT_RE);
    if (!extMatch) continue;
    const ext = extMatch[1] === 'AppImage' ? 'AppImage' : (extMatch[1].toLowerCase() === 'deb' ? 'deb' : 'tar.gz');
    const suffix = file.slice(prefix.length, file.length - extMatch[0].length).replace(/\.$/, '');
    const arch = archForSuffix(suffix);
    if (!arch) continue;
    const normalizedName = `MelonHarness-${version}-linux-${arch}.${ext}`;
    const oldPath = path.join(outDir, file);
    const newPath = path.join(outDir, normalizedName);
    if (oldPath !== newPath) {
      if (fs.existsSync(newPath)) fs.rmSync(newPath, { force: true });
      fs.renameSync(oldPath, newPath);
    }
    artifacts.push({ arch, ext, name: normalizedName, path: newPath });
  }
  return artifacts;
}

const artifacts = normalizeArtifacts();
if (!artifacts.length) {
  console.error(`No Linux artifacts for version ${version} found in ${outDir}`);
  process.exit(1);
}

for (const artifact of artifacts) {
  const hashFile = artifact.path + '.sha256';
  const digest = sha256(artifact.path);
  fs.writeFileSync(hashFile, `${digest}  ${artifact.name}\n`, 'utf8');
  artifact.sha256 = digest;
  artifact.size = fs.statSync(artifact.path).size;
}

const byArch = {};
for (const artifact of artifacts) {
  if (!byArch[artifact.arch]) byArch[artifact.arch] = {};
  byArch[artifact.arch][artifact.ext] = artifact;
}
const assets = {};
for (const [arch, formats] of Object.entries(byArch)) {
  const preferred = formats.AppImage || formats['tar.gz'] || formats.deb;
  if (!preferred) continue;
  assets[arch] = {
    url: `${baseURL}/${preferred.name}`,
    sha256: preferred.sha256,
    size: preferred.size,
    format: preferred.ext
  };
  if (formats['tar.gz'] && preferred.ext !== 'tar.gz') {
    const tgz = formats['tar.gz'];
    assets[arch].tarGz = {
      url: `${baseURL}/${tgz.name}`,
      sha256: tgz.sha256,
      size: tgz.size,
      format: 'tar.gz'
    };
  }
}

let manifest = {
  schema: 1,
  version,
  notes: process.env.MELON_RELEASE_NOTES || `Melon Harness ${version} для Linux (x64, arm64, armv7l)`,
  publishedAt: new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),
  assets
};

function stableStringify(value) {
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  if (Array.isArray(value)) return '[' + value.map((item) => stableStringify(item)).join(',') + ']';
  const keys = Object.keys(value).filter((key) => value[key] !== undefined).sort();
  return '{' + keys.map((key) => JSON.stringify(key) + ':' + stableStringify(value[key])).join(',') + '}';
}

const keyPath = process.env.MELON_MANIFEST_SIGNING_KEY || path.join(__dirname, 'linux-manifest-signing-key.pem');
const privateKeyPem = process.env.MELON_MANIFEST_PRIVATE_KEY || (fs.existsSync(keyPath) ? fs.readFileSync(keyPath, 'utf8') : '');
if (privateKeyPem) {
  const unsigned = { ...manifest };
  delete unsigned.signature;
  const signature = crypto.sign(null, Buffer.from(stableStringify(unsigned), 'utf8'), crypto.createPrivateKey(privateKeyPem));
  manifest = {
    ...manifest,
    signature: { algorithm: 'ed25519', keyId: 'melon-harness-1', value: signature.toString('base64') }
  };
} else {
  console.warn('Внимание: ключ подписи манифеста не найден — latest-linux.json будет без Ed25519-подписи.');
}
fs.writeFileSync(path.join(outDir, 'latest-linux.json'), JSON.stringify(manifest, null, 2) + '\n', 'utf8');

console.log(`Manifest: ${path.join(outDir, 'latest-linux.json')}`);
console.log(`Version: ${version} · ${Object.keys(assets).join(', ')}`);
for (const artifact of artifacts.sort((a, b) => a.name.localeCompare(b.name))) {
  console.log(`- ${artifact.name} · ${(artifact.size / 1024 / 1024).toFixed(1)} MB · sha256 ${artifact.sha256.slice(0, 16)}…`);
}
