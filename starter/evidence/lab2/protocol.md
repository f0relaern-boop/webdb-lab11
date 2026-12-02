# Протокол развёртывания ЛР 2

## Версия PostgreSQL
```
PostgreSQL 18.7 (Debian 18.7-1.pgdg13+5) on x86_64-pc-linux-gnu, compiled by gcc (Debian 14.2.0-19) 14.2.0, 64-bit
```

## Каталог данных
```
/var/lib/postgresql/18/docker
```

## Роли
```
lab_admin|t|t|t
lab_owner|f|f|f
web_app|f|f|f
```

## Повторный запуск миграций
```
 Container webdb-student-db-1 Running 
 Container webdb-student-db-1 Waiting 
 Container webdb-student-db-1 Healthy 
 Container webdb-student-migrate-run-4f3cc4c2df10 Creating 
 Container webdb-student-migrate-run-4f3cc4c2df10 Created 
NOTICE:  relation "schema_migrations" already exists, skipping
CREATE TABLE
REVOKE
Already applied: 001_schema
Already applied: 002_task_description
Already applied: 003_project_time_index
Already applied: 004_unique_constraints
Already applied: 005_comments_task_index
```

## История миграций
```
001_schema|2026-11-10 15:20:24.913614+00
002_task_description|2026-11-26 05:52:05.807531+00
003_project_time_index|2026-11-26 05:56:58.269414+00
004_unique_constraints|2026-11-27 01:47:02.946755+00
005_comments_task_index|2026-12-02 17:47:19.060981+00
```

## Владельцы индексов app
```
projects_owner_name_key|lab_owner
projects_pkey|lab_owner
schema_migrations_pkey|lab_owner
task_comments_pkey|lab_owner
task_comments_task_idx|lab_owner
task_history_pkey|lab_owner
tasks_pkey|lab_owner
tasks_project_time_idx|lab_owner
users_name_key|lab_owner
users_pkey|lab_owner
```

## Отказ DDL для web_app
```
ERROR:  permission denied for schema app
LINE 1: CREATE TABLE app.evil(id int)
                     ^
ERROR:  must be owner of table tasks
 count 
-------
    12
(1 row)

```

## Образы
```
CONTAINER             REPOSITORY          TAG                 PLATFORM            IMAGE ID            SIZE                CREATED
webdb-student-db-1    postgres            18                  linux/amd64         c69930380214        670MB               8 days ago
webdb-student-web-1   webdb-student-web   latest              linux/amd64         0b7be9462dc1        744MB               4 days ago
sha256:c699303802144847d238196173655dbbecf7a96aeca1565f2b02eb671a1f0b6b postgres@sha256:c699303802144847d238196173655dbbecf7a96aeca1565f2b02eb671a1f0b6b
```
