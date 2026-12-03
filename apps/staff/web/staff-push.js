/* The page owns consent and authenticated registration; the worker never gets a bearer token. */
(function () {
  'use strict';
  const policy = window.PFStaffPushPolicy;
  const config = window.PFStaffPushConfig;
  const ownerKey = 'pharmaflow.staff.push.owner.v1';
  const installKey = 'pharmaflow.staff.push.installation.v1';
  const workerUrl = '/staff/firebase-messaging-sw.js';
  const workerScope = '/staff/push/';
  let currentOwner = null, callback = null, sdkPromise = null, registration = null;
  let audio = null, foregroundUnsubscribe = null;
  const seen = new Map();
  // Return only fixed stage labels and safe error identifiers, never tokens or URLs.
  function report(stage, status, error) {
    if (!callback) return;
    const raw = String(error && (error.code || error.name) || '');
    const code = /^(?:messaging|installations)\/[a-z0-9-]{1,80}$/.test(raw) ||
      /^(?:AbortError|NotAllowedError|InvalidStateError|NotSupportedError|SecurityError|NetworkError|TypeError|Error|TimeoutError|QuotaExceededError)$/.test(raw) ? raw : '';
    callback(JSON.stringify({kind:'diagnostic',data:{userId:currentOwner,stage,status,code}}));
  }
  async function checked(stage, fn) {
    report(stage,'RUNNING');
    try {
      const result = await fn();
      report(stage,'PASS');
      return result;
    } catch (error) {
      report(stage,'FAIL',error);
      throw error;
    }
  }

  function supported() {
    return !!(window.isSecureContext && 'Notification' in window &&
      'serviceWorker' in navigator && 'PushManager' in window && window.caches &&
      window.crypto && crypto.getRandomValues && config && policy);
  }
  function owner() { return localStorage.getItem(ownerKey); }
  function installId(create) {
    let value = localStorage.getItem(installKey);
    if (create && (!value || value.length < 8)) {
      value = Array.from(crypto.getRandomValues(new Uint8Array(24)), n => n.toString(16).padStart(2, '0')).join('');
      localStorage.setItem(installKey, value);
    }
    return value;
  }
  function sameOwner(userId) {
    return currentOwner === userId && owner() === userId;
  }
  function loadScript(name) {
    return new Promise((resolve, reject) => {
      const s = document.createElement('script');
      s.src = '/staff/firebase-vendor/' + name;
      s.onload = resolve;
      s.onerror = () => reject(new Error('Firebase SDK load failed'));
      document.head.appendChild(s);
    });
  }
  async function getMessaging() {
    if (!sdkPromise) {
      sdkPromise = (async () => {
        await checked('SDK_LOAD', async () => {
          if (!window.firebase || !firebase.initializeApp) await loadScript('firebase-app-compat.js');
          if (!firebase.messaging) await loadScript('firebase-messaging-compat.js');
        });
        await checked('SDK_SUPPORT', async () => {
          if (!(await firebase.messaging.isSupported())) throw new DOMException('Unsupported browser', 'NotSupportedError');
        });
        const name = 'pharmaflow-staff-web';
        const app = firebase.apps.find(a => a.name === name) || firebase.initializeApp(config.app, name);
        const messaging = app.messaging();
        if (!foregroundUnsubscribe) foregroundUnsubscribe = messaging.onMessage(handleForeground);
        return messaging;
      })().catch(error => { sdkPromise = null; throw error; });
    }
    return sdkPromise;
  }
  async function worker() {
    if (!registration) registration = await checked('SW_REGISTER', () =>
      navigator.serviceWorker.register(workerUrl, {scope: workerScope, updateViaCache: 'none'}));
    if (registration.active && registration.active.state === 'activated') return registration;
    const reg = registration;
    await new Promise((resolve, reject) => {
      let timer;
      const inspect = () => {
        if (reg.active && reg.active.state === 'activated') {
          clearInterval(timer); clearTimeout(limit); resolve();
        }
      };
      const limit = setTimeout(() => { clearInterval(timer); reject(new Error('Push worker not active')); }, 20000);
      timer = setInterval(inspect, 100);
      inspect();
    });
    return reg;
  }
  async function closeNotifications() {
    try {
      const reg = registration || await navigator.serviceWorker.getRegistration(workerScope);
      if (reg && reg.scope === new URL(workerScope, location.origin).href) {
        for (const n of await reg.getNotifications()) n.close();
      }
    } catch (_) {}
  }
  function unlockAudio() {
    try {
      const Audio = window.AudioContext || window.webkitAudioContext;
      if (!Audio) return;
      if (!audio) audio = new Audio();
      if (audio.state === 'suspended') audio.resume().catch(() => {});
    } catch (_) {}
  }
  document.addEventListener('pointerdown', () => { if (currentOwner) unlockAudio(); }, {passive: true});
  function beep() {
    if (!audio || audio.state !== 'running') return;
    try {
      const at = audio.currentTime;
      const oscillator = audio.createOscillator(), gain = audio.createGain();
      oscillator.frequency.setValueAtTime(660, at);
      oscillator.frequency.setValueAtTime(880, at + 0.13);
      gain.gain.setValueAtTime(0.001, at);
      gain.gain.exponentialRampToValueAtTime(0.12, at + 0.02);
      gain.gain.exponentialRampToValueAtTime(0.001, at + 0.28);
      oscillator.connect(gain); gain.connect(audio.destination);
      oscillator.start(at); oscillator.stop(at + 0.3);
    } catch (_) {}
  }
  async function handleForeground(payload) {
    try {
      const state = await policy.read('binding');
      const data = payload.data;
      if (!currentOwner || !sameOwner(currentOwner) || !callback ||
          !policy.accepts(state, data) || state.userId !== currentOwner ||
          document.visibilityState !== 'visible') return;
      const target = policy.target(data);
      const key = target.type + ':' + target.id;
      if (seen.has(key)) return;
      seen.set(key, Date.now());
      if (seen.size > 100) seen.delete(seen.keys().next().value);
      if (state.mode === 'AUDIBLE' && target.mode === 'AUDIBLE') beep();
      callback(JSON.stringify({kind: 'foreground', data: target}));
    } catch (_) {}
  }
  async function openPending() {
    try {
      if (!currentOwner || !sameOwner(currentOwner) || !callback) return;
      const target = await policy.lock(async () => {
        if (!currentOwner || !sameOwner(currentOwner)) return null;
        const state = await policy.read('binding');
        const pending = await policy.read('pending');
        if (!pending) return null;
        await policy.remove('pending');
        return pending.expiresAt > Date.now() && policy.accepts(state, pending.target) &&
          state.userId === currentOwner ? pending.target : null;
      });
      if (target && currentOwner === target.userId && sameOwner(currentOwner) && callback) {
        callback(JSON.stringify({kind: 'open', data: target}));
      }
    } catch (_) {}
  }
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.addEventListener('message', event => {
      if (event.data && event.data.kind === 'PF_STAFF_PUSH_OPEN') void openPending();
    });
  }
  window.addEventListener('storage', event => {
    if (event.key === ownerKey && currentOwner && event.newValue !== currentOwner) {
      callback = null; seen.clear();
    }
  });

  window.PFStaffPush = Object.freeze({
    async initialize(userId, expiry, listener) {
      if (!supported()) return 'UNSUPPORTED';
      currentOwner = userId;
      callback = listener;
      const result = await policy.lock(async () => {
        if (currentOwner !== userId) return 'OFF';
        const previous = await policy.read('binding');
        localStorage.setItem(ownerKey, userId);
        if (!policy.active(previous) || previous.userId !== userId ||
            Notification.permission !== 'granted' || expiry <= Date.now()) {
          await policy.remove('binding');
          await policy.remove('pending');
          await closeNotifications();
          return 'OFF';
        }
        // Never extend a saved binding beyond the currently restored session.
        await policy.write('binding', {...previous, expiresAt: Math.min(previous.expiresAt, expiry)});
        return previous.mode;
      });
      if (result !== 'OFF') void openPending();
      return result;
    },
    async prepare(userId, mode, interactive) {
      report('BROWSER','PASS');
      if (!supported() || !sameOwner(userId) || !['AUDIBLE', 'SILENT'].includes(mode)) {
        report('BROWSER','FAIL',new DOMException('Browser unavailable','NotSupportedError'));
        throw new Error('Browser push unavailable');
      }
      if (interactive) unlockAudio();
      await checked('PERMISSION', async () => {
        if (Notification.permission === 'default' && interactive) await Notification.requestPermission();
        if (Notification.permission !== 'granted') throw new DOMException('Permission not granted','NotAllowedError');
      });
      const messaging = await checked('FIREBASE_INIT', getMessaging);
      const reg = await checked('SW_ACTIVE', worker);
      const token = await checked('FCM_TOKEN', () =>
        messaging.getToken({vapidKey: config.vapidKey, serviceWorkerRegistration: reg}));
      if (!sameOwner(userId) || !token) {
        report('FCM_TOKEN','FAIL',new Error('Token unavailable'));
        throw new Error('Account changed or token unavailable');
      }
      return JSON.stringify({token, installationId: installId(true)});
    },
    async bind(userId, installationId, expiry, mode) {
      return policy.lock(async () => {
        if (!sameOwner(userId) || installationId !== installId(false) ||
            expiry <= Date.now() || Notification.permission !== 'granted') throw new Error('Account binding invalid');
        const binding = {userId, installationId, expiresAt: expiry, mode};
        if (!policy.active(binding)) throw new Error('Notification mode invalid');
        await policy.write('binding', binding);
        return true;
      });
    },
    async clear(userId, logout) {
      if (!supported()) return '';
      return policy.lock(async () => {
        const id = installId(false) || '';
        const storedOwner = owner();
        const state = await policy.read('binding');
        // An old tab must not clear a newly logged-in account.
        if (userId && ((storedOwner && storedOwner !== userId) || (state && state.userId !== userId))) return id;
        if (logout) {
          localStorage.removeItem(ownerKey);
          if (!userId || currentOwner === userId) { currentOwner = null; callback = null; seen.clear(); }
        }
        await policy.remove('binding');
        await policy.remove('pending');
        await closeNotifications();
        return id;
      });
    },
    async unsubscribe(userId) {
      if (!supported()) return false;
      return policy.lock(async () => {
        if (owner() && owner() !== userId) return false;
        // Don't revoke a subscription that another tab has already re-enabled.
        if (policy.active(await policy.read('binding'))) return false;
        const reg = registration || await navigator.serviceWorker.getRegistration(workerScope);
        if (reg && reg.scope === new URL(workerScope, location.origin).href) {
          const subscription = await reg.pushManager.getSubscription();
          if (subscription) await subscription.unsubscribe();
        }
        return true;
      });
    },
    dispose(userId) {
      if (currentOwner === userId) { callback = null; currentOwner = null; seen.clear(); }
    }
  });
})();
