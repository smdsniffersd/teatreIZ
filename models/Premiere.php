<?php
require_once __DIR__ . '/../config.php';

class Premiere
{
    public function getById(int $id): ?array
    {
        $sql = 'SELECT
                    p.id,
                    p.time_start,
                    p.hall_id,
                    s.id   AS show_id,
                    s.name AS show_name,
                    s.base_cost,
                    h.name AS hall_name
                FROM premiere p
                JOIN "show" s ON s.id = p.show_id
                JOIN hall  h ON h.id = p.hall_id
                WHERE p.id = :id';

        $res = AllFetch($sql, [':id' => $id]);
        return $res ? $res[0] : null;
    }
}