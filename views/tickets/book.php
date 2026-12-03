<?php

/** @var array $places */
/** @var array $premiere */

$zones = [];
foreach ($places as $place) {
    $zones[$place['type_name']][] = $place;
}
?>

<form onsubmit="event.preventDefault(); sendBook(); return false;">
    <input id="hiddenInput" type="hidden" name="premiere_id" value="<?= htmlspecialchars($premiere['id']) ?>">
    <h3><?= htmlspecialchars($premiere['show_name']) ?> — <?= htmlspecialchars($premiere['hall_name']) ?></h3>

    <?php if ($premiere['show_name'] === "Морозко"): ?>
        <img src="/teatre/public/src/img/Morozko.png" id="mainPlaceImg" alt="morozko">
    <?php elseif ($premiere['show_name'] === "Снежная королева"): ?>
        <img src="/teatre/public/src/img/ShowQuein.png" id="mainPlaceImg" alt="SnowQuein">
    <?php elseif ($premiere['show_name'] === "Щелкунчик"): ?>
        <img src="/teatre/public/src/img/Nutcracker.png" id="mainPlaceImg" alt="Nutcracker">
    <?php endif; ?>


    <?php foreach ($zones as $typeName => $typePlaces): ?>
        <h3><?= htmlspecialchars($typeName) ?></h3>
        <table class="zone-table">
            <tbody>
                <?php
                $currentRow = null;
                foreach ($typePlaces as $place): ?>
                    <?php if ($currentRow !== $place['row_place']): ?>
                        <?php if ($currentRow !== null): ?>
                            </tr>
                        <?php endif; ?>
                        <tr>
                            <th scope="row">Ряд <?= htmlspecialchars($place['row_place']) ?></th>
                            <?php $currentRow = $place['row_place']; ?>
                        <?php endif; ?>

                        <?php if ($place['status'] === 'free'): ?>
                            <td>
                                <label class="Parter">
                                    <input type="checkbox"
                                        name="<?= htmlspecialchars($place['id']) ?>"
                                        value="<?= htmlspecialchars($place['id']) ?>"
                                        class="ParterCheckboxHidden"
                                        data-row="<?= htmlspecialchars($place['row_place']) ?>"
                                        data-column="<?= htmlspecialchars($place['column_place']) ?>"
                                        data-price="<?= htmlspecialchars($place['price']) ?>"
                                        data-type="<?= htmlspecialchars($typeName) ?>"
                                        onclick="bookPlace(this)">
                                    <span class="ParterPlaceFree"></span>
                                </label>
                            </td>
                        <?php else: ?>
                            <?php if ($place['status'] === 'booked'): ?>
                                <td>
                                    <span class="ParterPlaceBooked" title="Место забронировано"
                                        data-row="<?= htmlspecialchars($place['row_place']) ?>"
                                        data-column="<?= htmlspecialchars($place['column_place']) ?>"></span>
                                </td>
                            <?php else: ?>
                                <td>
                                    <span class="ParterPlaceSold" title="Место занято"
                                        data-row="<?= htmlspecialchars($place['row_place']) ?>"
                                        data-column="<?= htmlspecialchars($place['column_place']) ?>"></span>
                                </td>
                            <?php endif; ?>
                        <?php endif; ?>
                    <?php endforeach; ?>

                    <?php if ($currentRow !== null): ?>
                        </tr>
                    <?php endif; ?>
            </tbody>
        </table>
    <?php endforeach; ?>

    <div id="place-tooltip" class="tooltip"></div>
    <div id="bookPlaces" class="bookPlaces" data-quantity="0">
        <div id="placeSpans">
            <span id="placeQuantity"></span>
            <span id="placeSum"></span>
        </div>

        <ul id="placeRowColUl"></ul>
    </div>
    <div class="divButtons">
        <button type="submit">Забронировать выбранные места</button>
        <button type="button" id="deleteSelected" onclick="DeleteSelected()">X</button>
    </div>

</form>

