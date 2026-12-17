-- Staff LAM v2 (additive). Apply once, after staff-schema.sql.
CREATE TABLE IF NOT EXISTS staff_profiles(subject TEXT PRIMARY KEY, role TEXT NOT NULL CHECK(role IN ('supervisor','admin')),
  name TEXT NOT NULL, joined_at INTEGER NOT NULL, invited_by TEXT);
CREATE TABLE IF NOT EXISTS staff_invites(digest TEXT PRIMARY KEY, created_by TEXT NOT NULL, created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS staff_invites_expiry ON staff_invites(expires_at);
CREATE TABLE IF NOT EXISTS staff_trusted_devices(device TEXT PRIMARY KEY, subject TEXT NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS report_limits(device TEXT PRIMARY KEY, until INTEGER NOT NULL);
