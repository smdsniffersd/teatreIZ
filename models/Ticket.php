<?php
require_once __DIR__ . '/../config.php';

class Ticket
{
    /**
     * @throws RuntimeException
     */
    public function book(int $premiereId, array $placeIds): float
    {
        if (empty($placeIds)) {
            throw new RuntimeException('Список мест пуст');
        }

        $pgArray = '{' . implode(',', array_map('intval', $placeIds)) . '}';

        $pdo = DataBase::getInstance()->getPdo();

        try {
            $stmt = $pdo->prepare('CALL book_tickets(:premiere_id, :place_ids)');
            $stmt->execute([
                ':premiere_id' => $premiereId,
                ':place_ids'   => $pgArray,
            ]);
            $stmt->closeCursor();
        } catch (PDOException $e) {
            throw new RuntimeException($e->getMessage(), 0, $e);
        }

        $placeholders = implode(',', array_fill(0, count($placeIds), '?'));
        $rows = AllFetch(
            "SELECT COALESCE(SUM(price), 0) AS total
             FROM ticket
             WHERE premiere_id = ? AND place_id IN ($placeholders)",
            array_merge([$premiereId], $placeIds)
        );

        return (float)($rows[0]['total'] ?? 0);
    }
}