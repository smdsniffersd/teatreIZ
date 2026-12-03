<?php
require_once __DIR__ . '/../models/Premiere.php';
require_once __DIR__ . '/../models/Place.php';
require_once __DIR__ . '/../models/Ticket.php';

class TicketController
{
    private Premiere $premiereModel;
    private Place $placeModel;
    private Ticket $ticketModel;

    public function __construct()
    {
        $this->premiereModel = new Premiere();
        $this->placeModel    = new Place();
        $this->ticketModel   = new Ticket();
    }

    public function book(): void
    {
        $premiereId = isset($_GET['premiere_id']) ? (int)$_GET['premiere_id'] : 0;

        if ($premiereId <= 0) {
            header('Location: /teatre/public/shows');
            exit;
        }

        $premiere = $this->premiereModel->getById($premiereId);
        if (!$premiere) {
            die('Сеанс не найден');
        }

        $places = $this->placeModel->getByHallWithStatus(
            $premiereId,
            (int)$premiere['show_id'],
            (int)$premiere['hall_id']
        );

        ob_start();
        include __DIR__ . '/../views/tickets/book.php';
        echo ob_get_clean();
    }

    public function checkout(): void
    {
        header('Content-Type: application/json');

        $data = json_decode(file_get_contents('php://input'), true) ?? [];

        $premiereId = (int)($data['premiere_id'] ?? 0);
        $places = array_values(array_unique(array_map('intval', $data['places'] ?? [])));

        if (!$premiereId || empty($places)) {
            $this->respond(400, ['error' => 'Нужны premiere_id и places']);
            return;
        }

        try {
            $sum = $this->ticketModel->book($premiereId, $places);
        } catch (RuntimeException $e) {
            $this->respond(409, ['error' => $e->getMessage()]);
            return;
        }

        $this->respond(200, [
            'ok'          => true,
            'premiere_id' => $premiereId,
            'places'      => $places,
            'sum'         => $sum,
        ]);
    }

    private function respond(int $code, array $data): void
    {
        http_response_code($code);
        echo json_encode($data, JSON_UNESCAPED_UNICODE);
    }
}