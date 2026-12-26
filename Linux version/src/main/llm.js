'use strict';

const fs = require('fs');
const path = require('path');
const { fileURLToPath } = require('url');
const { formatError, normalizeBaseURL } = require('./util');

function resolveSelection(state, thread, override = {}) {
  const config = state.config || {};
  let provider = null;
  const hasProviderOverride = Object.prototype.hasOwnProperty.call(override, 'providerID');
  const providerID = hasProviderOverride ? override.providerID : ((thread && thread.providerID) || config.selectedProviderID || null);
  if (providerID) {
    provider = (config.providers || []).find((p) => p.id === providerID && p.enabled !== false) || null;
  }
  const baseURL = normalizeBaseURL(provider ? provider.baseURL : config.baseURL);
  const apiKey = override.apiKey != null
    ? override.apiKey
    : (provider ? (provider.apiKey || '') : (config.apiKey || ''));
  const threadModel = provider && thread && thread.providerID === provider.id
    ? thread.modelID
    : ((!provider && thread && !thread.providerID) ? thread.modelID : null);
  const model = override.modelID
    || threadModel
    || (provider && provider.selectedModel)
    || config.selectedModel
    || '';
  const optionKey = `${provider ? provider.id : 'melon'}:${model}`;
  const providerOption = provider && provider.modelOptions && provider.modelOptions[model] ? provider.modelOptions[model] : {};
  const configOption = config.modelOptions && config.modelOptions[optionKey] ? config.modelOptions[optionKey] : {};
  const modelOption = { ...configOption, ...providerOption };
  return {
    providerID: provider ? provider.id : null,
    providerName: provider ? provider.name : 'Melon API',
    baseURL,
    apiKey,
    model,
    contextWindow: Number(modelOption.contextWindow) || Number(config.contextWindow) || 128000,
    maxOutputTokens: Number(modelOption.maxOutputTokens) || 0,
    reasoningEffort: String(modelOption.reasoningEffort || config.reasoningEffort || '')
  };
}

function chatCompletionsURL(baseURL) {
  const normalized = normalizeBaseURL(baseURL);
  return normalized + '/chat/completions';
}

function modelsURL(baseURL) {
  return normalizeBaseURL(baseURL) + '/models';
}

function authHeaders(apiKey) {
  const headers = { 'Content-Type': 'application/json', Accept: 'application/json' };
  if (apiKey) headers.Authorization = 'Bearer ' + apiKey;
  return headers;
}

async function fetchModels(baseURL, apiKey, timeoutMs = 20000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetch(modelsURL(baseURL), {
      headers: authHeaders(apiKey),
      signal: controller.signal
    });
    const text = await response.text();
    let data = null;
    try { data = JSON.parse(text); } catch {}
    if (!response.ok) {
      const message = data && (data.error && data.error.message || data.message) || `HTTP ${response.status}`;
      throw new Error(message);
    }
    const raw = data && Array.isArray(data.data) ? data.data : (Array.isArray(data) ? data : []);
    const models = raw.map((item) => ({
      id: String(item.id || item.name || ''),
      title: String(item.display_name || item.id || item.name || ''),
      owned_by: String(item.owned_by || ''),
      created: item.created || null
    })).filter((item) => item.id);
    return models;
  } catch (error) {
    if (error && error.name === 'AbortError') throw new Error('Сервер моделей не ответил вовремя.');
    throw error;
  } finally {
    clearTimeout(timer);
  }
}

