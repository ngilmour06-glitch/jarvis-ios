const endpoint = document.querySelector('#endpoint');
const token = document.querySelector('#token');
const feedback = document.querySelector('#status');

(async () => {
  const config = await browser.storage.local.get(['endpoint', 'token']);
  endpoint.value = config.endpoint || '';
  token.value = config.token || '';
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
