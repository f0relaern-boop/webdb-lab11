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

// --- Обработчик 1: список задач проекта (фильтры, limit, сортировка) ---
if ($method === 'GET' && preg_match('#^/projects/(\d+)/tasks$#', $path, $matches)) {
    $projectId = (int)$matches[1];
    
    // Валидация limit
    $limit = 20;
    if (isset($_GET['limit'])) {
        if (!ctype_digit($_GET['limit']) || (int)$_GET['limit'] < 1 || (int)$_GET['limit'] > 100) {
            respond(422, ['error' => 'limit_out_of_range']);
        }
        $limit = (int)$_GET['limit'];
    }
    
    // Валидация sort (whitelist)
    $sort = 'created_desc';
    if (isset($_GET['sort'])) {
        if (!in_array($_GET['sort'], ['created_desc', 'priority_desc', 'title_asc'])) {
            respond(422, ['error' => 'unknown_sort']);
        }
        $sort = $_GET['sort'];
    }
    
    // Безопасная подстановка сортировки
    $orderMap = [
        'created_desc' => 'ORDER BY created_at DESC, id DESC',
        'priority_desc' => 'ORDER BY priority DESC, id DESC',
        'title_asc' => 'ORDER BY title ASC, id ASC'
    ];
    
    // Построение WHERE с фильтрами
    $where = 'WHERE project_id = :pid';
    $params = [':pid' => $projectId];
    
    // Фильтр по статусу
    if (isset($_GET['status']) && $_GET['status'] !== '') {
        $validStatuses = ['todo', 'in_progress', 'done', 'cancelled'];
        if (!in_array($_GET['status'], $validStatuses)) {
            respond(422, ['error' => 'invalid_status']);
        }
        $where .= ' AND status = :status';
        $params[':status'] = $_GET['status'];
    }
    
    // Фильтр по исполнителю
    if (isset($_GET['assignee_id']) && $_GET['assignee_id'] !== '') {
        if (!ctype_digit($_GET['assignee_id'])) {
            respond(422, ['error' => 'invalid_assignee_id']);
        }
        $where .= ' AND assignee_id = :assignee_id';
        $params[':assignee_id'] = (int)$_GET['assignee_id'];
    }
    
    $sql = "SELECT id, title, status, priority, assignee_id, created_at 
            FROM app.tasks 
            {$where} 
            {$orderMap[$sort]} 
            LIMIT :limit";
    $params[':limit'] = $limit;
    
    $stmt = db()->prepare($sql);
    $stmt->execute($params);
    $tasks = $stmt->fetchAll(PDO::FETCH_ASSOC);
    
    respond(200, ['project_id' => $projectId, 'tasks' => $tasks]);
}

// --- Обработчик 2: чтение составного объекта (задача + комментарии) ---
if ($method === 'GET' && preg_match('#^/tasks/(\d+)$#', $path, $matches)) {
    $taskId = (int)$matches[1];
    
    $stmt = db()->prepare('SELECT * FROM app.tasks WHERE id = :id');
    $stmt->execute(['id' => $taskId]);
    $task = $stmt->fetch(PDO::FETCH_ASSOC);
    
    if (!$task) {
        respond(404, ['error' => 'task_not_found']);
    }
    
    // Загружаем комментарии одним запросом (нет N+1)
    $stmt = db()->prepare('SELECT id, author_id, body, created_at 
                           FROM app.task_comments 
                           WHERE task_id = :task_id 
                           ORDER BY created_at, id');
    $stmt->execute(['task_id' => $taskId]);
    $task['comments'] = $stmt->fetchAll(PDO::FETCH_ASSOC);
    
    respond(200, $task);
}

// --- Обработчик 3: создание задачи с комментариями (транзакция + откат) ---
if ($method === 'POST' && preg_match('#^/projects/(\d+)/tasks$#', $path, $matches)) {
    $projectId = (int)$matches[1];
    $data = json_body();
    
    if (empty($data['title'])) {
        respond(422, ['error' => 'title_required']);
    }
    $status = $data['status'] ?? 'todo';
    $priority = $data['priority'] ?? 3;
    
    // Валидация приоритета
    if (!is_int($priority) || $priority < 1 || $priority > 5) {
        respond(422, ['error' => 'priority_out_of_range']);
    }
    
    // Валидация комментариев ДО начала транзакции
    $comments = $data['comments'] ?? [];
    if (!is_array($comments)) {
        respond(422, ['error' => 'comments_must_be_array']);
    }
    
    foreach ($comments as $comment) {
        if (!is_string($comment) || trim($comment) === '') {
            respond(422, ['error' => 'comment_body_empty']);
        }
    }
    
    // Начало транзакции
    db()->beginTransaction();
    
    try {
        // Создаем задачу
        $stmt = db()->prepare('INSERT INTO app.tasks (project_id, title, status, priority, assignee_id) 
                               VALUES (:pid, :title, :status, :priority, :assignee) RETURNING id');
        $stmt->execute([
            'pid' => $projectId,
            'title' => $data['title'],
            'status' => $status,
            'priority' => $priority,
            'assignee' => $data['assignee_id'] ?? null
        ]);
        $newId = $stmt->fetchColumn();
        
        // Добавляем комментарии в той же транзакции
        if (count($comments) > 0) {
            $stmt = db()->prepare('INSERT INTO app.task_comments (task_id, author_id, body) 
                                   VALUES (:tid, :aid, :body)');
            foreach ($comments as $comment) {
                $stmt->execute([
                    'tid' => $newId,
                    'aid' => $data['author_id'] ?? 1,
                    'body' => $comment
                ]);
            }
        }
        
        // Фиксация транзакции
        db()->commit();
        respond(201, ['status' => 'created', 'task_id' => $newId, 'comments' => count($comments)]);
        
    } catch (PDOException $e) {
        // Откат транзакции при ошибке
        db()->rollBack();
        respond(400, ['error' => 'invalid_data', 'details' => $e->getMessage()]);
    }
}

// --- Обработчик 4: добавление комментария к задаче ---
if ($method === 'POST' && preg_match('#^/tasks/(\d+)/comments$#', $path, $matches)) {
    $taskId = (int)$matches[1];
    $data = json_body();
    
    if (empty($data['body']) || empty($data['author_id'])) {
        respond(422, ['error' => 'body_and_author_required']);
    }
    
    $stmt = db()->prepare('INSERT INTO app.task_comments (task_id, author_id, body) 
                           VALUES (:tid, :aid, :body) RETURNING id');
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
