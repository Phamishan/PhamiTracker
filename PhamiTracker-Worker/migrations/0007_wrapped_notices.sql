-- "Your Wrapped is ready": one notification per phone, game and split/act/season, at a random
-- time in its last week.

-- The phone's own linked accounts (JSON [{game, playerId}]), sent with its notification settings.
ALTER TABLE devices ADD COLUMN accounts TEXT;

CREATE TABLE wrapped_notices (
  token TEXT NOT NULL REFERENCES devices (token) ON DELETE CASCADE,
  game TEXT NOT NULL,
  period TEXT NOT NULL,      -- the split/act/season's name and end, so each one is notified once
  sent_at INTEGER NOT NULL,
  PRIMARY KEY (token, game, period)
);
