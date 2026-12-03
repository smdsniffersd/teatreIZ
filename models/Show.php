<?php
require_once __DIR__ . '/../config.php';

class Show
{
    public function getAllWithPremieres(): array
    {
        $sql = 'SELECT
                    s.id AS show_id,
                    s.name,
                    s.genre,
                    s.age,
                    s.description,
                    p.id AS premiere_id,
                    p.time_start
                FROM "show" s
                LEFT JOIN premiere p ON p.show_id = s.id
                ORDER BY s.name, p.time_start';

        $rows = AllFetch($sql) ?: [];

        $shows = [];
        foreach ($rows as $row) {
            $showId = $row['show_id'];
            if (!isset($shows[$showId])) {
                $shows[$showId] = [
                    'id' => $row['show_id'],
                    'name' => $row['name'],
                    'genre' => $row['genre'],
                    'age' => $row['age'],
                    'description' => $row['description'],
                    'premieres' => [],
                ];
            }
            if ($row['premiere_id'] !== null) {
                $shows[$showId]['premieres'][] = [
                    'id' => $row['premiere_id'],
                    'time_start' => $row['time_start'],
                ];
            }
        }

        return array_values($shows);
    }

    public function getById(int $id): ?array
    {
        $res = AllFetch(
            'SELECT id, name, duration, base_cost, genre, age, description
             FROM "show"
             WHERE id = :id',
            [':id' => $id]
        );
        return $res ? $res[0] : null;
    }
}