function parseSSEChunk(state, text, onEvent, flush = false) {
  state.buffer += text;
  const handleLine = (rawLine) => {
    let line = rawLine;
    if (line.endsWith('\r')) line = line.slice(0, -1);
    if (!line || line.startsWith(':')) return;
    if (!line.startsWith('data:')) return;
    const payload = line.slice(5).trim();
    if (!payload) return;
    if (payload === '[DONE]') {
      state.done = true;
      return;
    }
    let event;
    try { event = JSON.parse(payload); } catch { return; }
    if (event && event.error) {
      throw new Error(event.error.message || JSON.stringify(event.error));
    }
    if (onEvent) onEvent(event);
  };
  let newline;
  while ((newline = state.buffer.indexOf('\n')) !== -1) {
    const line = state.buffer.slice(0, newline);
    state.buffer = state.buffer.slice(newline + 1);
    handleLine(line);
  }
  if (flush && state.buffer.trim()) {
    const line = state.buffer;
    state.buffer = '';
    handleLine(line);
  }
}

function applyOpenAIDelta(acc, delta) {
  if (!delta || typeof delta !== 'object') return;
  const content = typeof delta.content === 'string' ? delta.content : null;
  const reasoning = typeof delta.reasoning_content === 'string'
    ? delta.reasoning_content
    : (typeof delta.reasoning === 'string' ? delta.reasoning : null);
  if (content) {
    acc.content += content;
    if (acc.onDelta) acc.onDelta({ content });
  }
  if (reasoning) {
    acc.reasoning += reasoning;
    if (acc.onDelta) acc.onDelta({ reasoning });
  }
  if (Array.isArray(delta.tool_calls)) {
    for (const item of delta.tool_calls) {
      if (!item || typeof item !== 'object') continue;
      const index = Number.isInteger(item.index) ? item.index : (item.id ? acc.toolCalls.length : 0);
      while (acc.toolCalls.length <= index) {
        acc.toolCalls.push({ id: '', name: '', arguments: '' });
      }
      const slot = acc.toolCalls[index];
      if (item.id) slot.id = item.id;
      if (item.function && typeof item.function === 'object') {
        if (typeof item.function.name === 'string' && item.function.name) slot.name += item.function.name;
        if (typeof item.function.arguments === 'string') slot.arguments += item.function.arguments;
      }
    }
  }
}

function applyUsage(acc, usage) {
  if (!usage || typeof usage !== 'object') return;
  const prompt = Number(usage.prompt_tokens) || 0;
  const completion = Number(usage.completion_tokens) || 0;
  const total = Number(usage.total_tokens) || prompt + completion;
  acc.usage = { prompt, completion, total };
}

function applyNonStreamingMessage(acc, data) {
  const choice = data && Array.isArray(data.choices) ? data.choices[0] : null;
  if (!choice) return;
  const message = choice.message || {};
  if (typeof message.content === 'string') {
    acc.content += message.content;
    if (acc.onDelta && message.content) acc.onDelta({ content: message.content });
  }
  if (typeof message.reasoning_content === 'string') {
    acc.reasoning += message.reasoning_content;
    if (acc.onDelta && message.reasoning_content) acc.onDelta({ reasoning: message.reasoning_content });
  }
  if (Array.isArray(message.tool_calls)) {
    for (let i = 0; i < message.tool_calls.length; i++) {
      const item = message.tool_calls[i] || {};
      acc.toolCalls.push({
        id: item.id || '',
        name: (item.function && item.function.name) || '',
        arguments: (item.function && item.function.arguments) || ''
      });
    }
  }
  applyUsage(acc, data.usage);
  if (choice.finish_reason) acc.finishReason = choice.finish_reason;
}

/**
 * Streams one chat completion. Returns accumulated content, reasoning,
 * tool calls and usage. `onDelta` receives {content?, reasoning?}.
 */
/// Deterministic JSON: object keys are sorted recursively so identical
/// system prompt + tool schemas produce byte-identical prefixes for prompt
/// caching across requests.
function stableStringify(value) {
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  if (Array.isArray(value)) return '[' + value.map((item) => stableStringify(item)).join(',') + ']';
  const keys = Object.keys(value).sort();
  return '{' + keys.map((key) => JSON.stringify(key) + ':' + stableStringify(value[key])).join(',') + '}';
}

