'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { Store } = require('../src/main/store');
const { AccountService, pbkdf2Hex, parseSetCookies, parseUser, parseBonus } = require('../src/main/account');

function startServer(handler) {
  return new Promise((resolve) => {
    const server = http.createServer(handler);
    server.listen(0, '127.0.0.1', () => resolve({ server, port: server.address().port }));
  });
}

test('Melon Shield PBKDF2 proof is 64 hex chars and action-bound', () => {
  const a = pbkdf2Hex('challenge-id', 'login');
  const b = pbkdf2Hex('challenge-id', 'bonus_checkin');
  assert.match(a, /^[0-9a-f]{64}$/);
  assert.notEqual(a, b);
});

test('Set-Cookie parsing handles multiple cookies and max-age removal', () => {
  const cookies = parseSetCookies('new_api_refresh=abc123; Path=/; HttpOnly, theme=dark; Max-Age=3600');
  assert.equal(cookies.length, 2);
  assert.equal(cookies[0].name, 'new_api_refresh');
  assert.equal(cookies[0].value, 'abc123');
  assert.equal(cookies[1].name, 'theme');
  const removed = parseSetCookies('session=; Max-Age=0');
  assert.equal(removed[0].remove, true);
});

test('Account parsers map user and bonus fields', () => {
  const user = parseUser({ id: 7, username: 'ivan', display_name: 'Ivan', email: 'i@melon.su', role: 1, quota: 100, used_quota: 20 });
  assert.equal(user.id, 7);
  assert.equal(user.displayName, 'Ivan');
  assert.equal(user.email, 'i@melon.su');
  const bonus = parseBonus({
    group: 'bonus', unlimited: false, limit: 30000000, used: 100, remaining: 29999900,
    checked_in: true, models: ['m1'], rank_name: 'Free', rank_number: 1, days_active: 3,
    key: { id: 9, status: 1, name: 'Bonus', masked_key: 'sk-…' },
    next_rank: { name: 'Free+', min_days: 7, min_referrals: 1 }
  });
  assert.equal(bonus.limit, 30000000);
  assert.equal(bonus.remaining, 29999900);
  assert.equal(bonus.checkedIn, true);
  assert.deepEqual(bonus.models, ['m1']);
  assert.equal(bonus.key.id, 9);
  assert.equal(bonus.nextRank.name, 'Free+');
});

test('AccountService signs in via email OTP against a mock server', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-account-'));
  const requests = [];
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      const parsed = body ? JSON.parse(body) : {};
      requests.push({ method: req.method, url: req.url, body: parsed, headers: req.headers });
      res.setHeader('Content-Type', 'application/json');
      if (req.url === '/api/status') {
        res.end(JSON.stringify({ success: true, data: { melon_shield: false } }));
      } else if (req.url === '/api/user/email-otp/start') {
        assert.equal(parsed.email, 'tester@melon.su');
        assert.equal(parsed.purpose, 'login');
        res.end(JSON.stringify({ success: true, data: { challenge_id: 'ch-1', resend_after: 30, expires_in: 300 } }));
      } else if (req.url === '/api/user/email-otp/verify') {
        assert.equal(parsed.challenge_id, 'ch-1');
        assert.equal(parsed.code, '123456');
        res.setHeader('Set-Cookie', 'new_api_refresh=refresh-token; Path=/; HttpOnly');
        res.end(JSON.stringify({
          success: true,
          data: {
            access_token: 'access-token',
            access_expires_at: Math.floor(Date.now() / 1000) + 3600,
            user: { id: 5, username: 'tester', display_name: 'Tester', email: 'tester@melon.su' }
          }
        }));
      } else if (req.url === '/api/user/self') {
        assert.equal(req.headers.authorization, 'Bearer access-token');
        res.end(JSON.stringify({ success: true, data: { id: 5, username: 'tester', display_name: 'Tester', email: 'tester@melon.su' } }));
      } else if (req.url === '/api/token/bonus') {
        res.end(JSON.stringify({ success: true, data: { group: 'bonus', limit: 1000, used: 10, remaining: 990, checked_in: false } }));
      } else {
        res.statusCode = 404;
        res.end(JSON.stringify({ success: false, message: 'not found' }));
      }
    });
  });
  try {
    const store = new Store({ home });
    store.load();
    const account = new AccountService(store);
    const base = `http://127.0.0.1:${port}/v1`;
    const challenge = await account.startEmailOTP('tester@melon.su', base);
    assert.equal(challenge.challengeID, 'ch-1');
    assert.equal(requests[0].headers.origin, 'https://melon.su');
    const outcome = await account.verifyEmailOTP('ch-1', '123-456', base);
    assert.equal(outcome.outcome, 'signedIn');
    assert.equal(outcome.session.user.email, 'tester@melon.su');
    assert.equal(outcome.session.refreshToken, 'refresh-token');
    assert.equal(store.state.account.user.id, 5);
    const mode = fs.statSync(store.accountFile).mode & 0o777;
    assert.equal(mode, 0o600);
    const session = await account.fetchAccount(base);
    assert.equal(session.bonus.remaining, 990);
    const restored = new AccountService(store);
    const saved = restored.restore();
    assert.equal(saved.user.email, 'tester@melon.su');
    assert.equal(saved.cookies.new_api_refresh, 'refresh-token');
  } finally {
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
  }
});
