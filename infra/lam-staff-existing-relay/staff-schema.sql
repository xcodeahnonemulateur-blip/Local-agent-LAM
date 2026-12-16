CREATE TABLE staff_challenges(digest TEXT PRIMARY KEY, expires_at INTEGER NOT NULL);
CREATE INDEX staff_challenges_expiry ON staff_challenges(expires_at);
CREATE TABLE staff_enrollments(reference TEXT PRIMARY KEY, proof_digest TEXT UNIQUE NOT NULL, subject TEXT NOT NULL, expires_at INTEGER NOT NULL);
CREATE INDEX staff_enrollments_expiry ON staff_enrollments(expires_at);
CREATE TABLE staff_owner(id INTEGER PRIMARY KEY CHECK(id=1), subject TEXT UNIQUE NOT NULL, approved_reference TEXT UNIQUE NOT NULL);
CREATE TABLE staff_sessions(digest TEXT PRIMARY KEY, subject TEXT NOT NULL, owner_ref TEXT NOT NULL, expires_at INTEGER NOT NULL);
CREATE INDEX staff_sessions_expiry ON staff_sessions(expires_at);
CREATE TABLE staff_blocks(device TEXT PRIMARY KEY, created_at INTEGER NOT NULL);
