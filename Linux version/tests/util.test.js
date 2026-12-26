'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { resolveInside, normalizeBaseURL, htmlToText, stripAnsi, formatError } = require('../src/main/util');

test('resolveInside keeps paths inside workspace and rejects escapes', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-util-'));
  try {
    assert.equal(resolveInside(root, 'a/b.txt'), path.join(fs.realpathSync(root), 'a', 'b.txt'));
    assert.throws(() => resolveInside(root, '../outside.txt'), /вне рабочей папки/);
    assert.throws(() => resolveInside(root, '/etc/passwd'), /вне рабочей папки/);
    assert.equal(resolveInside(root, '/tmp/melon-outside.txt', true), path.join(fs.realpathSync('/tmp'), 'melon-outside.txt'));
    fs.symlinkSync('/etc', path.join(root, 'etc-link'));
    assert.throws(() => resolveInside(root, 'etc-link/hosts'), /вне рабочей папки/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('normalizeBaseURL validates and normalizes URLs', () => {
  assert.equal(normalizeBaseURL('https://api.melon.su/v1/'), 'https://api.melon.su/v1');
  assert.equal(normalizeBaseURL('api.melon.su/v1'), 'https://api.melon.su/v1');
  assert.throws(() => normalizeBaseURL(''), /Пустой Base URL/);
  assert.throws(() => normalizeBaseURL('ftp://example.com'), /https/);
});

test('htmlToText strips scripts and decodes entities', () => {
  const text = htmlToText('<html><script>x()</script><style>a{}</style><body><h1>Hello &amp; world</h1><p>Line</p></body></html>');
  assert.match(text, /Hello & world/);
  assert.match(text, /Line/);
  assert.doesNotMatch(text, /x\(\)/);
});

test('stripAnsi removes terminal escapes', () => {
  assert.equal(stripAnsi('\u001B[31mred\u001B[0m\r\nnext'), 'red\nnext');
});

test('formatError handles strings and objects', () => {
  assert.equal(formatError(new Error('boom')), 'boom');
  assert.equal(formatError('plain'), 'plain');
});
