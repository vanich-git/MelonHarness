'use strict';

const crypto = require('crypto');
const { normalizeBaseURL, formatError } = require('./util');
const { APP_VERSION } = require('./store');

const REFRESH_COOKIE = 'new_api_refresh';
const SITE_ORIGIN = 'https://melon.su';
const USER_AGENT = `MelonHarness/${APP_VERSION} (Linux; +https://melon.su)`;

class AccountError extends Error {
  constructor(message, unauthorized = false) {
    super(message);
    this.name = 'AccountError';
    this.unauthorized = unauthorized;
  }
}

function siteOriginFromBase(baseURL) {
  const url = new URL(normalizeBaseURL(baseURL));
  return url.origin;
}

function pbkdf2Hex(id, action) {
  return crypto.pbkdf2Sync(String(id), 'melon-shield:' + action, 50000, 32, 'sha256').toString('hex');
}

function parseSetCookies(raw) {
  const result = [];
  if (!raw) return result;
  const normalized = String(raw).replace(/,(?=\s*[A-Za-z0-9_.-]+=)/g, '\n');
  for (const line of normalized.split(/\n+/)) {
    const segment = line.trim();
    if (!segment) continue;
    const parts = segment.split(';').map((p) => p.trim());
    const first = parts[0] || '';
    const eq = first.indexOf('=');
    if (eq <= 0) continue;
    const name = first.slice(0, eq).trim();
    if (!name || name.startsWith('$')) continue;
    let value = first.slice(eq + 1).trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) value = value.slice(1, -1);
    let remove = value === '';
    for (const attr of parts.slice(1)) {
      const lower = attr.toLowerCase();
      if (lower.startsWith('max-age=')) {
        const age = parseInt(lower.slice(8), 10);
        if (Number.isFinite(age) && age <= 0) remove = true;
      }
    }
    result.push({ name, value, remove });
  }
  return result;
}

function intValue(value) {
  if (value == null) return 0;
  if (typeof value === 'number') return Math.trunc(value);
  const parsed = parseInt(String(value), 10);
  return Number.isFinite(parsed) ? parsed : 0;
}

function boolValue(value) {
  if (typeof value === 'boolean') return value;
  if (typeof value === 'number') return value !== 0;
  if (typeof value === 'string') return ['true', '1', 'yes'].includes(value.toLowerCase());
  return false;
}

function parseUser(data) {
  const d = data || {};
  const username = String(d.username || '');
  const display = String(d.display_name || '');
  return {
    id: intValue(d.id),
    username,
    displayName: display || username,
    email: String(d.email || ''),
    role: intValue(d.role),
    group: String(d.group || ''),
    quota: intValue(d.quota),
    usedQuota: intValue(d.used_quota)
  };
}

function parseBonus(data) {
  const d = data || {};
  const key = d.key && typeof d.key === 'object' ? {
    id: intValue(d.key.id),
    status: intValue(d.key.status),
    name: String(d.key.name || 'Bonus'),
    maskedKey: d.key.masked_key || null
  } : null;
  const next = d.next_rank && typeof d.next_rank === 'object' ? {
    name: String(d.next_rank.name || ''),
    minDays: intValue(d.next_rank.min_days),
    minReferrals: intValue(d.next_rank.min_referrals)
  } : null;
  return {
    group: String(d.group || 'bonus'),
    unlimited: boolValue(d.unlimited),
    duplicateKeyRevoked: boolValue(d.duplicate_key_revoked),
    key,
    limit: intValue(d.limit),
    used: intValue(d.used),
    reserved: intValue(d.reserved),
    remaining: intValue(d.remaining),
    checkedIn: boolValue(d.checked_in),
    resetsAt: intValue(d.resets_at) ? new Date(intValue(d.resets_at) * 1000).toISOString() : null,
    models: Array.isArray(d.models) ? d.models.map(String) : [],
    rankName: String(d.rank_name || ''),
    rankNumber: intValue(d.rank_number),
    daysActive: intValue(d.days_active),
    affCount: intValue(d.aff_count),
    nextRank: next,
    rpmLimit: intValue(d.rpm_limit),
    concurrentLimit: intValue(d.concurrent_limit),
    blocked: boolValue(d.blocked),
    blockedReason: String(d.blocked_reason || ''),
    affCode: String(d.aff_code || ''),
    referralURL: String(d.referral_url || ''),
    telegramReferralURL: String(d.telegram_referral_url || ''),
    updatedAt: new Date().toISOString()
  };
}

class AccountService {
  constructor(store) {
    this.store = store;
    this.session = null;
    this.cookies = {};
  }

