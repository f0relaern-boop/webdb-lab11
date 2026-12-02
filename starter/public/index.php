<?php
declare(strict_types=1);
require __DIR__ . '/../src/bootstrap.php';
require __DIR__ . '/../src/tasks.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);

// Контекст пользователя ЛР2 задаётся конфигурацией сервера (задание 2.3).
// В ЛР4 заменяется на lab_user() из src/auth.php.
function current_user_id(): int {
    return (int)(getenv('APP_USER_ID') ?: 1);
}

function reject_client_author(array $data): void {
    if (array_key_exists('author_id', $data) && (int)$data['author_id'] !== current_user_id()) {
        respond(422, ['error' => 'author_id_not_allowed']);
    }
}

if ($method === 'GET' && $path === '/health') {
    respond(200, ['status' => 'ok']);
}
if ($method === 'GET' && $path === '/health/db') {
    try {
        db()->query('SELECT 1')->fetchColumn();
        respond(200, ['status' => 'ok', 'database' => 'available']);
    } catch (PDOException $error) {
        error_log('Database health check failed');
        respond(503, ['error' => 'database_unavailable']);
    }
}

// Маршрут 1: список задач проекта.
if ($method === 'GET' && preg_match('#^/projects/(\d+)/tasks$#', $path, $m)) {
    $pid = (int)$m[1];
    $limit = 20;
    if (isset($_GET['limit'])) {
        if (!ctype_digit($_GET['limit']) || (int)$_GET['limit'] < 1 || (int)$_GET['limit'] > 100) {
            respond(422, ['error' => 'limit_out_of_range']);
        }
        $limit = (int)$_GET['limit'];
    }
    $sortMap = [
        'created_desc'  => 'ORDER BY created_at DESC, id DESC',
        'priority_desc' => 'ORDER BY priority DESC, id DESC',
        'title_asc'     => 'ORDER BY title ASC, id ASC',
    ];
    $sort = $_GET['sort'] ?? 'created_desc';
    if (!isset($sortMap[$sort])) { respond(422, ['error' => 'unknown_sort']); }
    $f = [];
    if (isset($_GET['status']) && $_GET['status'] !== '') {
        if (!in_array($_GET['status'], ['todo','in_progress','done','cancelled'], true)) {
            respond(422, ['error' => 'unknown_status']);
        }
        $f['status'] = $_GET['status'];
    }
    if (isset($_GET['assignee_id']) && $_GET['assignee_id'] !== '') {
        if (!ctype_digit($_GET['assignee_id'])) { respond(422, ['error' => 'assignee_not_integer']); }
        $f['assignee_id'] = (int)$_GET['assignee_id'];
    }
    $tasks = tasks_list(db(), $pid, $f, $sortMap[$sort], $limit);
    if ($tasks === [] && !project_exists(db(), $pid)) { respond(404, ['error' => 'project_not_found']); }
    respond(200, ['project_id' => $pid, 'tasks' => $tasks]);
}

// Маршрут 2: составной объект, два запроса, без N+1.
if ($method === 'GET' && preg_match('#^/tasks/(\d+)$#', $path, $m)) {
    $id = (int)$m[1];
    $task = task_find(db(), $id);
    if ($task === null) { respond(404, ['error' => 'task_not_found']); }
    $task['comments'] = task_comments(db(), $id);
    respond(200, $task);
}

// Маршрут 3: задача и комментарии одной транзакцией.
if ($method === 'POST' && preg_match('#^/projects/(\d+)/tasks$#', $path, $m)) {
    $pid = (int)$m[1];
    $data = json_body();
    reject_client_author($data);
    if (!isset($data['title']) || trim((string)$data['title']) === '') {
        respond(422, ['error' => 'title_required']);
    }
    $status = $data['status'] ?? 'todo';
    $priority = $data['priority'] ?? 3;
    $comments = $data['comments'] ?? [];
    if (!in_array($status, ['todo','in_progress','done','cancelled'], true)) {
        respond(422, ['error' => 'unknown_status']);
    }
    if (!is_int($priority) || $priority < 1 || $priority > 5) {
        respond(422, ['error' => 'priority_out_of_range']);
    }
    if (!is_array($comments)) { respond(422, ['error' => 'comments_must_be_array']); }
    if (!project_exists(db(), $pid)) { respond(404, ['error' => 'project_not_found']); }
    // Содержимое комментариев намеренно не валидируется в PHP:
    // пустой body нарушает CHECK внутри транзакции и доказывает полный откат.
    try {
        $r = task_create_with_comments(db(), $pid, (string)$data['title'], $status, $priority,
             isset($data['assignee_id']) ? (int)$data['assignee_id'] : null, current_user_id(), $comments);
        respond(201, ['status' => 'created'] + $r);
    } catch (PDOException $e) {
        error_log('Transaction failed: ' . $e->getCode());
        $st = $e->getCode();
        $err = match ($st) {
            '23514' => 'comment_body_empty',
            '23503' => 'invalid_reference',
            '23505' => 'duplicate_value',
            default => 'invalid_data',
        };
        respond(422, ['error' => $err, 'sqlstate' => $st]);
    }
}

// Дополнительный маршрут: комментарий к существующей задаче.
if ($method === 'POST' && preg_match('#^/tasks/(\d+)/comments$#', $path, $m)) {
    $id = (int)$m[1];
    $data = json_body();
    reject_client_author($data);
    if (!isset($data['body']) || trim((string)$data['body']) === '') {
        respond(422, ['error' => 'body_required']);
    }
    if (task_find(db(), $id) === null) { respond(404, ['error' => 'task_not_found']); }
    try {
        $cid = comment_add(db(), $id, current_user_id(), (string)$data['body']);
        respond(201, ['status' => 'created', 'comment_id' => $cid]);
    } catch (PDOException $e) {
        error_log('Comment creation failed: ' . $e->getCode());
        respond(422, ['error' => 'invalid_data', 'sqlstate' => $e->getCode()]);
    }
}

respond(404, ['error' => 'route_not_found', 'method' => $method, 'path' => $path]);
