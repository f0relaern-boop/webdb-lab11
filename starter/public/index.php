<?php
declare(strict_types=1);
require __DIR__ . '/../src/bootstrap.php';
require __DIR__ . '/../src/auth.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);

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

// --- Обработчик 1: Получить список задач проекта ---
if ($method === 'GET' && preg_match('#^/projects/(\d+)/tasks$#', $path, $matches)) {
    $projectId = (int)$matches[1];
    $stmt = db()->prepare('SELECT id, title, status, priority, assignee_id, created_at FROM app.tasks WHERE project_id = :pid ORDER BY created_at DESC, id DESC');
    $stmt->execute(['pid' => $projectId]);
    $tasks = $stmt->fetchAll();
    respond(200, ['project_id' => $projectId, 'tasks' => $tasks]);
}

// --- Обработчик 2: Создать задачу в проекте ---
if ($method === 'POST' && preg_match('#^/projects/(\d+)/tasks$#', $path, $matches)) {
    $projectId = (int)$matches[1];
    $data = json_body();
    
    if (empty($data['title'])) {
        respond(422, ['error' => 'title_required']);
    }
    $status = $data['status'] ?? 'todo';
    $priority = $data['priority'] ?? 3;
    
    $stmt = db()->prepare('INSERT INTO app.tasks (project_id, title, status, priority, assignee_id) VALUES (:pid, :title, :status, :priority, :assignee) RETURNING id');
    try {
        $stmt->execute([
            'pid' => $projectId,
            'title' => $data['title'],
            'status' => $status,
            'priority' => $priority,
            'assignee' => $data['assignee_id'] ?? null
        ]);
        $newId = $stmt->fetchColumn();
        respond(201, ['status' => 'created', 'task_id' => $newId]);
    } catch (PDOException $e) {
        respond(400, ['error' => 'invalid_data', 'details' => $e->getMessage()]);
    }
}

// --- Обработчик 3: Добавить комментарий к задаче ---
if ($method === 'POST' && preg_match('#^/tasks/(\d+)/comments$#', $path, $matches)) {
    $taskId = (int)$matches[1];
    $data = json_body();
    
    if (empty($data['body']) || empty($data['author_id'])) {
        respond(422, ['error' => 'body_and_author_required']);
    }
    
    $stmt = db()->prepare('INSERT INTO app.task_comments (task_id, author_id, body) VALUES (:tid, :aid, :body) RETURNING id');
    try {
        $stmt->execute([
            'tid' => $taskId,
            'aid' => $data['author_id'],
            'body' => $data['body']
        ]);
        $commentId = $stmt->fetchColumn();
        respond(201, ['status' => 'created', 'comment_id' => $commentId]);
    } catch (PDOException $e) {
        respond(400, ['error' => 'invalid_data', 'details' => $e->getMessage()]);
    }
}

respond(404, ['error' => 'route_not_found']);