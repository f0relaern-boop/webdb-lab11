<?php
declare(strict_types=1);
require __DIR__ . '/../src/bootstrap.php';
require __DIR__ . '/../src/auth.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
parse_str(parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_QUERY) ?? '', $query);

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

// --- Обработчик 1: список задач проекта (фильтры, limit, устойчивая сортировка) ---
if ($method === 'GET' && preg_match('#^/projects/(\d+)/tasks$#', $path, $m)) {
    $projectId = (int)$m[1];

    $limit = 20;
    if (array_key_exists('limit', $query)) {
        if (!preg_match('/^\d+$/', (string)$query['limit'])) {
            respond(422, ['error' => 'limit_not_integer']);
        }
        $limit = (int)$query['limit'];
        if ($limit < 1 || $limit > 100) {
            respond(422, ['error' => 'limit_out_of_range']);
        }
    }

    // белый список сортировок: значение из запроса никогда не попадает в SQL напрямую
    $sortMap = [
        'created_desc'  => 'created_at DESC, id DESC',
        'priority_desc' => 'priority DESC, id DESC',
        'title_asc'     => 'title ASC, id ASC',
    ];
    $sort = $query['sort'] ?? 'created_desc';
    if (!isset($sortMap[$sort])) {
        respond(422, ['error' => 'unknown_sort']);
    }

    $sql = 'SELECT id, title, status, priority, assignee_id, created_at
            FROM app.tasks WHERE project_id = :pid';
    $params = ['pid' => $projectId];

    if (isset($query['status'])) {
        if (!in_array($query['status'], ['todo','in_progress','done','cancelled'], true)) {
            respond(422, ['error' => 'unknown_status']);
        }
        $sql .= ' AND status = :status';
        $params['status'] = $query['status'];
    }
    if (isset($query['assignee_id'])) {
        if (!preg_match('/^\d+$/', (string)$query['assignee_id'])) {
            respond(422, ['error' => 'assignee_not_integer']);
        }
        $sql .= ' AND assignee_id = :assignee';
        $params['assignee'] = (int)$query['assignee_id'];
    }

    $sql .= ' ORDER BY ' . $sortMap[$sort] . ' LIMIT ' . $limit;
    $stmt = db()->prepare($sql);
    $stmt->execute($params);
    respond(200, ['project_id' => $projectId, 'tasks' => $stmt->fetchAll()]);
}

// --- Обработчик 2: составной объект — задача вместе с комментариями ---
if ($method === 'GET' && preg_match('#^/tasks/(\d+)$#', $path, $m)) {
    $taskId = (int)$m[1];
    $stmt = db()->prepare('SELECT id, project_id, title, status, priority, assignee_id,
                                  attributes, version, description, created_at, updated_at
                           FROM app.tasks WHERE id = :id');
    $stmt->execute(['id' => $taskId]);
    $task = $stmt->fetch();
    if ($task === false) {
        respond(404, ['error' => 'task_not_found']);
    }
    // комментарии читаются одним SELECT — нет N+1
    $c = db()->prepare('SELECT id, author_id, body, created_at
                        FROM app.task_comments WHERE task_id = :id
                        ORDER BY created_at ASC, id ASC');
    $c->execute(['id' => $taskId]);
    $task['comments'] = $c->fetchAll();
    respond(200, $task);
}

// --- Обработчик 3: задача + дочерние комментарии в одной транзакции ---
if ($method === 'POST' && preg_match('#^/projects/(\d+)/tasks$#', $path, $m)) {
    $projectId = (int)$m[1];
    $data = json_body();

    if (!isset($data['title']) || trim((string)$data['title']) === '') {
        respond(422, ['error' => 'title_required']);
    }
    $status   = $data['status']   ?? 'todo';
    $priority = $data['priority'] ?? 3;
    $author   = $data['author_id'] ?? 1;
    $comments = $data['comments'] ?? [];

    if (!in_array($status, ['todo','in_progress','done','cancelled'], true)) {
        respond(422, ['error' => 'unknown_status']);
    }
    if (!is_int($priority) || $priority < 1 || $priority > 5) {
        respond(422, ['error' => 'priority_out_of_range']);
    }
    if (!is_array($comments)) {
        respond(422, ['error' => 'comments_must_be_array']);
    }
    // Содержимое комментариев здесь НЕ проверяем: пустой body должен нарушить
    // CHECK внутри транзакции — только так доказывается откат задачи и первой строки.

    $pdo = db();
    $pdo->beginTransaction();
    try {
        $stmt = $pdo->prepare('INSERT INTO app.tasks (project_id, title, status, priority, assignee_id)
                               VALUES (:pid, :title, :status, :priority, :assignee) RETURNING id');
        $stmt->execute([
            'pid' => $projectId, 'title' => $data['title'], 'status' => $status,
            'priority' => $priority, 'assignee' => $data['assignee_id'] ?? null,
        ]);
        $taskId = (int)$stmt->fetchColumn();

        $ins = $pdo->prepare('INSERT INTO app.task_comments (task_id, author_id, body)
                              VALUES (:tid, :aid, :body)');
        $inserted = 0;
        foreach ($comments as $body) {
            $ins->execute(['tid' => $taskId, 'aid' => $author, 'body' => (string)$body]);
            $inserted++;
        }
        $pdo->commit();
        respond(201, ['status' => 'created', 'task_id' => $taskId, 'comments' => $inserted]);
    } catch (PDOException $e) {
        $pdo->rollBack();   // откатывает задачу и все уже вставленные комментарии
        $sqlstate = $e->getCode();
        $error = $sqlstate === '23514' ? 'comment_body_empty' : 'invalid_data';
        respond(422, ['error' => $error, 'sqlstate' => $sqlstate]);
    }
}

// --- Комментарий к существующей задаче ---
if ($method === 'POST' && preg_match('#^/tasks/(\d+)/comments$#', $path, $m)) {
    $taskId = (int)$m[1];
    $data = json_body();
    if (empty($data['body']) || empty($data['author_id'])) {
        respond(422, ['error' => 'body_and_author_required']);
    }
    $stmt = db()->prepare('INSERT INTO app.task_comments (task_id, author_id, body)
                           VALUES (:tid, :aid, :body) RETURNING id');
    try {
        $stmt->execute(['tid' => $taskId, 'aid' => $data['author_id'], 'body' => $data['body']]);
        respond(201, ['status' => 'created', 'comment_id' => (int)$stmt->fetchColumn()]);
    } catch (PDOException $e) {
        respond(422, ['error' => 'invalid_data', 'sqlstate' => $e->getCode()]);
    }
}

respond(404, ['error' => 'route_not_found']);