<style>
    html {
        background: url('/teatre/public/src/img/teatre-background.jpeg');
        background-size:cover;
        background-position: center;
        background-attachment: fixed;
        min-height: 100vh;
    }
    #deleteSelected {
        display: none;
    }

    .divButtons {

        display: flex;
        flex-direction: row;
        width: fit-content;
        justify-content: center;
        margin: auto;
        gap: 2vh;
    }

    #mainPlaceImg {
        width: 50vh;
        height: 75vh;
        display: block;
        margin: auto;
        margin-top: 5vh;
        border-radius: 18px;

    }


    #placeQuantity {

        width: fit-content;
        display: block;
        margin-right: 2vh;
    }

    .bookPlaces {
        margin-top: 5vh;
        display: flex;
        flex-direction: row;
        justify-content: center;
        gap: 2vh;
    }

    .ParterPlaceSold,
    .ParterPlaceBooked {
        display: inline-block;
        background-color: #800000;
        margin: 0.3vh;
        border-radius: 18px;
        width: 15px;
        height: 15px;
        vertical-align: middle;
    }

    .ParterPlaceBooked {
        background-color: #09b7e2;
    }

    .ParterCheckboxHidden {
        position: absolute;
        opacity: 0;
        width: 0;
        height: 0;
        margin: 0;
        padding: 0;
    }

    .ParterPlaceFree {
        display: inline-block;
        background-color: #a5f3d9;
        margin: 0.3vh;
        border-radius: 18px;
        width: 15px;
        height: 15px;
        vertical-align: middle;
        cursor: pointer;
    }

    .ParterCheckboxHidden:checked+.ParterPlaceFree {
        background-color: #3918f1;
    }

    .zone-table,
    h3,
    button {
        display: block;
        width: fit-content;
        margin: auto;
        margin-top: 5vh;
    }

    button {
        background-color: aliceblue;
        border: none;
        border-radius: 24px;
        padding: 1.5vh 2.5vh;
        font-size: 16px;
    }

    .tooltip {

        position: fixed;
        background-color: #222;
        color: #fff;
        padding: 6px 10px;
        border-radius: 4px;
        font-size: 13px;
        pointer-events: none;
        z-index: 1000;
        opacity: 0;
        transition: opacity 0.15s ease;
        white-space: nowrap;
        display: flex;
        flex-direction: column;
    }

    .tooltip.visible {
        opacity: 1;
    }

    #placeRowColUl {
        margin: 0;
        background-color: #fff;  
        list-style: none;
        margin-bottom: 1.5vh;
        padding: 1vh 2vh;
        border-radius: 18px;
        box-shadow: 0 1px 3px rgba(0, 0, 0, 0.12);
        display: none;
    }

    #placeSpans {
         background-color: #fff;               
        padding: 1vh 2vh;
        border-radius: 18px;
        box-shadow: 0 1px 3px rgba(0, 0, 0, 0.12);
        display: flex;
        flex-direction: row;
        height: 2vh;
        display: none;
    }
</style>

