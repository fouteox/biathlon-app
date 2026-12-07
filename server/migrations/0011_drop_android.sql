-- The Android app is gone (#166): the deployed code no longer writes its devices, their alerts
-- or the races' FCM topics, and no longer names `platform`. Those rows and Google's access token
-- are deleted, and the tables are iOS only again, as before migrations 0009 and 0010. SQLite
-- can't drop a column used in a constraint nor change a constraint in place: the three tables
-- are rebuilt, their iOS rows kept.
DELETE FROM settings WHERE key = 'google_access_token';

CREATE TABLE devices_ios (
  -- An APNs device token (hex).
  token TEXT PRIMARY KEY,
  environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
  -- JSON array of IBU category ids: SM (men), SW (women), MX (mixed).
  categories TEXT NOT NULL,
  cancellation INTEGER NOT NULL,
  rescheduling INTEGER NOT NULL,
  locale TEXT NOT NULL,
  time_zone TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  app_attest_key_id TEXT REFERENCES app_attest_keys (key_id)
);
INSERT INTO devices_ios
  (token, environment, categories, cancellation, rescheduling, locale, time_zone, updated_at, app_attest_key_id)
  SELECT token, environment, categories, cancellation, rescheduling, locale, time_zone, updated_at, app_attest_key_id
  FROM devices WHERE platform = 'ios';
DROP TABLE devices;
ALTER TABLE devices_ios RENAME TO devices;
CREATE INDEX devices_by_app_attest_key ON devices (app_attest_key_id);

CREATE TABLE outbox_ios (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  token TEXT NOT NULL,
  environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
  kind TEXT NOT NULL CHECK (kind IN ('cancelled', 'rescheduled')),
  race_id TEXT NOT NULL,
  race_name TEXT NOT NULL,
  start_time TEXT NOT NULL,
  locale TEXT NOT NULL,
  time_zone TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
INSERT INTO outbox_ios
  (id, token, environment, kind, race_id, race_name, start_time, locale, time_zone, attempts, created_at)
  SELECT id, token, environment, kind, race_id, race_name, start_time, locale, time_zone, attempts, created_at
  FROM outbox WHERE platform = 'ios';
DROP TABLE outbox;
ALTER TABLE outbox_ios RENAME TO outbox;

CREATE TABLE live_channels_apns (
  race_id TEXT NOT NULL REFERENCES races (id),
  environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
  -- Base64 identifier from the apns-channel-id response header.
  channel_id TEXT NOT NULL,
  state TEXT NOT NULL,
  published_at INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  ended_at INTEGER,
  end_sent_at INTEGER,
  deleted_at INTEGER,
  attempted_at INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (race_id, environment)
);
INSERT INTO live_channels_apns
  (race_id, environment, channel_id, state, published_at, created_at, ended_at, end_sent_at, deleted_at, attempted_at)
  SELECT race_id, environment, channel_id, state, published_at, created_at, ended_at, end_sent_at, deleted_at, attempted_at
  FROM live_channels WHERE environment <> 'fcm';
DROP TABLE live_channels;
ALTER TABLE live_channels_apns RENAME TO live_channels;
