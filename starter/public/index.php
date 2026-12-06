<?php
declare(strict_types=1);
require __DIR__ . '/../src/bootstrap.php';
require __DIR__ . '/../src/auth.php';
require __DIR__ . '/../src/tasks.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
$STATUSES = ['todo','in_progress','done','cancelled'];

function reject_substitution(array $data): void {
    foreach (['owner_id','assignee_id','changed_by','author_id'] as $k) {
        if (array_key_exists($k, $data)) { respond(422, ['error' => 'field_not_allowed', 'field' => $k]); }
    }
}

if ($method === 'GET' && $path === '/health') { respond(200, ['status' => 'ok']); }
if ($method === 'GET' && $path === '/health/db') {
    try { db()->query('SELECT 1')->fetchColumn(); respond(200, ['status' => 'ok', 'database' => 'available']); }
    catch (PDOException $e) { error_log('health failed'); respond(503, ['error' => 'database_unavailable']); }
}

if ($method === 'GET' && preg_match('#^/projects/(\d+)/tasks$#', $path, $m)) {
    $u = lab_user(); $pid = (int)$m[1];
    if (!project_exists(db(), $pid)) { respond(404, ['error' => 'project_not_found']); }
    if (!project_participant(db(), $pid, $u)) { respond(403, ['error' => 'forbidden']); }
    $limit = 20;
    if (isset($_GET['limit'])) {
        if (!ctype_digit($_GET['limit']) || (int)$_GET['limit'] < 1 || (int)$_GET['limit'] > 100) { respond(422, ['error' => 'limit_out_of_range']); }
        $limit = (int)$_GET['limit'];
    }
    $sortMap = ['created_desc'=>'ORDER BY created_at DESC, id DESC','priority_desc'=>'ORDER BY priority DESC, id DESC','title_asc'=>'ORDER BY title ASC, id ASC'];
    $sort = $_GET['sort'] ?? 'created_desc';
    if (!isset($sortMap[$sort])) { respond(422, ['error' => 'unknown_sort']); }
    $f = [];
    if (isset($_GET['status']) && $_GET['status'] !== '') {
        if (!in_array($_GET['status'], $STATUSES, true)) { respond(422, ['error' => 'unknown_status']); }
        $f['status'] = $_GET['status'];
    }
    if (isset($_GET['assignee_id']) && $_GET['assignee_id'] !== '') {
        if (!ctype_digit($_GET['assignee_id'])) { respond(422, ['error' => 'assignee_not_integer']); }
        $f['assignee_id'] = (int)$_GET['assignee_id'];
    }
    respond(200, ['project_id' => $pid, 'tasks' => tasks_list(db(), $pid, $f, $sortMap[$sort], $limit)]);
}

if ($method === 'GET' && preg_match('#^/tasks/(\d+)$#', $path, $m)) {
    $u = lab_user(); $id = (int)$m[1];
    $task = task_find(db(), $id);
    if ($task === null) { respond(404, ['error' => 'task_not_found']); }
    if (!task_accessible($task, (int)task_project_owner(db(), $id), $u)) { respond(403, ['error' => 'forbidden']); }
    $task['comments'] = task_comments(db(), $id);
    respond(200, $task);
}

if ($method === 'POST' && preg_match('#^/projects/(\d+)/tasks$#', $path, $m)) {
    $u = lab_user(); $pid = (int)$m[1]; $data = json_body();
    reject_substitution($data);
    if (!isset($data['title']) || trim((string)$data['title']) === '') { respond(422, ['error' => 'title_required']); }
    $status = $data['status'] ?? 'todo'; $priority = $data['priority'] ?? 3; $comments = $data['comments'] ?? [];
    if (!in_array($status, $STATUSES, true)) { respond(422, ['error' => 'unknown_status']); }
    if (!is_int($priority) || $priority < 1 || $priority > 5) { respond(422, ['error' => 'priority_out_of_range']); }
    if (!is_array($comments)) { respond(422, ['error' => 'comments_must_be_array']); }
    if (!project_exists(db(), $pid)) { respond(404, ['error' => 'project_not_found']); }
    if (!project_participant(db(), $pid, $u)) { respond(403, ['error' => 'forbidden']); }
    try {
        $r = task_create_with_comments(db(), $pid, (string)$data['title'], $status, $priority, null, (int)$u['id'], $comments);
        respond(201, ['status' => 'created'] + $r);
    } catch (PDOException $e) {
        error_log('create failed: ' . $e->getCode());
        $err = match ($e->getCode()) { '23514'=>'comment_body_empty','23503'=>'invalid_reference','23505'=>'duplicate_value',default=>'invalid_data' };
        respond(422, ['error' => $err, 'sqlstate' => $e->getCode()]);
    }
}

if ($method === 'POST' && preg_match('#^/tasks/(\d+)/comments$#', $path, $m)) {
    $u = lab_user(); $id = (int)$m[1]; $data = json_body();
    reject_substitution($data);
    if (!isset($data['body']) || trim((string)$data['body']) === '') { respond(422, ['error' => 'body_required']); }
    $task = task_find(db(), $id);
    if ($task === null) { respond(404, ['error' => 'task_not_found']); }
    if (!task_accessible($task, (int)task_project_owner(db(), $id), $u)) { respond(403, ['error' => 'forbidden']); }
    try { $cid = comment_add(db(), $id, (int)$u['id'], (string)$data['body']); respond(201, ['status'=>'created','comment_id'=>$cid]); }
    catch (PDOException $e) { error_log('comment failed: ' . $e->getCode()); respond(422, ['error'=>'invalid_data','sqlstate'=>$e->getCode()]); }
}

if ($method === 'PATCH' && preg_match('#^/tasks/(\d+)$#', $path, $m)) {
    $u = lab_user(); $id = (int)$m[1]; $data = json_body();
    reject_substitution($data);
    if (!isset($data['status']) || !in_array($data['status'], $STATUSES, true)) { respond(422, ['error' => 'unknown_status']); }
    if (!isset($data['version']) || !is_int($data['version']) || $data['version'] < 1) { respond(422, ['error' => 'version_required']); }
    $task = task_find(db(), $id);
    if ($task === null) { respond(404, ['error' => 'task_not_found']); }
    if (!task_accessible($task, (int)task_project_owner(db(), $id), $u)) { respond(403, ['error' => 'forbidden']); }
    // Совпадение нового статуса с текущим намеренно не проверяется в PHP:
    // CHECK task_history_transition_check отклонит запись истории ПОСЛЕ UPDATE -> полный откат.
    try {
        $r = task_change_status(db(), $id, $data['version'], $data['status'], (int)$u['id']);
        if ($r['conflict']) { respond(409, ['error' => 'version_conflict']); }
        unset($r['conflict']);
        respond(200, ['status' => 'updated'] + $r);
    } catch (PDOException $e) {
        error_log('patch failed: ' . $e->getCode());
        $err = match ($e->getCode()) { '23514'=>'same_status_transition', default=>'invalid_data' };
        respond(422, ['error' => $err, 'sqlstate' => $e->getCode()]);
    }
}

respond(404, ['error' => 'route_not_found', 'method' => $method, 'path' => $path]);
