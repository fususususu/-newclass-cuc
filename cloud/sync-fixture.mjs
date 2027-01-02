import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
export function fixture() {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("./sync-schema.sql", import.meta.url), "utf8"));
  return {
    SYNC_MODE: "accounts",
    DB: {
      prepare: (sql) => ({
        bind: (...a) => ({
          first: () => db.prepare(sql).get(...a),
          run: () => db.prepare(sql).run(...a),
          all: () => ({ results: db.prepare(sql).all(...a) }),
        }),
      }),
    },
    ORIGIN: "https://example.org",
  };
}
