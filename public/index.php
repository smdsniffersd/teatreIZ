<?php
session_start();

require_once __DIR__ . '/../config.php';
require_once __DIR__ . '/../controllers/ShowController.php';
require_once __DIR__ . '/../controllers/TicketController.php';

const BASE_PATH = '/teatre/public';

$request_method = $_SERVER['REQUEST_METHOD'];

$request_uri = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH) ?? '/';

if (strpos($request_uri, BASE_PATH) === 0) {
    $request_uri = substr($request_uri, strlen(BASE_PATH));
}

if ($request_uri === '' || $request_uri === '/index.php') {
    $request_uri = '/';
}

switch (true) {
    case $request_uri === '/':
        (new ShowController())->index();
        exit;

    case $request_uri === '/ticket/book':
        (new TicketController())->book();
        exit;

    case $request_uri === '/ticket/checkout':
        (new TicketController())->checkout();
        exit;
}

http_response_code(404);
?>
<h1>404 — Page Not Found</h1>
<p>Requested: <?= htmlspecialchars($request_uri) ?></p>
<p><a href="<?= BASE_PATH ?>/">Вернуться на главную</a></p>