import {DatabaseSync} from 'node:sqlite';

// SQLite store for running on one machine. Every method is async so it can be
// swapped for the Postgres store without changing the server.
export function sqliteStore(file) {
  const db = new DatabaseSync(file);
  db.exec(`CREATE TABLE IF NOT EXISTS messages (
    id INTEGER PRIMARY KEY, role TEXT NOT NULL, text TEXT NOT NULL,
    state TEXT, result TEXT, lease TEXT, expires INTEGER
  )`);
  // Additive migrations. Existing rows belong to conversation 1.
  db.exec(`CREATE TABLE IF NOT EXISTS conversations (
    id INTEGER PRIMARY KEY, title TEXT NOT NULL, created INTEGER NOT NULL,
    updated INTEGER NOT NULL, archived INTEGER NOT NULL DEFAULT 0
  )`);
  const columns = db.prepare('PRAGMA table_info(messages)').all().map(c => c.name);
  if (!columns.includes('conversation')) db.exec('ALTER TABLE messages ADD COLUMN conversation INTEGER');
  db.exec('CREATE INDEX IF NOT EXISTS messages_conversation ON messages (conversation, id)');
  if (!db.prepare('SELECT 1 FROM conversations WHERE id=1').get()) {
    const now = Date.now();
    db.prepare('INSERT INTO conversations (id,title,created,updated) VALUES (1,?,?,?)').run('Main', now, now);
  }
  db.exec('UPDATE messages SET conversation=1 WHERE conversation IS NULL');
  db.exec(`CREATE TABLE IF NOT EXISTS memories (
    id INTEGER PRIMARY KEY, text TEXT NOT NULL, created INTEGER NOT NULL
  )`);

  const q = sql => db.prepare(sql);
  const recentIn = q(`SELECT id,role,text,state,result FROM messages WHERE conversation=? ORDER BY id DESC LIMIT ?`);
  const recentAll = q('SELECT id,role,text,state,result FROM messages ORDER BY id DESC LIMIT ?');
  const insert = q('INSERT INTO messages (role,text,state,conversation) VALUES (?,?,?,?)');
  const touch = q('UPDATE conversations SET updated=? WHERE id=?');
  const live = q('SELECT id,title FROM conversations WHERE id=? AND archived=0');

  return {
    async recent(conversation, limit = 50) {
      return (conversation ? recentIn.all(conversation, limit) : recentAll.all(limit)).reverse();
    },
    async conversation(id) { return live.get(id) || null; },
    async conversations() {
      return q(`SELECT id,title,updated FROM conversations WHERE archived=0
        ORDER BY updated DESC, id DESC LIMIT 200`).all();
    },
    async createConversation(title, now) {
      return Number(q('INSERT INTO conversations (title,created,updated) VALUES (?,?,?)').run(title, now, now).lastInsertRowid);
    },
    async renameConversation(id, title) { q('UPDATE conversations SET title=? WHERE id=?').run(title, id); },
    async archiveConversation(id) { q('UPDATE conversations SET archived=1 WHERE id=?').run(id); },
    async queueTask(conversation, prompt, now) {
      const id = Number(insert.run('user', prompt, 'queued', conversation).lastInsertRowid);
      touch.run(now, conversation);
      return id;
    },
    async task(id) {
      return q(`SELECT id,text AS prompt,state,result,conversation FROM messages
        WHERE id=? AND state IS NOT NULL`).get(id) || null;
    },
    async tasks(now) {
      return q(`SELECT id,text AS prompt,state,conversation FROM messages
        WHERE state='queued' OR (state='running' AND expires<?) ORDER BY id LIMIT 20`).all(now);
    },
    async claim(id, lease, expires, now) {
      return q(`UPDATE messages SET state='running',lease=?,expires=?
        WHERE id=? AND (state='queued' OR (state='running' AND expires<?))
        RETURNING id,text`).get(lease, expires, id, now) || null;
    },
    async finish(id, lease, result) {
      return q(`UPDATE messages SET state='done',result=?,lease=NULL,expires=NULL
        WHERE id=? AND state='running' AND lease=?`).run(result, id, lease).changes > 0;
    },
    async saveExchange(conversation, prompt, answer, now, autoTitle) {
      db.exec('BEGIN');
      try {
        const first = !q('SELECT 1 FROM messages WHERE conversation=? LIMIT 1').get(conversation);
        insert.run('user', prompt, null, conversation);
        insert.run('assistant', answer, null, conversation);
        touch.run(now, conversation);
        if (first && live.get(conversation)?.title === 'New conversation') {
          q('UPDATE conversations SET title=? WHERE id=?').run(autoTitle, conversation);
        }
        db.exec('COMMIT');
      } catch (error) { db.exec('ROLLBACK'); throw error; }
    },
    async memories() { return q('SELECT id,text,created FROM memories ORDER BY id DESC LIMIT 100').all(); },
    async addMemory(text, now) {
      return Number(q('INSERT INTO memories (text,created) VALUES (?,?)').run(text, now).lastInsertRowid);
    },
    async deleteMemory(id) { return q('DELETE FROM memories WHERE id=?').run(id).changes > 0; }
  };
}
