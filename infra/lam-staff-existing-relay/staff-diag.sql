-- Temporary Staff sign-in diagnostic: one counter per reason, no personal data.
-- Drop with: DROP TABLE staff_diag;
CREATE TABLE IF NOT EXISTS staff_diag(reason TEXT PRIMARY KEY, n INTEGER NOT NULL);
