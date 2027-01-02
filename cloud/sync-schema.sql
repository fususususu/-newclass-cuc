CREATE TABLE IF NOT EXISTS sync_devices (
 owner TEXT NOT NULL, device TEXT NOT NULL, platform TEXT NOT NULL,
 seen INTEGER NOT NULL, revoked INTEGER NOT NULL DEFAULT 0,
 PRIMARY KEY(owner,device)
);
CREATE TABLE IF NOT EXISTS sync_history (
 owner TEXT NOT NULL, scope TEXT NOT NULL, version INTEGER NOT NULL,
 stamp INTEGER NOT NULL, device TEXT NOT NULL, box TEXT NOT NULL,
 PRIMARY KEY(owner,scope,version)
);
