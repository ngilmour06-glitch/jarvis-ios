// Pairing link from the JARVIS app: https://<server>/#jarvis-pair=<base64url JSON>.
// The fragment never reaches any server. It is removed from the address bar at once,
// and nothing is saved until Noah confirms on the settings page.
(() => {
  const prefix = '#jarvis-pair=';
  if (!location.hash.startsWith(prefix)) return;
  const raw = location.hash.slice(prefix.length);
  history.replaceState(null, '', location.pathname + location.search);
  try {
    const json = atob(raw.replace(/-/g, '+').replace(/_/g, '/'));
    const {server, token} = JSON.parse(json);
    if (typeof server !== 'string' || typeof token !== 'string') return;
    if (new URL(server).origin !== location.origin) return;
    browser.runtime.sendMessage({type: 'pair', server: location.origin, token});
  } catch { /* ignore malformed links */ }
})();
