-- The circuits each device gets alerts for, by the level of their calendar (`Events?Level=`,
-- `CIRCUITS` in src/archiver.ts), as a JSON array: the World Cup's alone for the devices
-- registered before the IBU Cup, which only an app version that follows it sends.
ALTER TABLE devices ADD COLUMN levels TEXT NOT NULL DEFAULT '["1"]';
