<?php
declare(strict_types=1);

function project_exists(PDO $pdo, int $pid): bool {
    $s = $pdo->prepare('SELECT 1 FROM app.projects WHERE id = :id');
    $s->execute(['id' => $pid]);
    return $s->fetchColumn() !== false;
}

function tasks_list(PDO $pdo, int $pid, array $f, string $orderBy, int $limit): array {
    $sql = 'SELECT id, title, status, priority, assignee_id, created_at FROM app.tasks WHERE project_id = :pid';
    if (array_key_exists('status', $f)) { $sql .= ' AND status = :status'; }
    if (array_key_exists('assignee_id', $f)) { $sql .= ' AND assignee_id = :assignee'; }
    $sql .= ' ' . $orderBy . ' LIMIT :lim';
    $s = $pdo->prepare($sql);
    $s->bindValue(':pid', $pid, PDO::PARAM_INT);
    if (array_key_exists('status', $f)) { $s->bindValue(':status', $f['status'], PDO::PARAM_STR); }
    if (array_key_exists('assignee_id', $f)) { $s->bindValue(':assignee', $f['assignee_id'], PDO::PARAM_INT); }
    $s->bindValue(':lim', $limit, PDO::PARAM_INT);
    $s->execute();
    return $s->fetchAll();
}

function task_find(PDO $pdo, int $id): ?array {
    $s = $pdo->prepare('SELECT id, project_id, title, status, priority, assignee_id, attributes, version, description, created_at, updated_at FROM app.tasks WHERE id = :id');
    $s->execute(['id' => $id]);
    $r = $s->fetch();
    return $r === false ? null : $r;
}

function task_comments(PDO $pdo, int $id): array {
    $s = $pdo->prepare('SELECT id, author_id, body, created_at FROM app.task_comments WHERE task_id = :id ORDER BY created_at ASC, id ASC');
    $s->execute(['id' => $id]);
    return $s->fetchAll();
}

function task_create_with_comments(PDO $pdo, int $pid, string $title, string $status, int $priority, ?int $assignee, int $author, array $comments): array {
    $pdo->beginTransaction();
    try {
        $s = $pdo->prepare('INSERT INTO app.tasks (project_id, title, status, priority, assignee_id) VALUES (:pid, :title, :status, :priority, :assignee) RETURNING id');
        $s->bindValue(':pid', $pid, PDO::PARAM_INT);
        $s->bindValue(':title', $title, PDO::PARAM_STR);
        $s->bindValue(':status', $status, PDO::PARAM_STR);
        $s->bindValue(':priority', $priority, PDO::PARAM_INT);
        $s->bindValue(':assignee', $assignee, $assignee === null ? PDO::PARAM_NULL : PDO::PARAM_INT);
        $s->execute();
        $taskId = (int)$s->fetchColumn();
        $i = $pdo->prepare('INSERT INTO app.task_comments (task_id, author_id, body) VALUES (:tid, :aid, :body)');
        $n = 0;
        foreach ($comments as $body) {
            $i->bindValue(':tid', $taskId, PDO::PARAM_INT);
            $i->bindValue(':aid', $author, PDO::PARAM_INT);
            $i->bindValue(':body', (string)$body, PDO::PARAM_STR);
            $i->execute();
            $n++;
        }
        $pdo->commit();
        return ['task_id' => $taskId, 'comments' => $n];
    } catch (PDOException $e) {
        if ($pdo->inTransaction()) { $pdo->rollBack(); }
        throw $e;
    }
}

function comment_add(PDO $pdo, int $tid, int $author, string $body): int {
    $s = $pdo->prepare('INSERT INTO app.task_comments (task_id, author_id, body) VALUES (:tid, :aid, :body) RETURNING id');
    $s->bindValue(':tid', $tid, PDO::PARAM_INT);
    $s->bindValue(':aid', $author, PDO::PARAM_INT);
    $s->bindValue(':body', $body, PDO::PARAM_STR);
    $s->execute();
    return (int)$s->fetchColumn();
}

function task_project_owner(PDO $pdo, int $tid): ?int {
    $s = $pdo->prepare('SELECT p.owner_id FROM app.tasks t JOIN app.projects p ON p.id=t.project_id WHERE t.id=:id');
    $s->execute(['id' => $tid]);
    $v = $s->fetchColumn();
    return $v === false ? null : (int)$v;
}

function task_accessible(array $task, int $owner, array $u): bool {
    return $u['role'] === 'manager'
        || (int)$u['id'] === $owner
        || ($task['assignee_id'] !== null && (int)$task['assignee_id'] === (int)$u['id']);
}

function project_participant(PDO $pdo, int $pid, array $u): bool {
    if ($u['role'] === 'manager') { return true; }
    $s = $pdo->prepare('SELECT 1 FROM app.projects WHERE id=:id AND owner_id=:u');
    $s->execute(['id' => $pid, 'u' => $u['id']]);
    if ($s->fetchColumn() !== false) { return true; }
    $s = $pdo->prepare('SELECT 1 FROM app.tasks WHERE project_id=:p AND assignee_id=:u LIMIT 1');
    $s->execute(['p' => $pid, 'u' => $u['id']]);
    return $s->fetchColumn() !== false;
}

// Критическая операция: условный UPDATE по ожидаемой версии + история одной транзакцией.
function task_change_status(PDO $pdo, int $id, int $expected, string $new, int $by): array {
    $pdo->beginTransaction();
    try {
        $s = $pdo->prepare('SELECT status FROM app.tasks WHERE id=:id AND version=:v');
        $s->execute(['id' => $id, 'v' => $expected]);
        $from = $s->fetchColumn();
        if ($from === false) { $pdo->rollBack(); return ['conflict' => true]; }

        $u = $pdo->prepare('UPDATE app.tasks SET status=:s, version=version+1, updated_at=clock_timestamp()
                            WHERE id=:id AND version=:v RETURNING id, version, status');
        $u->execute(['s' => $new, 'id' => $id, 'v' => $expected]);
        $row = $u->fetch();
        if ($row === false) { $pdo->rollBack(); return ['conflict' => true]; }

        $h = $pdo->prepare('INSERT INTO app.task_history (task_id, from_status, to_status, changed_by)
                            VALUES (:t, :f, :to, :b)');
        $h->execute(['t' => $id, 'f' => $from, 'to' => $new, 'b' => $by]);
        $pdo->commit();
        return ['conflict' => false, 'id' => (int)$row['id'], 'version' => (int)$row['version'],
                'from_status' => $from, 'to_status' => $row['status']];
    } catch (PDOException $e) {
        if ($pdo->inTransaction()) { $pdo->rollBack(); }
        throw $e;
    }
}