  restore() {
    const stored = this.store.loadAccount();
    if (!stored) {
      this.session = null;
      this.cookies = {};
      return null;
    }
    const cookies = { ...(stored.cookies || {}) };
    if (stored.refreshToken) cookies[REFRESH_COOKIE] = stored.refreshToken;
    this.cookies = cookies;
    this.session = { ...stored, cookies };
    return this.session;
  }

  currentSession() {
    return this.session;
  }

  clearStored() {
    this.session = null;
    this.cookies = {};
    this.store.saveAccount(null);
  }

  setSession(session) {
    this.session = session;
    if (session) {
      this.cookies = { ...(session.cookies || {}) };
      const refresh = this.cookies[REFRESH_COOKIE] || session.refreshToken;
      if (refresh) {
        session.refreshToken = refresh;
        this.cookies[REFRESH_COOKIE] = refresh;
        session.cookies = this.cookies;
      }
      this.store.saveAccount(session);
    } else {
      this.store.saveAccount(null);
    }
    return session;
  }

  updateSession(patch) {
    if (!this.session) return null;
    const next = { ...this.session, ...patch };
    if (patch.bonus) next.bonus = patch.bonus;
    this.setSession(next);
    return next;
  }

  cookieHeader() {
    return Object.entries(this.cookies)
      .sort(([a], [b]) => a.localeCompare(b))
      .map(([k, v]) => `${k}=${v}`)
      .join('; ');
  }

  absorbCookies(values) {
    let changed = false;
    for (const raw of values || []) {
      for (const cookie of parseSetCookies(raw)) {
        if (cookie.remove) {
          if (this.cookies[cookie.name] != null) {
            delete this.cookies[cookie.name];
            changed = true;
          }
        } else if (this.cookies[cookie.name] !== cookie.value) {
          this.cookies[cookie.name] = cookie.value;
          changed = true;
        }
      }
    }
    if (changed && this.session) {
      this.session = { ...this.session, cookies: { ...this.cookies }, refreshToken: this.cookies[REFRESH_COOKIE] || null };
      this.store.saveAccount(this.session);
    }
  }