async function streamChat({ selection, messages, tools, signal, onDelta, gate = null, maxTokens = 0, idleTimeoutMs = 60000, connectTimeoutMs = 90000, totalTimeoutMs = 900000, onRetry = null }) {
  const body = {
    model: selection.model,
    messages,
    stream: true,
    stream_options: { include_usage: true }
  };
  if (Array.isArray(tools) && tools.length) {
    body.tools = tools;
    body.tool_choice = 'auto';
  }
  const effectiveMaxTokens = Number(selection.maxOutputTokens) > 0 ? Number(selection.maxOutputTokens) : Number(maxTokens) || 0;
  if (effectiveMaxTokens > 0) body.max_tokens = effectiveMaxTokens;
  if (selection.reasoningEffort) body.reasoning_effort = selection.reasoningEffort;

  const headers = authHeaders(selection.apiKey);
  let lastError = null;
  let attempts = 0;
  let fallbacks = 0;
  const timeoutError = (ms, stage) => {
    const seconds = Math.max(1, Math.round(ms / 1000));
    const error = new Error(stage === 'connect'
      ? `Сервер не ответил вовремя (${seconds} с).`
      : (stage === 'total'
        ? `Превышен общий лимит времени ответа (${seconds} с).`
        : `Сервер перестал присылать ответ (таймаут ${seconds} с).`));
    error.name = 'StreamTimeoutError';
    error.code = stage === 'total' ? 'STREAM_TOTAL_TIMEOUT' : 'STREAM_TIMEOUT';
    return error;
  };
  let activeController = null;
  let totalTimedOut = false;
  const totalTimer = totalTimeoutMs > 0
    ? setTimeout(() => {
        totalTimedOut = true;
        try { if (activeController) activeController.abort(); } catch {}
      }, Math.max(50, Number(totalTimeoutMs)))
    : null;
  totalTimer?.unref?.();
  try {
  while (attempts < 3) {
    let response;
    const requestController = new AbortController();
    activeController = requestController;
    let timedOutError = null;
    let timeoutTimer = null;
    const armTimeout = (ms, stage) => {
      if (timeoutTimer) clearTimeout(timeoutTimer);
      timeoutTimer = setTimeout(() => {
        timedOutError = timeoutError(ms, stage);
        try { requestController.abort(timedOutError); } catch { try { requestController.abort(); } catch {} }
      }, Math.max(50, Number(ms) || 60000));
    };
    const clearRequestTimeout = () => { if (timeoutTimer) { clearTimeout(timeoutTimer); timeoutTimer = null; } };
    const onExternalAbort = () => { try { requestController.abort(); } catch {} };
    let externalListener = false;
    if (signal) {
      if (signal.aborted) {
        const abortError = new Error('Запрос отменён пользователем.');
        abortError.name = 'AbortError';
        throw abortError;
      }
      signal.addEventListener('abort', onExternalAbort, { once: true });
      externalListener = true;
    }
    const cleanupRequest = () => {
      clearRequestTimeout();
      if (signal && externalListener) signal.removeEventListener('abort', onExternalAbort);
    };
    armTimeout(connectTimeoutMs, 'connect');
    try {
      response = await fetch(chatCompletionsURL(selection.baseURL), {
        method: 'POST',
        headers,
        body: stableStringify(body),
        signal: requestController.signal
      });
    } catch (error) {
      cleanupRequest();
      if (signal && signal.aborted) {
        const abortError = new Error('Запрос отменён пользователем.');
        abortError.name = 'AbortError';
        throw abortError;
      }
      if (timedOutError) throw timedOutError;
      if (totalTimedOut) throw timeoutError(totalTimeoutMs, 'total');
      if (error && error.name === 'AbortError') throw error;
      lastError = new Error('Нет соединения с API: ' + formatError(error));
      attempts++;
      if (attempts < 3) {
        if (onRetry) { try { onRetry({ stage: 'network', attempt: attempts }); } catch {} }
        await new Promise((r) => setTimeout(r, 1500 * attempts));
        continue;
      }
      throw lastError;
    }
    clearRequestTimeout();
    try {
      if (!response.ok) {
        armTimeout(connectTimeoutMs, 'connect');
        let raw = '';
        try { raw = await response.text(); } catch {}
        clearRequestTimeout();
        if (timedOutError) throw timedOutError;
        let message = raw;
        try {
          const parsed = JSON.parse(raw);
          message = parsed.error && parsed.error.message || parsed.message || raw;
        } catch {}
        if (response.status === 400 && fallbacks < 4) {
          let changed = false;
          if (body.stream_options) { delete body.stream_options; changed = true; }
          else if (body.max_tokens != null) { delete body.max_tokens; changed = true; }
          else if (body.tools || body.tool_choice) { delete body.tools; delete body.tool_choice; changed = true; }
          else if (body.reasoning_effort) { delete body.reasoning_effort; changed = true; }
          if (changed) { fallbacks++; cleanupRequest(); continue; }
        }
        if ((response.status === 429 || response.status >= 500) && attempts < 2) {
          attempts++;
          let delay = 1500 * attempts;
          const retryAfter = response.headers.get('retry-after');
          if (retryAfter) {
            const seconds = Number(retryAfter);
            if (Number.isFinite(seconds)) delay = Math.min(15000, Math.max(500, seconds * 1000));
          }
          cleanupRequest();
          if (onRetry) { try { onRetry({ stage: 'http', attempt: attempts, status: response.status }); } catch {} }
          await new Promise((r) => setTimeout(r, delay));
          continue;
        }
        const error = new Error(`${response.status}: ${String(message || response.statusText).slice(0, 500)}`);
        error.status = response.status;
        throw error;
      }

      const acc = {
        content: '',
        reasoning: '',
        toolCalls: [],
        usage: null,
        finishReason: null,
        onDelta
      };
      const contentType = (response.headers.get('content-type') || '').toLowerCase();
      const partialOf = () => ({ content: acc.content, reasoning: acc.reasoning, toolCalls: acc.toolCalls, usage: acc.usage, finishReason: acc.finishReason });
      if (contentType.includes('text/event-stream')) {
        if (!response.body) throw new Error('Пустой SSE-поток.');
        const decoder = new TextDecoder('utf-8');
        const parser = { buffer: '', done: false };
        const handleEvent = (event) => {
          const choice = event && Array.isArray(event.choices) ? event.choices[0] : null;
          if (choice && choice.delta) applyOpenAIDelta(acc, choice.delta);
          if (choice && choice.finish_reason) acc.finishReason = choice.finish_reason;
          applyUsage(acc, event && event.usage);
        };
        try {
          armTimeout(idleTimeoutMs, 'idle');
          const reader = response.body.getReader ? response.body.getReader() : null;
          if (reader) {
            while (true) {
              const { done, value } = await reader.read();
              if (done) break;
              if (gate) await gate();
              armTimeout(idleTimeoutMs, 'idle');
              const piece = decoder.decode(value, { stream: true });
              parseSSEChunk(parser, piece, handleEvent);
              if (parser.done) break;
            }
            if (parser.done) { try { await reader.cancel(); } catch {} }
          } else {
            for await (const chunk of response.body) {
              if (gate) await gate();
              armTimeout(idleTimeoutMs, 'idle');
              const piece = decoder.decode(chunk, { stream: true });
              parseSSEChunk(parser, piece, handleEvent);
              if (parser.done) break;
            }
          }
          clearRequestTimeout();
          const tail = decoder.decode();
          parseSSEChunk(parser, tail, handleEvent, true);
        } catch (error) {
          if (timedOutError) {
            timedOutError.partial = partialOf();
            throw timedOutError;
          }
          if (totalTimedOut) {
            const totalError = timeoutError(totalTimeoutMs, 'total');
            totalError.partial = partialOf();
            throw totalError;
          }
          if (signal && signal.aborted) {
            const abortError = new Error('Запрос отменён пользователем.');
            abortError.name = 'AbortError';
            abortError.partial = partialOf();
            throw abortError;
          }
          if (error && typeof error === 'object') error.partial = partialOf();
          throw error;
        }
      } else {
        armTimeout(connectTimeoutMs, 'connect');
        let text;
        try {
          text = await response.text();
        } catch (error) {
          if (timedOutError) throw timedOutError;
          if (totalTimedOut) {
            const totalError = timeoutError(totalTimeoutMs, 'total');
            totalError.partial = partialOf();
            throw totalError;
          }
          if (signal && signal.aborted) {
            const abortError = new Error('Запрос отменён пользователем.');
            abortError.name = 'AbortError';
            abortError.partial = partialOf();
            throw abortError;
          }
          throw error;
        }
        clearRequestTimeout();
        if (timedOutError) throw timedOutError;
        if (totalTimedOut) throw timeoutError(totalTimeoutMs, 'total');
        let data;
        try { data = JSON.parse(text); } catch { throw new Error('Ответ API не является JSON: ' + text.slice(0, 300)); }
        applyNonStreamingMessage(acc, data);
      }
      acc.toolCalls = acc.toolCalls.filter((call) => call && call.name);
      for (const call of acc.toolCalls) {
        if (!call.id) call.id = 'call_' + Math.random().toString(36).slice(2, 10);
      }
      return {
        content: acc.content,
        reasoning: acc.reasoning,
        toolCalls: acc.toolCalls,
        usage: acc.usage,
        finishReason: acc.finishReason
      };
    } finally {
      cleanupRequest();
    }
  }
  throw lastError || new Error('Не удалось выполнить запрос.');
  } finally {
    if (totalTimer) clearTimeout(totalTimer);
    activeController = null;
  }
}


