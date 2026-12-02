# Чистое развёртывание в отдельном проекте Compose (задание 2.6)
Дата: 2026-12-02T21:54:53+04:00
Проект webdb-clean, новые пустые тома, порты 18080/55442.
```
 Network webdb-clean_default Created 
 Network webdb-clean_default Created 
 Container webdb-clean-db-1 Creating 
 Container webdb-clean-db-1 Created 
 Container webdb-clean-web-1 Creating 
 Container webdb-clean-web-1 Created 
 Container webdb-clean-db-1 Starting 
 Container webdb-clean-db-1 Started 
 Container webdb-clean-db-1 Waiting 
 Container webdb-clean-db-1 Healthy 
 Container webdb-clean-web-1 Starting 
 Container webdb-clean-web-1 Started 
 Container webdb-clean-db-1 Running 
 Container webdb-clean-db-1 Waiting 
 Container webdb-clean-db-1 Healthy 
 Container webdb-clean-migrate-run-af9bcc769a36 Creating 
 Container webdb-clean-migrate-run-af9bcc769a36 Created 
CREATE TABLE
REVOKE
BEGIN
CREATE TABLE
CREATE TABLE
CREATE TABLE
CREATE TABLE
CREATE TABLE
INSERT 0 1
COMMIT
Applied: 001_schema
BEGIN
ALTER TABLE
INSERT 0 1
COMMIT
Applied: 002_task_description
BEGIN
CREATE INDEX
INSERT 0 1
COMMIT
Applied: 003_project_time_index
BEGIN
ALTER TABLE
ALTER TABLE
INSERT 0 1
COMMIT
Applied: 004_unique_constraints
BEGIN
CREATE INDEX
INSERT 0 1
COMMIT
Applied: 005_comments_task_index
(1 row)

UPDATE 1
COMMIT
health/db HTTP 200
{"project_id":1,"tasks":[{"id":6,"title":"Задача 6","status":"done","priority":2,"assignee_id":1,"created_at":"2026-01-02 10:06:00+00"},{"id":5,"title":"�
10
```