  async rawSend(method, path, baseURL, { body, bearer, headers = {}, timeout = 25000 } = {}) {
    const origin = siteOriginFromBase(baseURL);
    const url = origin + path;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeout);
    try {
      const requestHeaders = {
        'User-Agent': USER_AGENT,
        Accept: 'application/json',
        Origin: SITE_ORIGIN,
        ...headers
      };
      if (body !== undefined) requestHeaders['Content-Type'] = 'application/json';
      if (bearer) requestHeaders.Authorization = 'Bearer ' + bearer;
      const cookie = this.cookieHeader();
      if (cookie) requestHeaders.Cookie = cookie;
      let response;
      try {
        response = await fetch(url, {
          method,
          headers: requestHeaders,
          body: body === undefined ? undefined : JSON.stringify(body),
          signal: controller.signal
        });
      } catch (error) {
        if (error && error.name === 'AbortError') throw new AccountError('Melon API не ответил вовремя.');
        throw new AccountError('Нет соединения с Melon API: ' + formatError(error));
      }
      const setCookies = typeof response.headers.getSetCookie === 'function'
        ? response.headers.getSetCookie()
        : (response.headers.get('set-cookie') ? [response.headers.get('set-cookie')] : []);
      this.absorbCookies(setCookies);
      const text = await response.text();
      let json = null;
      try { json = JSON.parse(text); } catch {}
      return { status: response.status, json, text, setCookies };
    } finally {
      clearTimeout(timer);
    }
  }

  successPayload(response, context) {
    const json = response.json || {};
    const okStatus = response.status >= 200 && response.status < 300;
    if (okStatus && json.success !== false) return json;
    const message = json.message || json.error && json.error.message || json.error || response.text || `HTTP ${response.status}`;
    throw new AccountError(String(message), response.status === 401);
  }

  async shieldProofToken(action, baseURL, { force = false, bearer = null } = {}) {
    if (!force) {
      try {
        const status = await this.rawSend('GET', '/api/status', baseURL, { timeout: 20000 });
        if (status.status >= 200 && status.status < 300 && status.json && status.json.success !== false) {
          const data = status.json.data || {};
          if (data.melon_shield !== true) return null;
        } else if (status.json && status.json.success === false) {
          return null;
        }
      } catch {
        return null;
      }
    }
    const challenge = this.successPayload(await this.rawSend('POST', '/api/shield/challenge', baseURL, { body: { action }, bearer, timeout: 20000 }), 'shield/challenge');
    const data = challenge.data || {};
    const id = String(data.id || '');
    if (!id) throw new AccountError('Не удалось пройти проверку Melon Shield: сервер не выдал задание.');
    let answer = 0;
    if (data.left != null && data.right != null) answer = intValue(data.left) + intValue(data.right);
    const proof = pbkdf2Hex(id, action);
    const verify = this.successPayload(
      await this.rawSend('POST', '/api/shield/verify', baseURL, {
        body: { action, id, response: proof, answer },
        bearer,
        timeout: 20000
      }),
      'shield/verify'
    );
    const token = verify.data && verify.data.token;
    if (!token) throw new AccountError('Не удалось пройти проверку Melon Shield. Попробуйте ещё раз.');
    return token;
  }

  async startEmailOTP(emailRaw, baseURL) {
    const email = String(emailRaw || '').trim().toLowerCase();
    if (!email || !email.includes('@') || email.length > 50) {
      throw new AccountError('Введите корректный адрес почты (до 50 символов).');
    }
    const shield = await this.shieldProofToken('login', baseURL);
    const headers = {};
    if (shield) headers['X-Melon-Shield'] = shield;
    const response = await this.rawSend('POST', '/api/user/email-otp/start', baseURL, {
      body: { email, purpose: 'login' },
      headers,
      timeout: 40000
    });
    const json = this.successPayload(response, 'email-otp/start');
    const data = json.data || {};
    const challengeID = String(data.challenge_id || '');
    if (!challengeID) throw new AccountError('Сервер не выдал код подтверждения. Попробуйте ещё раз.');
    return {
      email,
      challengeID,
      resendAfter: intValue(data.resend_after) || 60,
      expiresIn: intValue(data.expires_in) || 300,
      createdAt: new Date().toISOString()
    };
  }

  async verifyEmailOTP(challengeID, codeRaw, baseURL) {
    const code = String(codeRaw || '').replace(/\D/g, '');
    if (code.length !== 6) throw new AccountError('Введите шестизначный код из письма.');
    const response = await this.rawSend('POST', '/api/user/email-otp/verify', baseURL, {
      body: { challenge_id: challengeID, code }
    });
    const json = this.successPayload(response, 'email-otp/verify');
    const data = json.data || {};
    if (data.require_verification === true) {
      const flowToken = String(data.flow_token || '');
      if (!flowToken) throw new AccountError('Сервер не выдал токен подтверждения входа.');
      const methods = Array.isArray(data.methods) ? data.methods : [];
      const has2FA = methods.some((item) => item && item.method === '2fa' && item.available !== false);
      return { outcome: has2FA ? 'twoFactor' : 'passkeyOnly', flowToken, expiresAt: data.expires_at || null };
    }
    const fresh = this.sessionFromAuthData(data);
    this.setSession(fresh);
    return { outcome: 'signedIn', session: fresh };
  }

  async verifyTwoFactor(flowToken, codeRaw, baseURL) {
    const code = String(codeRaw || '').replace(/\D/g, '');
    if (code.length !== 6) throw new AccountError('Введите шестизначный код двухфакторной защиты.');
    const response = await this.rawSend('POST', '/api/user/login/verify', baseURL, {
      body: { flow_token: flowToken, method: '2fa', code }
    });
    const json = this.successPayload(response, 'login/verify');
    const data = json.data || {};
    const fresh = this.sessionFromAuthData(data);
    this.setSession(fresh);
    return { outcome: 'signedIn', session: fresh };
  }

  sessionFromAuthData(data) {
    const token = data && data.access_token;
    if (!token) throw new AccountError('Сервер не выдал токен сессии.');
    const userData = data.user || {};
    let user = parseUser(userData);
    if (user.id === 0 && this.session && this.session.user) user = this.session.user;
    const session = {
      accessToken: token,
      accessExpiresAt: data.access_expires_at || null,
      refreshToken: this.cookies[REFRESH_COOKIE] || null,
      cookies: { ...this.cookies },
      user,
      sessionID: data.session && data.session.sid || null,
      bonus: null,
      apiKey: null,
      savedAt: new Date().toISOString()
    };
    return session;
  }

  async refreshAccessToken(baseURL) {
    if (!this.currentSession()) throw new AccountError('Сессия входа истекла — войдите по почте заново.', true);
    const response = await this.rawSend('POST', '/api/user/auth/refresh', baseURL, { timeout: 25000 });
    const json = this.successPayload(response, 'auth/refresh');
    const data = json.data || {};
    const fresh = this.sessionFromAuthData(data);
    const old = this.currentSession();
    if (fresh.user.id === 0 && old && old.user) fresh.user = old.user;
    if (old) {
      fresh.bonus = old.bonus;
      fresh.apiKey = old.apiKey;
    }
    this.setSession(fresh);
    return fresh;
  }

  async ensureValidToken(baseURL, forceRefresh = false) {
    const current = this.currentSession();
    if (!current) throw new AccountError('Войдите в аккаунт Melon API.', true);
    if (forceRefresh) return this.refreshAccessToken(baseURL);
    const expires = current.accessExpiresAt ? Number(current.accessExpiresAt) : 0;
    const expiresMs = expires > 1e12 ? expires : expires * 1000;
    if (expiresMs && expiresMs - Date.now() < 30000) return this.refreshAccessToken(baseURL);
    return current;
  }

  async authorizedRequest(method, path, baseURL, { body, headers = {}, timeout = 25000 } = {}) {
    let current = await this.ensureValidToken(baseURL);
    let response = await this.rawSend(method, path, baseURL, { body, bearer: current.accessToken, headers, timeout });
    if (response.status === 401) {
      current = await this.ensureValidToken(baseURL, true);
      response = await this.rawSend(method, path, baseURL, { body, bearer: current.accessToken, headers, timeout });
    }
    return this.successPayload(response, path);
  }

  async fetchAccount(baseURL) {
    const self = await this.authorizedRequest('GET', '/api/user/self', baseURL);
    const user = parseUser((self.data && typeof self.data === 'object') ? self.data : {});
    this.updateSession({ user });
    try {
      await this.fetchBonus(baseURL);
    } catch {}
    return this.currentSession();
  }

  async fetchBonus(baseURL) {
    const json = await this.authorizedRequest('GET', '/api/token/bonus', baseURL);
    const data = json.data || {};
    if (!data || typeof data !== 'object' || !Object.keys(data).length) {
      throw new AccountError('Сервер не вернул данные о лимите Free-моделей.');
    }
    const bonus = parseBonus(data);
    this.updateSession({ bonus });
    return bonus;
  }

  async checkInBonus(baseURL) {
    const session = this.currentSession();
    if (!session) throw new AccountError('Войдите в аккаунт Melon API.', true);
    const token = await this.ensureValidToken(baseURL);
    const shield = await this.shieldProofToken('bonus_checkin', baseURL, { force: true, bearer: token.accessToken });
    const json = await this.authorizedRequest('POST', '/api/token/bonus/check-in', baseURL, {
      headers: { 'X-Melon-Shield': shield },
      timeout: 40000
    });
    const bonus = parseBonus(json.data || {});
    this.updateSession({ bonus });
    return bonus;
  }

  async createBonusKey(baseURL) {
    const json = await this.authorizedRequest('POST', '/api/token/bonus', baseURL, { body: { group: 'bonus' } });
    const bonus = parseBonus(json.data || {});
    this.updateSession({ bonus });
    return bonus;
  }

  async revealTokenKey(id, baseURL) {
    const json = await this.authorizedRequest('POST', `/api/token/${id}/key`, baseURL);
    const key = json.data && json.data.key;
    if (!key) return null;
    this.updateSession({ apiKey: key });
    return key;
  }

  async listTokens(baseURL) {
    const json = await this.authorizedRequest('GET', '/api/token/?p=1&size=20', baseURL);
    const data = json.data || {};
    const items = Array.isArray(data.items) ? data.items : [];
    return items.map((item) => ({
      id: intValue(item.id),
      status: intValue(item.status),
      group: String(item.group || ''),
      name: String(item.name || '')
    })).filter((item) => item.id > 0);
  }

  async ensureAPIKey(baseURL) {
    if (!this.currentSession()) throw new AccountError('Войдите в аккаунт Melon API.', true);
    let bonus = this.currentSession().bonus;
    if (!bonus) {
      try { bonus = await this.fetchBonus(baseURL); } catch {}
    }
    if (bonus && bonus.key && bonus.key.id > 0 && bonus.key.status === 1) {
      try {
        const revealed = await this.revealTokenKey(bonus.key.id, baseURL);
        if (revealed) return revealed;
      } catch {}
    }
    try {
      const created = await this.createBonusKey(baseURL);
      if (created.key && created.key.id > 0 && created.key.status === 1) {
        const revealed = await this.revealTokenKey(created.key.id, baseURL);
        if (revealed) return revealed;
      }
    } catch {}
    try {
      const tokens = await this.listTokens(baseURL);
      tokens.sort((a, b) => {
        const ab = a.group.toLowerCase() === 'bonus' ? 0 : 1;
        const bb = b.group.toLowerCase() === 'bonus' ? 0 : 1;
        return ab !== bb ? ab - bb : a.id - b.id;
      });
      for (const token of tokens) {
        if (token.status === 1) {
          const revealed = await this.revealTokenKey(token.id, baseURL);
          if (revealed) return revealed;
        }
      }
    } catch {}
    return null;
  }

  async signOut(baseURL) {
    const current = this.currentSession();
    if (current) {
      try {
        await this.rawSend('POST', '/api/user/auth/logout', baseURL, { bearer: current.accessToken });
      } catch {}
    }
    this.clearStored();
  }
}

module.exports = { AccountService, AccountError, pbkdf2Hex, parseSetCookies, parseUser, parseBonus };
