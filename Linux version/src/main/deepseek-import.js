'use strict';

const { uuid, truncate } = require('./util');

function contentText(value) {
  if (typeof value === 'string') return value;
  if (Array.isArray(value)) {
    return value.map((part) => {
      if (typeof part === 'string') return part;
      if (part && typeof part === 'object') return String(part.text || part.content || '');
      return '';
    }).filter(Boolean).join('\n');
  }
  if (value && typeof value === 'object') {
    if (Array.isArray(value.parts)) return contentText(value.parts);
    if (typeof value.text === 'string') return value.text;
  }
  return '';
}

function parseDeepSeekExport(raw, options = {}) {
  let json = raw;
  if (typeof raw === 'string' || Buffer.isBuffer(raw)) {
    try { json = JSON.parse(String(raw)); } catch (error) { throw new Error('Импорт DeepSeek: файл не JSON — ' + error.message); }
  }
  let conversations = [];
  if (Array.isArray(json)) conversations = json.filter((item) => item && typeof item === 'object');
  else if (json && typeof json === 'object') {
    for (const key of ['conversations', 'chats', 'data', 'items', 'history']) {
      if (Array.isArray(json[key])) { conversations = json[key].filter((item) => item && typeof item === 'object'); break; }
    }
    if (!conversations.length && (json.title != null || json.messages != null || json.mapping != null || json.chat_messages != null)) {
      conversations = [json];
    }
  }
  const projectID = options.projectID || null;
  const now = new Date().toISOString();
  const result = [];
  for (const item of conversations.slice(0, 200)) {
    const titleRaw = String(item.title || item.name || 'DeepSeek чат').trim() || 'DeepSeek чат';
    const messages = [];
    const list = Array.isArray(item.messages) ? item.messages
      : (Array.isArray(item.chat_messages) ? item.chat_messages : (Array.isArray(item.items) ? item.items : null));
    if (list) {
      for (const entry of list) {
        if (!entry || typeof entry !== 'object') continue;
        const roleRaw = String(entry.role || entry.sender || entry.from || '').toLowerCase();
        let role = null;
        if (roleRaw.includes('user') || roleRaw.includes('human')) role = 'user';
        else if (roleRaw.includes('assistant') || roleRaw.includes('ai') || roleRaw.includes('bot')) role = 'assistant';
        if (!role) continue;
        const text = contentText(entry.text != null ? entry.text : entry.content).trim();
        if (!text || text.length > 2_000_000) continue;
        messages.push({ id: uuid(), role, text, reasoning: '', toolCalls: [], createdAt: now, finishedAt: now, isError: false, errorNotice: null, usage: null, attachments: [], round: 0 });
      }
    } else if (item.mapping && typeof item.mapping === 'object') {
      const nodes = Object.values(item.mapping).filter((n) => n && typeof n === 'object');
      const nodeTime = (node) => {
        const value = node.create_time != null ? node.create_time : (node.message && node.message.create_time);
        return Number(value) || 0;
      };
      nodes.sort((a, b) => {
        const at = nodeTime(a);
        const bt = nodeTime(b);
        if (at !== bt) return at - bt;
        const aid = String(a.message && a.message.id || a.id || '');
        const bid = String(b.message && b.message.id || b.id || '');
        return aid.localeCompare(bid);
      });
      const seen = new Set();
      for (const node of nodes) {
        const message = node.message;
        if (!message || typeof message !== 'object') continue;
        if (message.id && seen.has(message.id)) continue;
        if (message.id) seen.add(message.id);
        const roleRaw = String(message.author && message.author.role || message.role || '').toLowerCase();
        const role = roleRaw === 'user' ? 'user' : (roleRaw === 'assistant' ? 'assistant' : null);
        if (!role) continue;
        const text = contentText(message.content != null ? message.content : message.text).trim();
        if (!text || text.length > 2_000_000) continue;
        const createdAt = message.create_time ? new Date(Number(message.create_time) * 1000).toISOString() : now;
        messages.push({ id: uuid(), role, text, reasoning: '', toolCalls: [], createdAt, finishedAt: createdAt, isError: false, errorNotice: null, usage: null, attachments: [], round: 0 });
      }
    }
    if (!messages.length) continue;
    const createdRaw = item.create_time != null ? item.create_time : item.created_at;
    const createdAt = createdRaw != null && Number.isFinite(Number(createdRaw))
      ? new Date(Number(createdRaw) > 1e12 ? Number(createdRaw) : Number(createdRaw) * 1000).toISOString()
      : now;
    result.push({
      id: uuid(),
      title: truncate(titleRaw, 80),
      projectID,
      modelID: null,
      providerID: null,
      messages,
      createdAt,
      updatedAt: now,
      lastReadAt: now,
      archived: false,
      muted: false,
      markedUnread: false,
      todos: [],
      goal: null,
      goalDone: false,
      planApproved: false,
      chatMode: false,
      sideParentID: null,
      worktreePath: null,
      worktreeRoot: null,
      compactedCount: 0,
      summary: null,
      presentedFiles: [],
      queue: [],
      draft: ''
    });
  }
  return result;
}

module.exports = { parseDeepSeekExport };