function attachmentImageDataURL(attachment) {
  if (!attachment || typeof attachment !== 'object') return '';
  if (typeof attachment.dataUrl === 'string' && attachment.dataUrl.startsWith('data:')) return attachment.dataUrl;
  let file = '';
  if (typeof attachment.path === 'string' && attachment.path) file = attachment.path;
  else if (typeof attachment.url === 'string' && attachment.url.startsWith('file:')) {
    try { file = fileURLToPath(attachment.url); } catch { file = ''; }
  }
  if (!file) return typeof attachment.url === 'string' && attachment.url.startsWith('data:') ? attachment.url : '';
  try {
    const buffer = fs.readFileSync(file);
    if (!buffer.length) return '';
    const ext = path.extname(file).slice(1).toLowerCase();
    const mime = attachment.mime || ({ png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', webp: 'image/webp', bmp: 'image/bmp', svg: 'image/svg+xml', tif: 'image/tiff', tiff: 'image/tiff' })[ext] || 'image/png';
    return `data:${mime};base64,${buffer.toString('base64')}`;
  } catch {
    return '';
  }
}

function messageToOpenAI(message, options = {}) {
  if (message.role === 'user') {
    const attachments = Array.isArray(message.attachments) ? message.attachments : [];
    const textParts = attachments
      .filter((a) => a.kind === 'text' && a.content)
      .map((a) => `Файл ${a.name}:\n${a.content}`);
    const fileNotes = attachments
      .filter((a) => a.kind === 'file' && a.name)
      .map((a) => `Файл ${a.name} прикреплён (${Number(a.size) || 0} байт).`);
    const images = attachments.filter((a) => a.kind === 'image' && (a.dataUrl || a.url || a.path));
    const acceptImages = options.acceptImages !== false;
    const imageNotes = acceptImages ? [] : attachments
      .filter((a) => a.kind === 'image' && a.name)
      .map((a) => `Изображение ${a.name} прикреплено (${Number(a.size) || 0} байт); отправка изображений модели выключена — используйте read_image или office_read.`);
    const textContent = [message.text, ...textParts, ...fileNotes, ...imageNotes].filter(Boolean).join('\n\n');
    if (!acceptImages || !images.length) return { role: 'user', content: textContent };
    const content = [];
    if (textContent) content.push({ type: 'text', text: textContent });
    for (const image of images) {
      const url = attachmentImageDataURL(image);
      if (url) content.push({ type: 'image_url', image_url: { url } });
    }
    if (!content.some((part) => part.type === 'image_url')) return { role: 'user', content: textContent };
    return { role: 'user', content };
  }
  const result = [];
  const toolCalls = Array.isArray(message.toolCalls) ? message.toolCalls : [];
  const assistant = {
    role: 'assistant',
    content: message.text || null
  };
  if (toolCalls.length) {
    assistant.tool_calls = toolCalls.map((call) => ({
      id: call.id || 'call_unknown',
      type: 'function',
      function: {
        name: call.name,
        arguments: call.arguments || '{}'
      }
    }));
  }
  result.push(assistant);
  for (const call of toolCalls) {
    result.push({
      role: 'tool',
      tool_call_id: call.id || 'call_unknown',
      content: call.result != null ? String(call.result) : ''
    });
  }
  return result;
}

function toolFilePath(argumentsText) {
  try {
    const parsed = JSON.parse(argumentsText || '{}');
    const value = parsed.file_path || parsed.path || parsed.input;
    return typeof value === 'string' && value.trim() ? value.trim() : null;
  } catch {
    return null;
  }
}

function extractiveSummaryMessages(messages) {
  const lines = [];
  const files = [];
  const seen = new Set();
  for (const message of messages || []) {
    const role = typeof message === 'string' ? 'user' : message.role;
    const rawText = typeof message === 'string' ? message : (typeof message.text === 'string' ? message.text : '');
    const text = String(rawText || '').replace(/\s+/g, ' ').trim();
    if (role === 'user') {
      if (text) lines.push('- Запрос: ' + (text.length > 140 ? text.slice(0, 139) + '…' : text));
    } else if (role === 'assistant') {
      const calls = Array.isArray(message.toolCalls) ? message.toolCalls : [];
      if (calls.length) {
        for (const call of calls) {
          const file = toolFilePath(call.arguments);
          if (file && !seen.has(file)) { seen.add(file); files.push(file); }
        }
      } else if (text) {
        lines.push('  Ответ: ' + (text.length > 160 ? text.slice(0, 159) + '…' : text));
      }
    }
  }
  let summary = lines.join('\n');
  if (files.length) summary += (summary ? '\n' : '') + 'Файлы: ' + files.slice(0, 20).join(', ');
  return summary.length > 2000 ? summary.slice(0, 1999) + '…' : summary;
}

function messageContentLength(message) {
  let total = 0;
  if (typeof message.content === 'string') total += message.content.length;
  else if (Array.isArray(message.content)) {
    for (const part of message.content) {
      if (part && part.type === 'text') total += String(part.text || '').length;
      else if (part && part.type === 'image_url') total += 4000;
    }
  }
  if (Array.isArray(message.tool_calls)) {
    for (const call of message.tool_calls) total += String(call.function && call.function.arguments || '').length;
  }
  return total;
}

function buildApiMessages(thread, systemPrompt, extraMessages = [], options = {}) {
  const start = Math.min(Math.max(0, Number(thread.compactedCount) || 0), (thread.messages || []).length);
  let system = systemPrompt || '';
  if (thread.summary && String(thread.summary).trim()) {
    system += (system ? '\n\n' : '') + 'Сводка предыдущих ходов (сжато, используй как память, не пересказывай целиком):\n' + String(thread.summary).trim();
  }
  const messages = [];
  if (system) messages.push({ role: 'system', content: system });
  const flattenTools = String(options.model || '').toLowerCase().includes('luna');
  const source = (thread.messages || []).slice(start);
  for (const message of source) {
    if (message.role === 'user') {
      messages.push(messageToOpenAI(message, { acceptImages: options.acceptImages }));
    } else if (message.role === 'assistant') {
      if (message.isError && !message.text && !(message.toolCalls && message.toolCalls.length)) continue;
      const toolCalls = Array.isArray(message.toolCalls) ? message.toolCalls : [];
      if (flattenTools && toolCalls.length) {
        let text = message.text || '';
        for (const call of toolCalls) {
          const outcome = call.result != null && call.result !== '' ? String(call.result) : 'Выполнение инструмента не завершено.';
          text += (text ? '\n\n' : '') + `Вызов инструмента ${call.name}: ${call.arguments || '{}'}\nРезультат:\n${outcome}`;
        }
        if (text) messages.push({ role: 'assistant', content: text });
        continue;
      }
      if (!toolCalls.length) {
        if (message.text) messages.push({ role: 'assistant', content: message.text });
        continue;
      }
      const converted = messageToOpenAI(message);
      messages.push(...converted);
    }
  }
  for (const extra of extraMessages) messages.push(extra);

  // Keep the request inside the model window: shorten tool results, summarize
  // dropped turns, then drop the oldest complete turns keeping the last turn.
  const window = Math.max(1000, Number(options.contextWindow) || 128000);
  const threshold = Math.min(0.95, Math.max(0.3, Number(options.threshold) || 0.8));
  const budget = Math.max(8000, Math.floor(window * 3 * threshold));
  const maxToolChars = 12000;
  for (const message of messages) {
    if (message.role === 'tool' && typeof message.content === 'string' && message.content.length > maxToolChars) {
      message.content = message.content.slice(0, maxToolChars - 1) + '…';
    }
  }
  const totalChars = () => messages.reduce((sum, message) => sum + messageContentLength(message), 0);
  if (totalChars() > budget && messages.length > 2) {
    let userCount = 0;
    let secondUser = -1;
    for (let i = 1; i < messages.length; i++) {
      if (messages[i].role === 'user') {
        userCount++;
        if (userCount === 2) { secondUser = i; break; }
      }
    }
    if (secondUser > 1) {
      const dropped = [];
      for (let i = 1; i < secondUser; i++) {
        const m = messages[i];
        dropped.push({ role: m.role, text: typeof m.content === 'string' ? m.content : '', toolCalls: m.tool_calls ? m.tool_calls.map((c) => ({ arguments: c.function && c.function.arguments || '' })) : [] });
      }
      const summary = extractiveSummaryMessages(dropped);
      if (summary && messages[0].role === 'system') {
        messages[0].content += '\n\nСводка предыдущих ходов (авто-сжатие):\n' + summary;
      }
    }
  }
  let guard = 0;
  while (totalChars() > budget && messages.length > 2 && guard++ < 200) {
    let lastUser = -1;
    for (let i = messages.length - 1; i >= 1; i--) {
      if (messages[i].role === 'user') { lastUser = i; break; }
    }
    if (lastUser <= 1) break;
    let dropEnd = lastUser;
    if (messages[1].role === 'user') {
      dropEnd = 1;
      while (dropEnd < lastUser && messages[dropEnd].role !== 'user') dropEnd++;
      if (dropEnd === 1) {
        dropEnd = 2;
        while (dropEnd < lastUser && messages[dropEnd].role !== 'user') dropEnd++;
      }
    } else {
      dropEnd = 2;
    }
    if (dropEnd <= 1 || dropEnd > lastUser) break;
    messages.splice(1, dropEnd - 1);
  }
  return messages;
}

module.exports = {
  resolveSelection, fetchModels, streamChat, buildApiMessages, messageToOpenAI,
  extractiveSummaryMessages, chatCompletionsURL, modelsURL, authHeaders,
  parseSSEChunk, applyOpenAIDelta, stableStringify
};
