/* Separate scope /staff/push/: never takes control of the Staff PWA shell. */
importScripts('staff-push-config.js', 'staff-push-policy.js');
const pfPolicy = self.PFStaffPushPolicy;
self.addEventListener('install', event => event.waitUntil(self.skipWaiting()));
self.addEventListener('notificationclick', event => {
  const payload = event.notification.data;
  if (!payload || payload.kind !== 'PF_STAFF_PUSH') return;
  event.stopImmediatePropagation();
  event.notification.close();
  event.waitUntil((async () => {
    const accepted = await pfPolicy.lock(async () => {
      const state = await pfPolicy.read('binding');
      if (!pfPolicy.accepts(state, payload.target)) return false;
      await pfPolicy.write('pending', {target: pfPolicy.target(payload.target), expiresAt: Date.now() + 120000});
      return true;
    });
    if (!accepted) return;
    const windows = await self.clients.matchAll({type: 'window', includeUncontrolled: true});
    const client = windows.find(c => {
      const url = new URL(c.url);
      return url.origin === self.location.origin && (url.pathname === '/staff' || url.pathname === '/staff/');
    });
    if (client) {
      await client.focus();
      client.postMessage({kind: 'PF_STAFF_PUSH_OPEN'});
    } else {
      await self.clients.openWindow('/staff/');
    }
  })().catch(() => {}));
});
// Custom click handler is installed before Firebase imports.
importScripts('firebase-vendor/firebase-app-compat.js', 'firebase-vendor/firebase-messaging-compat.js');
firebase.initializeApp(self.PFStaffPushConfig.app, 'pharmaflow-staff-web');
const pfMessaging = firebase.app('pharmaflow-staff-web').messaging();
pfMessaging.onBackgroundMessage(async payload => {
  try {
    await pfPolicy.lock(async () => {
      const state = await pfPolicy.read('binding');
      const n = pfPolicy.notification(state, payload.data);
      if (n) await self.registration.showNotification(n.title, n.options);
    });
  } catch (_) {
    // No readable account binding: do not display a stale account's message.
  }
});
