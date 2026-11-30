const endpoint = document.querySelector('#endpoint');
const token = document.querySelector('#token');
const feedback = document.querySelector('#status');

(async () => {
  const config = await browser.storage.local.get(['endpoint', 'token', 'pairing']);
  endpoint.value = config.endpoint || '';
  token.value = config.token || '';
  const pairing = config.pairing;
  if (pairing && Date.now() - pairing.at < 5 * 60 * 1000) {
    endpoint.value = pairing.server;
    token.value = pairing.token;
    feedback.textContent = 'The JARVIS app sent these settings for ' + pairing.server + '. Tap Save to confirm.';
  }
  if (pairing) await browser.storage.local.remove('pairing');
})().catch(() => { feedback.textContent = 'Could not load settings.'; });

document.querySelector('form').addEventListener('submit', async event => {
  event.preventDefault();
  try {
    const url = new URL(endpoint.value);
    if (url.protocol !== 'https:' || url.username || url.password) {
      throw new Error('Enter an HTTPS endpoint without embedded credentials.');
    }
    if (token.value.trim().length < 32) throw new Error('The token must be at least 32 characters.');
    await browser.storage.local.set({endpoint: url.origin, token: token.value.trim()});
    feedback.textContent = 'Saved. Return to a webpage and open JARVIS.';
  } catch (error) {
    feedback.textContent = error.message;
  }
});
