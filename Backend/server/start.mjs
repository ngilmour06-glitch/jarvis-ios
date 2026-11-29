import {makeServer} from './server.mjs';

const port = Number(process.env.PORT || 8787);
const server = makeServer({
  accessToken: process.env.COPILOT_TOKEN,
  apiKey: process.env.OPENAI_API_KEY,
  model: process.env.OPENAI_MODEL || undefined
});
server.listen(port, '0.0.0.0', () => console.log('Safari Copilot server listening on port ' + port));