<script>
    let total_sum = 0;

    function getSelectedPlaces() {
        return [...document.querySelectorAll('.ParterCheckboxHidden:checked')]
            .map(cb => cb.value);
    }
    async function sendBook() {
        const premiere_id = document.getElementById("hiddenInput").value;
        const places = getSelectedPlaces();

        if (places.length === 0) return;

        try {
            const res = await fetch('/teatre/public/ticket/checkout', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json'
                },
                body: JSON.stringify({
                    premiere_id,
                    places
                }),
            });

            const data = await res.json();

            if (!res.ok) {
                alert('Ошибка: ' + (data.error || 'Не удалось забронировать'));
                return;
            }

            showMessage(`Забронировано ${places.length} мест на сумму ${data.sum}₽`);

            document.querySelectorAll('.ParterCheckboxHidden:checked').forEach(cb => {
                const td = cb.closest('.Parter').parentElement;
                td.innerHTML = `
                <span class="ParterPlaceBooked" title="Место забронировано"
                      data-row="${cb.dataset.row}"
                      data-column="${cb.dataset.column}"></span>
            `;
            });

            
            DeleteSelected();
        } catch (e) {
            console.error(e);
            alert('Ошибка сети');
        }
    }

    function showMessage(text) {
        const div = document.createElement('div');
        div.textContent = text;
        div.style.cssText = `
        position: fixed; top: 20px; left: 50%; transform: translateX(-50%);
        background: #22c55e; color: #fff; padding: 14px 24px;
        border-radius: 12px; font-size: 16px; z-index: 9999;
        box-shadow: 0 4px 16px rgba(0,0,0,0.2);
    `;
        document.body.appendChild(div);
        setTimeout(() => div.remove(), 3000);
    }

    function DeleteSelected() {
        document.querySelectorAll('.ParterCheckboxHidden:checked').forEach(cb => {
            cb.checked = false;
        });

        const bookPlaces = document.getElementById("bookPlaces");
        bookPlaces.dataset.quantity = 0;
        bookPlaces.dataset.sum = 0;
        total_sum = 0;

        document.getElementById("placeQuantity").textContent = "Кол: 0";
        document.getElementById("placeSum").textContent = "0₽";
        document.getElementById("placeRowColUl").innerHTML = "";

        document.getElementById("placeQuantity").style.display = "none";
        document.getElementById("placeRowColUl").style.display = "none";
        document.getElementById("placeSpans").style.display = "none";
        document.getElementById("deleteSelected").style.display = "none";
    }
    (function() {
        const form = document.querySelector('form');
        const tooltip = document.getElementById('place-tooltip');

        if (!form || !tooltip) return;

        let highlightedRow = null;

        function hideHighlight() {
            if (highlightedRow) {
                highlightedRow.classList.remove('row-highlighted');
                highlightedRow = null;
            }
        }

        form.addEventListener('mouseover', (e) => {
            const placeEl = e.target.closest('.ParterPlaceFree, .ParterPlaceSold');
            if (!placeEl) return;

            const input = placeEl.parentElement.querySelector('input') || placeEl;
            const row = input.dataset.row;
            const col = input.dataset.column;
            const price = input.dataset.price;
            const type = input.dataset.type || '';


            let text = `Ряд ${row}, место ${col}`;
            if (price !== undefined) {
                text += `: ${price} ₽`;
            } else {
                text += ' — занято';
            }
            if (type) {
                text += ` (${type})`;
            }
            tooltip.textContent = text;
            tooltip.classList.add('visible');
        });

        form.addEventListener('mousemove', (e) => {
            if (!tooltip.classList.contains('visible')) return;
            tooltip.style.left = (e.clientX + 12) + 'px';
            tooltip.style.top = (e.clientY + 12) + 'px';
        });

        form.addEventListener('mouseout', (e) => {
            const placeEl = e.target.closest('.ParterPlaceFree, .ParterPlaceSold');
            if (!placeEl) return;

            if (placeEl.contains(e.relatedTarget)) return;

            hideHighlight();
            tooltip.classList.remove('visible');
        });

    })();

    function bookPlace(el) {
        const placesQuantityInfo = document.getElementById("placeQuantity");
        const placesRowColUlInfo = document.getElementById("placeRowColUl");
        const placesSumInfo = document.getElementById("placeSum");
        const bookPlaces = document.getElementById("bookPlaces");
        const deleteSelected = document.getElementById("deleteSelected");

        const placePrice = Number(el.dataset.price) || 0;
        const row_place = el.dataset.row;
        const column_place = el.dataset.column;


        let quantity = Number(bookPlaces.dataset.quantity) || 0;
        let sum = Number(bookPlaces.dataset.sum) || 0;

        if (!el.checked) {

            quantity -= 1;
            sum -= placePrice;
            total_sum -= placePrice;

            bookPlaces.dataset.quantity = quantity;
            bookPlaces.dataset.sum = sum;


            placesQuantityInfo.textContent = "Кол: " + quantity;
            placesSumInfo.textContent = sum + "₽";


            if (quantity === 0) {
                placesQuantityInfo.style.display = "none";
                placesRowColUlInfo.style.display = "none";
                deleteSelected.style.display = "none"
                placeSpans.style.display = "none";
            }

            const li = placesRowColUlInfo.querySelector(`li[data-place_id="${CSS.escape(el.value)}"]`);
            if (li) li.remove();
        } else {

            quantity += 1;
            sum += placePrice;
            total_sum += placePrice;

            bookPlaces.dataset.quantity = quantity;
            bookPlaces.dataset.sum = sum;

            placesQuantityInfo.style.display = "block";
            placesRowColUlInfo.style.display = "block";
            deleteSelected.style.display = "block"
            placeSpans.style.display = "flex";
            placesSumInfo.style.display = "";

            placesQuantityInfo.textContent = "Кол: " + quantity;
            placesSumInfo.textContent = sum + "₽";

            placesRowColUlInfo.insertAdjacentHTML(
                'beforeend',
                `<li data-place_id="${el.value}">Ряд ${row_place} Место ${column_place}</li>`
            );
        }
    }
</script>