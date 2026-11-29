import {createJarvis} from './jarvis.mjs';

const port = Number(process.env.PORT || 8787);
const server = createJarvis({
  token: process.env.COPILOT_TOKEN,
  apiKey: process.env.OPENAI_API_KEY,
  database: process.env.JARVIS_DB || 'jarvis.sqlite'
});
server.listen(port, '0.0.0.0', () => console.log('JARVIS listening on port ' + port));
