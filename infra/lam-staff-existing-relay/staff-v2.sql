-- Staff LAM v2 (additive). Apply once, after staff-schema.sql.
CREATE TABLE IF NOT EXISTS staff_profiles(subject TEXT PRIMARY KEY, role TEXT NOT NULL CHECK(role IN ('supervisor','admin')),
  name TEXT NOT NULL, joined_at INTEGER NOT NULL, invited_by TEXT);
CREATE TABLE IF NOT EXISTS staff_invites(digest TEXT PRIMARY KEY, created_by TEXT NOT NULL, created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS staff_invites_expiry ON staff_invites(expires_at);
CREATE TABLE IF NOT EXISTS staff_trusted_devices(device TEXT PRIMARY KEY, subject TEXT NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS report_limits(device TEXT PRIMARY KEY, until INTEGER NOT NULL);
-- Report contents for Staff (14 days), written only after the reporter accepted the report.
CREATE TABLE IF NOT EXISTS report_contents(device TEXT NOT NULL, id TEXT NOT NULL, created_at INTEGER NOT NULL, description TEXT NOT NULL,
  reporter TEXT NOT NULL, build TEXT NOT NULL, model TEXT NOT NULL, PRIMARY KEY(device,id));
CREATE TABLE IF NOT EXISTS report_captures(device TEXT NOT NULL, id TEXT NOT NULL, idx INTEGER NOT NULL, created_at INTEGER NOT NULL,
  png TEXT NOT NULL, PRIMARY KEY(device,id,idx));
CREATE TABLE IF NOT EXISTS staff_agent_usage(day INTEGER PRIMARY KEY, n INTEGER NOT NULL);
-- Where each report was posted in Slack (message ts or file ids), to delete it there on request.
CREATE TABLE IF NOT EXISTS report_slack(device TEXT NOT NULL, id TEXT NOT NULL, ts TEXT, files TEXT NOT NULL, PRIMARY KEY(device,id));
