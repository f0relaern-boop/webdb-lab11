ALTER TABLE app.users ADD CONSTRAINT users_name_key UNIQUE (name);
ALTER TABLE app.projects ADD CONSTRAINT projects_owner_name_key UNIQUE (owner_id, name);
