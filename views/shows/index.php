<?php /** @var array $shows */ ?>

<div class="containerUl">
    <ul class="shows-list">
        <?php foreach ($shows as $show): ?>
            <li class="show-card">
                <div class="showHeader">
                    <h2><?= htmlspecialchars($show['name']) ?></h2>
                    <span><?= htmlspecialchars($show['age']) ?>+</span>
                </div>
                
                <div class="showGenge">
                    <span>Жанр: <?= htmlspecialchars($show['genre']) ?></span>
                </div>
                
                <p class="showDescription"><?= htmlspecialchars($show['description']) ?></p>
                
                <h3>Ближайшие даты:</h3>
                <?php if (!empty($show['premieres'])): ?>
                    <div class="dates-wrapper">
                        <?php foreach ($show['premieres'] as $premiere): ?>
                            <a href="/teatre/public/ticket/book?premiere_id=<?= $premiere['id'] ?>" class="date-badge">
                                <?= date('d.m.Y H:i', strtotime($premiere['time_start'])) ?>
                            </a>
                        <?php endforeach; ?>
                    </div>
                <?php else: ?>
                    <p>Сеансов пока нет</p>
                <?php endif; ?>
            </li>
        <?php endforeach; ?>
    </ul>
</div>

<style>
    html {
        background: url('/teatre/public/src/img/teatre-background.jpeg');
        background-size: cover;
        background-position: center;
        background-attachment: fixed;
        min-height: 100vh;
    }

    .containerUl {
        width: 100%;
        display: flex;
        justify-content: center;
        padding: 4vh 0;
    }

    /* Стилизуем только главный список */
    .shows-list {
        display: flex;
        flex-direction: column;
        gap: 3vh;
        list-style: none;
        padding: 0;
        margin: 0;
        width: 100%;
        max-width: 800px; /* Ограничиваем ширину карточек */
    }

    /* Стили самих карточек */
    .show-card {
        padding: 3vh;
        border-radius: 20px;
        background: rgba(255, 255, 255, 0.2);
        backdrop-filter: blur(20px) saturate(180%);
        -webkit-backdrop-filter: blur(20px) saturate(180%);
        border: 1px solid rgba(255, 255, 255, 0.3);
        box-shadow: 0 8px 32px rgba(0, 0, 0, 0.1);
        color: #333; /* Цвет текста, чтобы читалось на светлом фоне */
    }

    .showHeader {
        display: flex;
        flex-direction: row;
        justify-content: space-between;
        align-items: center;
        border-bottom: 1px solid rgba(0,0,0,0.1);
        padding-bottom: 1vh;
        margin-bottom: 1vh;
    }

    .showHeader h2 {
        margin: 0;
        font-size: 24px;
    }

    .showGenge {
        display: flex;
        justify-content: space-between;
        margin-bottom: 1vh;
        color: #555;
    }

    .showDescription {
        font-size: 15px;
        line-height: 1.5;
        margin-bottom: 2vh;
    }

    /* Стили для кнопок с датами */
    .dates-wrapper {
        display: flex;
        flex-wrap: wrap;
        gap: 10px;
    }

    .date-badge {
        display: inline-block;
        background: #fff;
        color: #333;
        padding: 8px 16px;
        border-radius: 12px;
        text-decoration: none;
        font-weight: bold;
        font-size: 14px;
        transition: all 0.2s ease;
        border: 1px solid #ccc;
    }

    .date-badge:hover {
        background: #ffcc00; /* Желтый акцент при наведении */
        border-color: #ffcc00;
        transform: translateY(-2px);
        box-shadow: 0 4px 10px rgba(0,0,0,0.2);
    }
</style>