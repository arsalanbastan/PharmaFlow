/* Shared, deliberately data-only notification policy for page and worker. */
(function (root) {
  'use strict';
  const cacheName = 'pharmaflow-staff-push-binding-v1';
  const modes = new Set(['AUDIBLE', 'SILENT']);
  const taskTypes = new Set([
    'CONNECT_TASK_CREATED', 'CONNECT_TASK_REMINDER', 'CONNECT_TASK_OVERDUE',
    'CONNECT_TASK_COMPLETED', 'CONNECT_TASK_APPROVED'
  ]);
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  function active(state, now = Date.now()) {
    return !!state && typeof state.userId === 'string' &&
      typeof state.installationId === 'string' && state.installationId.length >= 8 &&
      modes.has(state.mode) && Number.isFinite(state.expiresAt) && state.expiresAt > now;
  }
  function target(data) {
    if (!data || !modes.has(data.mode)) return null;
    const task = taskTypes.has(data.type);
    if (!task && data.type !== 'CONNECT_MESSAGE') return null;
    const id = task ? data.taskId : data.messageId;
    if (typeof id !== 'string' || !uuid.test(id)) return null;
    if (typeof data.userId !== 'string' || !uuid.test(data.userId) ||
        typeof data.installationId !== 'string' || data.installationId.length < 8) return null;
    return {
      type: data.type, [task ? 'taskId' : 'messageId']: id, id,
      userId: data.userId, installationId: data.installationId, mode: data.mode
    };
  }
  function accepts(state, data, now = Date.now()) {
    const t = target(data);
    return active(state, now) && !!t &&
      state.userId === t.userId && state.installationId === t.installationId;
  }
  function notification(state, data) {
    const t = target(data);
    if (!t || !accepts(state, data)) return null;
    const body = {
      CONNECT_MESSAGE: 'پیام جدید در گفتگوها',
      CONNECT_TASK_CREATED: 'وظیفه جدید برای شما ثبت شد.',
      CONNECT_TASK_REMINDER: 'مهلت انجام وظیفه نزدیک است.',
      CONNECT_TASK_OVERDUE: 'مهلت انجام وظیفه گذشته است.',
      CONNECT_TASK_COMPLETED: 'یک وظیفه تکمیل شد.',
      CONNECT_TASK_APPROVED: 'انجام وظیفه تأیید شد.'
    }[t.type];
    return {
      title: 'PharmaFlow Staff',
      options: {
        body, icon: '/staff/icons/Icon-192.png',
        tag: 'pf-staff:' + t.type + ':' + t.id,
        silent: state.mode === 'SILENT' || t.mode === 'SILENT',
        data: {kind: 'PF_STAFF_PUSH', target: t}
      }
    };
  }
  const key = name => new URL('/staff/.push-local-' + name, root.location.origin).href;
  async function read(name) {
    const c = await root.caches.open(cacheName);
    const r = await c.match(key(name));
    return r ? r.json() : null;
  }
  async function write(name, value) {
    const c = await root.caches.open(cacheName);
    await c.put(key(name), new Response(JSON.stringify(value), {
      headers: {'Content-Type': 'application/json', 'Cache-Control': 'no-store'}
    }));
  }
  async function remove(name) {
    const c = await root.caches.open(cacheName);
    await c.delete(key(name));
  }
  async function lock(fn) {
    if (root.navigator && root.navigator.locks) {
      return root.navigator.locks.request('pharmaflow-staff-push-binding', fn);
    }
    return fn();
  }
  const policy = {active, target, accepts, notification, read, write, remove, lock};
  root.PFStaffPushPolicy = policy;
  if (typeof module !== 'undefined' && module.exports) module.exports = policy;
})(globalThis);
