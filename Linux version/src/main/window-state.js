'use strict';

const { readJSON, writeJSON } = require('./util');

function workAreas(displays) {
  return (Array.isArray(displays) ? displays : [])
    .map((display) => display && (display.workArea || display.bounds))
    .filter((area) => area && Number.isFinite(area.x) && Number.isFinite(area.y) && Number.isFinite(area.width) && Number.isFinite(area.height));
}

function intersectionArea(a, b) {
  const width = Math.max(0, Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x));
  const height = Math.max(0, Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y));
  return width * height;
}

function normalizeBounds(bounds, displays, defaults = { width: 1320, height: 860, minWidth: 980, minHeight: 640 }) {
  const areas = workAreas(displays);
  const minWidth = Number(defaults.minWidth) || 640;
  const minHeight = Number(defaults.minHeight) || 480;
  const fallback = areas.length ? areas[0] : { x: 0, y: 0, width: 1920, height: 1080 };
  const raw = bounds && typeof bounds === 'object' ? bounds : {};
  let width = Math.max(minWidth, Math.round(Number(raw.width) || Number(defaults.width) || fallback.width));
  let height = Math.max(minHeight, Math.round(Number(raw.height) || Number(defaults.height) || fallback.height));
  width = Math.min(width, Math.max(minWidth, fallback.width));
  height = Math.min(height, Math.max(minHeight, fallback.height));
  let x = Number.isFinite(Number(raw.x)) ? Math.round(Number(raw.x)) : Math.round(fallback.x + (fallback.width - width) / 2);
  let y = Number.isFinite(Number(raw.y)) ? Math.round(Number(raw.y)) : Math.round(fallback.y + (fallback.height - height) / 2);
  let candidate = { x, y, width, height };
  if (!areas.length) return candidate;
  const overlaps = areas.some((area) => intersectionArea(candidate, area) >= 80 * 80);
  if (!overlaps) {
    x = Math.round(fallback.x + Math.max(0, (fallback.width - width) / 2));
    y = Math.round(fallback.y + Math.max(0, (fallback.height - height) / 2));
    candidate = { x, y, width, height };
  }
  // Keep the title bar reachable on screen.
  const host = areas
    .map((area) => ({ area, overlap: intersectionArea(candidate, area) }))
    .sort((a, b) => b.overlap - a.overlap)[0].area;
  x = Math.min(Math.max(candidate.x, host.x), host.x + host.width - Math.min(width, host.width));
  y = Math.min(Math.max(candidate.y, host.y), host.y + host.height - Math.min(height, host.height));
  return { x: Math.round(x), y: Math.round(y), width: Math.round(width), height: Math.round(height) };
}

function loadWindowState(file) {
  const raw = readJSON(file, null);
  if (!raw || typeof raw !== 'object') return null;
  const bounds = raw.bounds && typeof raw.bounds === 'object' ? raw.bounds : null;
  if (!bounds) return null;
  return { bounds, isMaximized: !!raw.isMaximized };
}

function saveWindowState(file, state) {
  if (!state || !state.bounds) return;
  writeJSON(file, {
    bounds: {
      x: Math.round(Number(state.bounds.x) || 0),
      y: Math.round(Number(state.bounds.y) || 0),
      width: Math.round(Number(state.bounds.width) || 1320),
      height: Math.round(Number(state.bounds.height) || 860)
    },
    isMaximized: !!state.isMaximized,
    updatedAt: new Date().toISOString()
  }, 0o600);
}

module.exports = { normalizeBounds, loadWindowState, saveWindowState, workAreas };
