<?php
require_once __DIR__ . '/../config.php';

class Place
{
    public function getByHallWithStatus(int $premiereId, int $showId, int $hallId): array
    {
        $sql = 'SELECT
                    pl.id,
                    pl.row_place,
                    pl.column_place,
                    tp.name AS type_name,
                    s.base_cost * tp.cost_coeff * h.cost_coeff AS price,
                    CASE
                        WHEN t.id IS NULL THEN \'free\'
                        ELSE COALESCE(t.status, \'booked\')
                    END AS status
                FROM place pl
                JOIN type_place tp ON tp.id = pl.type_place_id
                JOIN hall h        ON h.id  = pl.hall_id
                JOIN "show" s      ON s.id  = :show_id
                LEFT JOIN ticket t ON t.place_id = pl.id AND t.premiere_id = :premiere_id
                WHERE pl.hall_id = :hall_id
                ORDER BY pl.row_place, pl.column_place';

        return AllFetch($sql, [
            'premiere_id' => $premiereId,
            'show_id'     => $showId,
            'hall_id'     => $hallId,
        ]);
    }
}