--
-- PostgreSQL database dump
--

\restrict E5dHFq8Rnpy29hzxkfZMltHlwfT6HrIw6Swwgt2feqvjeLGt3we4TnTZIptHf4X

-- Dumped from database version 17.6
-- Dumped by pg_dump version 17.6

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: allshows(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.allshows() RETURNS TABLE(id integer, name character varying, time_start timestamp with time zone)
    LANGUAGE sql
    AS $$
    SELECT s.id, s.name, s.time_start
    FROM show AS s
    WHERE s.time_start > now()
    ORDER BY s.time_start;
$$;


ALTER FUNCTION public.allshows() OWNER TO postgres;

--
-- Name: archive_deleted_show(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.archive_deleted_show() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    INSERT INTO show_history (show_id, name, duration, base_cost, genre, age, description)
    VALUES (OLD.id, OLD.name, OLD.duration, OLD.base_cost, OLD.genre, OLD.age, OLD.description);

    INSERT INTO ticket_history (ticket_id, premiere_id, place_id, price, sale_date)
    SELECT t.id, t.premiere_id, t.place_id, t.price, t.sale_date
    FROM ticket t
    JOIN premiere pr ON pr.id = t.premiere_id
    WHERE pr.show_id = OLD.id;

    INSERT INTO premiere_history (premiere_id, show_id, time_start, hall_id, action_type)
    SELECT pr.id, pr.show_id, pr.time_start, pr.hall_id, 'DELETE_SHOW'
    FROM premiere pr
    WHERE pr.show_id = OLD.id;

    RETURN OLD;
END;
$$;


ALTER FUNCTION public.archive_deleted_show() OWNER TO postgres;

--
-- Name: archive_premiere_update(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.archive_premiere_update() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF (OLD.time_start <> NEW.time_start) OR (OLD.hall_id <> NEW.hall_id) THEN
        INSERT INTO premiere_history (
            premiere_id, show_id, time_start, hall_id, 
            action_type, old_time_start, old_hall_id
        ) VALUES (
            NEW.id, NEW.show_id, NEW.time_start, NEW.hall_id, 
            'UPDATE', OLD.time_start, OLD.hall_id
        );
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.archive_premiere_update() OWNER TO postgres;

--
-- Name: book_tickets(integer, integer[], numeric); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.book_tickets(IN p_premiere_id integer, IN p_place_ids integer[], IN p_price numeric DEFAULT NULL::numeric)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_place_id INTEGER;
    v_hall_id_premiere INTEGER;
    v_hall_id_place INTEGER;
    v_calc_price DECIMAL;
    v_base_cost DECIMAL;
    v_type_coeff DECIMAL;
    v_hall_coeff DECIMAL;
BEGIN

    SELECT hall_id INTO v_hall_id_premiere 
    FROM premiere WHERE id = p_premiere_id;

    IF v_hall_id_premiere IS NULL THEN
        RAISE EXCEPTION 'Сеанс с ID % не найден', p_premiere_id;
    END IF;

    FOREACH v_place_id IN ARRAY p_place_ids LOOP
        

        SELECT pl.hall_id, tp.cost_coeff
        INTO v_hall_id_place, v_type_coeff
        FROM place pl
        JOIN type_place tp ON tp.id = pl.type_place_id
        WHERE pl.id = v_place_id;

        IF v_hall_id_place IS NULL THEN
            RAISE EXCEPTION 'Место с ID % не существует', v_place_id;
        END IF;

        IF v_hall_id_place <> v_hall_id_premiere THEN
            RAISE EXCEPTION 'Место с ID % находится в другом зале (зал места: %, зал сеанса: %)', 
                v_place_id, v_hall_id_place, v_hall_id_premiere;
        END IF;

        IF EXISTS (SELECT 1 FROM ticket WHERE premiere_id = p_premiere_id AND place_id = v_place_id) THEN
            RAISE EXCEPTION 'Место с ID % уже занято на сеанс %', v_place_id, p_premiere_id;
        END IF;

        IF p_price IS NULL THEN
            SELECT s.base_cost, h.cost_coeff 
            INTO v_base_cost, v_hall_coeff
            FROM premiere pr
            JOIN show s ON s.id = pr.show_id
            JOIN hall h ON h.id = pr.hall_id
            WHERE pr.id = p_premiere_id;

            v_calc_price := v_base_cost * v_type_coeff * v_hall_coeff;
        ELSE
            v_calc_price := p_price;
        END IF;

        INSERT INTO ticket (premiere_id, place_id, price, sale_date)
        VALUES (p_premiere_id, v_place_id, v_calc_price, now());

    END LOOP;

    RAISE NOTICE 'Успешно забронировано % мест(а) на сеанс %', array_length(p_place_ids, 1), p_premiere_id;

EXCEPTION
    WHEN OTHERS THEN
        RAISE EXCEPTION 'Ошибка бронирования: %', SQLERRM;
END;
$$;


ALTER PROCEDURE public.book_tickets(IN p_premiere_id integer, IN p_place_ids integer[], IN p_price numeric) OWNER TO postgres;

--
-- Name: check_hall_capacity(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.check_hall_capacity() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_hall_id INTEGER;
    v_total_places INTEGER;
    v_sold_tickets INTEGER;
BEGIN

    SELECT hall_id INTO v_hall_id FROM premiere WHERE id = NEW.premiere_id;
    SELECT count(*) INTO v_total_places FROM place WHERE hall_id = v_hall_id;
    SELECT count(*) INTO v_sold_tickets FROM ticket WHERE premiere_id = NEW.premiere_id;
    
    IF v_sold_tickets >= v_total_places THEN
        RAISE EXCEPTION 'Нет свободных мест: зал вмещает %, уже продано %', v_total_places, v_sold_tickets;
    END IF;
    
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.check_hall_capacity() OWNER TO postgres;

--
-- Name: check_place_is_free(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.check_place_is_free() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM ticket 
        WHERE premiere_id = NEW.premiere_id 
          AND place_id = NEW.place_id 
          AND id <> COALESCE(NEW.id, -1)
    ) THEN
        RAISE EXCEPTION 'Ошибка: место с ID % уже занято на этот сеанс', NEW.place_id;
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.check_place_is_free() OWNER TO postgres;

--
-- Name: check_premiere_intervals(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.check_premiere_intervals() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    r RECORD;
    v_new_end TIMESTAMPTZ;
    v_new_duration INTERVAL;
    v_diff_hours NUMERIC;
BEGIN
    SELECT duration INTO v_new_duration FROM show WHERE id = NEW.show_id;
    v_new_end := NEW.time_start + v_new_duration;

    FOR r IN 
        SELECT p.id, p.hall_id, p.time_start, s.name, s.duration
        FROM premiere p
        JOIN show s ON s.id = p.show_id
        WHERE p.id <> COALESCE(NEW.id, -1)
    LOOP
        IF NEW.hall_id = r.hall_id THEN
            -- Один зал: интервалы не должны пересекаться
            IF (NEW.time_start < r.time_start + r.duration) AND (r.time_start < v_new_end) THEN
                RAISE EXCEPTION 'Ошибка: время сеанса пересекается со спектаклем "%" в том же зале', r.name;
            END IF;

            -- И минимум 6 часов между
            v_diff_hours := EXTRACT(EPOCH FROM (NEW.time_start - (r.time_start + r.duration))) / 3600;
            IF v_diff_hours > 0 AND v_diff_hours < 6 THEN
                RAISE EXCEPTION 'Ошибка: в одном зале (%) между спектаклями должно быть не менее 6 часов', NEW.hall_id;
            END IF;
            v_diff_hours := EXTRACT(EPOCH FROM (r.time_start - v_new_end)) / 3600;
            IF v_diff_hours > 0 AND v_diff_hours < 6 THEN
                RAISE EXCEPTION 'Ошибка: в одном зале (%) между спектаклями должно быть не менее 6 часов', NEW.hall_id;
            END IF;
        ELSE
            -- Разные залы: только 2 часа между, пересечение допустимо
            v_diff_hours := EXTRACT(EPOCH FROM (NEW.time_start - (r.time_start + r.duration))) / 3600;
            IF v_diff_hours > 0 AND v_diff_hours < 2 THEN
                RAISE EXCEPTION 'Ошибка: между спектаклями в разных залах должно быть не менее 2 часов';
            END IF;
            v_diff_hours := EXTRACT(EPOCH FROM (r.time_start - v_new_end)) / 3600;
            IF v_diff_hours > 0 AND v_diff_hours < 2 THEN
                RAISE EXCEPTION 'Ошибка: между спектаклями в разных залах должно быть не менее 2 часов';
            END IF;
        END IF;
    END LOOP;

    RETURN NEW;
END;
$$;


ALTER FUNCTION public.check_premiere_intervals() OWNER TO postgres;

--
-- Name: get_available_tickets(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_available_tickets(target_show_id integer) RETURNS TABLE(premiere_id integer, time_start timestamp with time zone, hall_name character varying, total_places bigint, sold_tickets bigint, available_tickets bigint)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        p.id AS premiere_id,
        p.time_start,
        h.name AS hall_name,
        (SELECT count(*) FROM place pl WHERE pl.hall_id = p.hall_id) AS total_places,
        (SELECT count(*) FROM ticket t WHERE t.premiere_id = p.id) AS sold_tickets,
        (SELECT count(*) FROM place pl WHERE pl.hall_id = p.hall_id) - 
        (SELECT count(*) FROM ticket t WHERE t.premiere_id = p.id) AS available_tickets
    FROM premiere p
    JOIN hall h ON h.id = p.hall_id
    WHERE p.show_id = target_show_id
    ORDER BY p.time_start;
END;
$$;


ALTER FUNCTION public.get_available_tickets(target_show_id integer) OWNER TO postgres;

--
-- Name: get_free_places(integer, integer, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_free_places(p_show_id integer, p_hall_id integer, p_date date) RETURNS TABLE(premiere_id integer, time_start timestamp with time zone, row_place integer, column_place integer, place_category character varying, calculated_price numeric)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        pr.id AS premiere_id,
        pr.time_start,
        pl.row_place,
        pl.column_place,
        tp.name AS place_category,
        (s.base_cost * tp.cost_coeff * h.cost_coeff) AS calculated_price
    FROM premiere pr
    JOIN show s ON s.id = pr.show_id
    JOIN hall h ON h.id = pr.hall_id
    JOIN place pl ON pl.hall_id = pr.hall_id
    JOIN type_place tp ON tp.id = pl.type_place_id
    WHERE pr.show_id = p_show_id
      AND pr.hall_id = p_hall_id
      AND pr.time_start::date = p_date
      AND NOT EXISTS (
          SELECT 1 
          FROM ticket t 
          WHERE t.premiere_id = pr.id 
            AND t.place_id = pl.id
      )
    ORDER BY pr.time_start, pl.row_place, pl.column_place;
END;
$$;


ALTER FUNCTION public.get_free_places(p_show_id integer, p_hall_id integer, p_date date) OWNER TO postgres;

--
-- Name: get_peak_show_times(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_peak_show_times() RETURNS TABLE(day_of_week character varying, hour_slot time without time zone, tickets_sold bigint)
    LANGUAGE plpgsql
    AS $$
DECLARE
    cur_peak_times CURSOR FOR 
        SELECT 
            CASE EXTRACT(ISODOW FROM pr.time_start)
                WHEN 1 THEN 'Понедельник'
                WHEN 2 THEN 'Вторник'
                WHEN 3 THEN 'Среда'
                WHEN 4 THEN 'Четверг'
                WHEN 5 THEN 'Пятница'
                WHEN 6 THEN 'Суббота'
                WHEN 7 THEN 'Воскресенье'
            END,
            date_trunc('hour', pr.time_start)::time,
            count(t.id)
        FROM ticket t
        JOIN premiere pr ON pr.id = t.premiere_id
        GROUP BY 
            EXTRACT(ISODOW FROM pr.time_start),
            date_trunc('hour', pr.time_start)::time
        ORDER BY count(t.id) DESC;
        
    v_day VARCHAR;
    v_hour TIME;
    v_count BIGINT;
BEGIN
    OPEN cur_peak_times;
    LOOP
        FETCH cur_peak_times INTO v_day, v_hour, v_count;
        EXIT WHEN NOT FOUND;
        
        day_of_week := v_day;
        hour_slot := v_hour;
        tickets_sold := v_count;
        
        RETURN NEXT;
    END LOOP;
    CLOSE cur_peak_times;
END;
$$;


ALTER FUNCTION public.get_peak_show_times() OWNER TO postgres;

--
-- Name: get_show_revenue_report(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_show_revenue_report(p_start_date date, p_end_date date) RETURNS TABLE(show_name character varying, revenue numeric, max_revenue numeric, status text)
    LANGUAGE plpgsql
    AS $$
DECLARE
    cur_shows CURSOR FOR 
        SELECT s.id, s.name, s.base_cost 
        FROM show s
        WHERE EXISTS (SELECT 1 FROM premiere pr WHERE pr.show_id = s.id AND pr.time_start::date BETWEEN p_start_date AND p_end_date);
    
    v_show_id INTEGER;
    v_show_name VARCHAR;
    v_base_cost DECIMAL;
    v_revenue DECIMAL;
    v_max_revenue DECIMAL;
BEGIN
    OPEN cur_shows;
    LOOP
        FETCH cur_shows INTO v_show_id, v_show_name, v_base_cost;
        EXIT WHEN NOT FOUND;

        SELECT COALESCE(SUM(t.price), 0) INTO v_revenue
        FROM ticket t JOIN premiere pr ON pr.id = t.premiere_id
        WHERE pr.show_id = v_show_id AND pr.time_start::date BETWEEN p_start_date AND p_end_date;

        SELECT COALESCE(SUM(
            (SELECT count(*) FROM place pl WHERE pl.hall_id = pr.hall_id) * v_base_cost * h.cost_coeff
        ), 0) INTO v_max_revenue
        FROM premiere pr JOIN hall h ON h.id = pr.hall_id
        WHERE pr.show_id = v_show_id AND pr.time_start::date BETWEEN p_start_date AND p_end_date;

        show_name := v_show_name;
        revenue := v_revenue;
        max_revenue := v_max_revenue;
        
        IF v_revenue < (v_max_revenue * 0.25) THEN
            status := 'спектакль убыточен';
        ELSE
            status := 'норма';
        END IF;
        
        RETURN NEXT;
    END LOOP;
    CLOSE cur_shows;
END;
$$;


ALTER FUNCTION public.get_show_revenue_report(p_start_date date, p_end_date date) OWNER TO postgres;

--
-- Name: get_shows_by_occupancy(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_shows_by_occupancy() RETURNS TABLE(show_name character varying, avg_fill_percentage numeric, total_premieres bigint, total_tickets_sold bigint)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        s.name,
        ROUND(
            AVG(
                (SELECT count(*) FROM ticket t WHERE t.premiere_id = pr.id)::numeric 
                / NULLIF((SELECT count(*) FROM place pl WHERE pl.hall_id = pr.hall_id), 0)
            ) * 100, 2
        ) AS avg_fill,
        COUNT(pr.id),
        SUM((SELECT count(*) FROM ticket t WHERE t.premiere_id = pr.id))
    FROM show s
    JOIN premiere pr ON pr.show_id = s.id
    GROUP BY s.id, s.name
    ORDER BY avg_fill DESC NULLS LAST;
END;
$$;


ALTER FUNCTION public.get_shows_by_occupancy() OWNER TO postgres;

--
-- Name: get_shows_revenue(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_shows_revenue() RETURNS TABLE(show_id integer, show_name character varying, tickets_sold bigint, total_revenue numeric)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        s.id,
        s.name,
        COUNT(t.id),
        COALESCE(SUM(t.price), 0)
    FROM show s
    LEFT JOIN premiere pr ON pr.show_id = s.id
    LEFT JOIN ticket t ON t.premiere_id = pr.id
    GROUP BY s.id, s.name
    ORDER BY COALESCE(SUM(t.price), 0) DESC;
END;
$$;


ALTER FUNCTION public.get_shows_revenue() OWNER TO postgres;

--
-- Name: getshowondate(date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.getshowondate(dateshow date) RETURNS TABLE(id integer, name character varying, time_start timestamp with time zone)
    LANGUAGE plpgsql
    AS $$
begin
return query
	select s.id, s.name, s.time_start from show as s
	where s.time_start::date = DateShow
	order by s.time_start;
end;
$$;


ALTER FUNCTION public.getshowondate(dateshow date) OWNER TO postgres;

--
-- Name: schedule_show(character varying, integer, date, date, interval, time without time zone); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.schedule_show(IN p_show_name character varying, IN p_hall_id integer, IN p_start_date date, IN p_end_date date, IN p_interval interval, IN p_time time without time zone DEFAULT '19:00:00'::time without time zone)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_show_id INTEGER;
    v_current_date TIMESTAMPTZ;
    v_end_date TIMESTAMPTZ;
BEGIN

    SELECT id INTO v_show_id 
    FROM show 
    WHERE name = p_show_name;

    IF v_show_id IS NULL THEN
        RAISE EXCEPTION 'Спектакль с названием "%" не найден в базе', p_show_name;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM hall WHERE id = p_hall_id) THEN
        RAISE EXCEPTION 'Зал с ID % не существует', p_hall_id;
    END IF;

    v_current_date := p_start_date + p_time;
    v_end_date := p_end_date + p_time;

    WHILE v_current_date <= v_end_date LOOP
        INSERT INTO premiere (show_id, hall_id, time_start)
        VALUES (v_show_id, p_hall_id, v_current_date);
        v_current_date := v_current_date + p_interval;
    END LOOP;

    RAISE NOTICE 'Планирование завершено. Добавлены сеансы спектакля "%" в зал %.', p_show_name, p_hall_id;
END;
$$;


ALTER PROCEDURE public.schedule_show(IN p_show_name character varying, IN p_hall_id integer, IN p_start_date date, IN p_end_date date, IN p_interval interval, IN p_time time without time zone) OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: hall; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.hall (
    id integer NOT NULL,
    name character varying(255) NOT NULL,
    cost_coeff numeric NOT NULL
);


ALTER TABLE public.hall OWNER TO postgres;

--
-- Name: hall_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.hall ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.hall_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: place; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.place (
    id integer NOT NULL,
    row_place integer NOT NULL,
    column_place integer NOT NULL,
    hall_id integer NOT NULL,
    type_place_id integer NOT NULL,
    x numeric,
    y numeric,
    width numeric,
    height numeric
);


ALTER TABLE public.place OWNER TO postgres;

--
-- Name: place_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.place ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.place_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: premiere; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.premiere (
    id integer NOT NULL,
    show_id integer NOT NULL,
    time_start timestamp with time zone,
    hall_id integer NOT NULL
);


ALTER TABLE public.premiere OWNER TO postgres;

--
-- Name: premiere_history; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.premiere_history (
    history_id integer NOT NULL,
    premiere_id integer,
    show_id integer,
    time_start timestamp with time zone,
    hall_id integer,
    action_date timestamp with time zone DEFAULT now(),
    action_type character varying(50) DEFAULT 'UPDATE'::character varying,
    old_time_start timestamp with time zone,
    old_hall_id integer
);


ALTER TABLE public.premiere_history OWNER TO postgres;

--
-- Name: premiere_history_history_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.premiere_history ALTER COLUMN history_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.premiere_history_history_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: premiere_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.premiere_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.premiere_id_seq OWNER TO postgres;

--
-- Name: premiere_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.premiere_id_seq OWNED BY public.premiere.id;


--
-- Name: show; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.show (
    id integer NOT NULL,
    name character varying(255) NOT NULL,
    duration interval NOT NULL,
    base_cost numeric NOT NULL,
    genre character varying(255) NOT NULL,
    age integer NOT NULL,
    description text NOT NULL
);


ALTER TABLE public.show OWNER TO postgres;

--
-- Name: show_history; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.show_history (
    history_id integer NOT NULL,
    show_id integer,
    name character varying(255),
    duration interval,
    base_cost numeric,
    genre character varying(255),
    age integer,
    description text,
    action_date timestamp with time zone DEFAULT now(),
    action_type character varying(50) DEFAULT 'DELETE'::character varying
);


ALTER TABLE public.show_history OWNER TO postgres;

--
-- Name: show_history_history_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.show_history ALTER COLUMN history_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.show_history_history_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: show_id_seq1; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.show ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.show_id_seq1
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: ticket; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.ticket (
    id integer NOT NULL,
    premiere_id integer NOT NULL,
    place_id integer NOT NULL,
    price numeric NOT NULL,
    sale_date timestamp with time zone NOT NULL,
    status character varying(50) DEFAULT 'booked'::character varying
);


ALTER TABLE public.ticket OWNER TO postgres;

--
-- Name: ticket_history; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.ticket_history (
    history_id integer NOT NULL,
    ticket_id integer,
    premiere_id integer,
    place_id integer,
    price numeric,
    sale_date timestamp with time zone,
    action_date timestamp with time zone DEFAULT now(),
    action_type character varying(50) DEFAULT 'DELETE'::character varying
);


ALTER TABLE public.ticket_history OWNER TO postgres;

--
-- Name: ticket_history_history_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.ticket_history ALTER COLUMN history_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.ticket_history_history_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: ticket_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.ticket ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.ticket_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: type_place; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.type_place (
    id integer NOT NULL,
    name character varying(255) NOT NULL,
    cost_coeff numeric NOT NULL
);


ALTER TABLE public.type_place OWNER TO postgres;

--
-- Name: type_place_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.type_place ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.type_place_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: premiere id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.premiere ALTER COLUMN id SET DEFAULT nextval('public.premiere_id_seq'::regclass);


--
-- Data for Name: hall; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.hall (id, name, cost_coeff) FROM stdin;
1	Большой зал	1.5
2	Малый зал	1.0
\.


--
-- Data for Name: place; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.place (id, row_place, column_place, hall_id, type_place_id, x, y, width, height) FROM stdin;
1	1	1	1	1	\N	\N	\N	\N
2	1	2	1	1	\N	\N	\N	\N
3	1	3	1	1	\N	\N	\N	\N
4	1	4	1	1	\N	\N	\N	\N
5	1	5	1	1	\N	\N	\N	\N
6	1	6	1	1	\N	\N	\N	\N
7	1	7	1	1	\N	\N	\N	\N
8	1	8	1	1	\N	\N	\N	\N
9	1	9	1	1	\N	\N	\N	\N
10	1	10	1	1	\N	\N	\N	\N
11	1	11	1	1	\N	\N	\N	\N
12	1	12	1	1	\N	\N	\N	\N
13	1	13	1	1	\N	\N	\N	\N
14	1	14	1	1	\N	\N	\N	\N
15	1	15	1	1	\N	\N	\N	\N
16	1	16	1	1	\N	\N	\N	\N
17	1	17	1	1	\N	\N	\N	\N
18	1	18	1	1	\N	\N	\N	\N
19	1	19	1	1	\N	\N	\N	\N
20	1	20	1	1	\N	\N	\N	\N
21	1	21	1	1	\N	\N	\N	\N
22	1	22	1	1	\N	\N	\N	\N
23	1	23	1	1	\N	\N	\N	\N
24	1	24	1	1	\N	\N	\N	\N
25	1	25	1	1	\N	\N	\N	\N
26	1	26	1	1	\N	\N	\N	\N
27	1	27	1	1	\N	\N	\N	\N
28	1	28	1	1	\N	\N	\N	\N
29	1	29	1	1	\N	\N	\N	\N
30	1	30	1	1	\N	\N	\N	\N
31	1	31	1	1	\N	\N	\N	\N
32	1	32	1	1	\N	\N	\N	\N
33	1	33	1	1	\N	\N	\N	\N
34	1	34	1	1	\N	\N	\N	\N
35	1	35	1	1	\N	\N	\N	\N
36	1	36	1	1	\N	\N	\N	\N
37	1	37	1	1	\N	\N	\N	\N
38	1	38	1	1	\N	\N	\N	\N
39	1	39	1	1	\N	\N	\N	\N
40	1	40	1	1	\N	\N	\N	\N
41	2	1	1	1	\N	\N	\N	\N
42	2	2	1	1	\N	\N	\N	\N
43	2	3	1	1	\N	\N	\N	\N
44	2	4	1	1	\N	\N	\N	\N
45	2	5	1	1	\N	\N	\N	\N
46	2	6	1	1	\N	\N	\N	\N
47	2	7	1	1	\N	\N	\N	\N
48	2	8	1	1	\N	\N	\N	\N
49	2	9	1	1	\N	\N	\N	\N
50	2	10	1	1	\N	\N	\N	\N
51	2	11	1	1	\N	\N	\N	\N
52	2	12	1	1	\N	\N	\N	\N
53	2	13	1	1	\N	\N	\N	\N
54	2	14	1	1	\N	\N	\N	\N
55	2	15	1	1	\N	\N	\N	\N
56	2	16	1	1	\N	\N	\N	\N
57	2	17	1	1	\N	\N	\N	\N
58	2	18	1	1	\N	\N	\N	\N
59	2	19	1	1	\N	\N	\N	\N
60	2	20	1	1	\N	\N	\N	\N
61	2	21	1	1	\N	\N	\N	\N
62	2	22	1	1	\N	\N	\N	\N
63	2	23	1	1	\N	\N	\N	\N
64	2	24	1	1	\N	\N	\N	\N
65	2	25	1	1	\N	\N	\N	\N
66	2	26	1	1	\N	\N	\N	\N
67	2	27	1	1	\N	\N	\N	\N
68	2	28	1	1	\N	\N	\N	\N
69	2	29	1	1	\N	\N	\N	\N
70	2	30	1	1	\N	\N	\N	\N
71	2	31	1	1	\N	\N	\N	\N
72	2	32	1	1	\N	\N	\N	\N
73	2	33	1	1	\N	\N	\N	\N
74	2	34	1	1	\N	\N	\N	\N
75	2	35	1	1	\N	\N	\N	\N
76	2	36	1	1	\N	\N	\N	\N
77	2	37	1	1	\N	\N	\N	\N
78	2	38	1	1	\N	\N	\N	\N
79	2	39	1	1	\N	\N	\N	\N
80	2	40	1	1	\N	\N	\N	\N
81	3	1	1	1	\N	\N	\N	\N
82	3	2	1	1	\N	\N	\N	\N
83	3	3	1	1	\N	\N	\N	\N
84	3	4	1	1	\N	\N	\N	\N
85	3	5	1	1	\N	\N	\N	\N
86	3	6	1	1	\N	\N	\N	\N
87	3	7	1	1	\N	\N	\N	\N
88	3	8	1	1	\N	\N	\N	\N
89	3	9	1	1	\N	\N	\N	\N
90	3	10	1	1	\N	\N	\N	\N
91	3	11	1	1	\N	\N	\N	\N
92	3	12	1	1	\N	\N	\N	\N
93	3	13	1	1	\N	\N	\N	\N
94	3	14	1	1	\N	\N	\N	\N
95	3	15	1	1	\N	\N	\N	\N
96	3	16	1	1	\N	\N	\N	\N
97	3	17	1	1	\N	\N	\N	\N
98	3	18	1	1	\N	\N	\N	\N
99	3	19	1	1	\N	\N	\N	\N
100	3	20	1	1	\N	\N	\N	\N
101	3	21	1	1	\N	\N	\N	\N
102	3	22	1	1	\N	\N	\N	\N
103	3	23	1	1	\N	\N	\N	\N
104	3	24	1	1	\N	\N	\N	\N
105	3	25	1	1	\N	\N	\N	\N
106	3	26	1	1	\N	\N	\N	\N
107	3	27	1	1	\N	\N	\N	\N
108	3	28	1	1	\N	\N	\N	\N
109	3	29	1	1	\N	\N	\N	\N
110	3	30	1	1	\N	\N	\N	\N
111	3	31	1	1	\N	\N	\N	\N
112	3	32	1	1	\N	\N	\N	\N
113	3	33	1	1	\N	\N	\N	\N
114	3	34	1	1	\N	\N	\N	\N
115	3	35	1	1	\N	\N	\N	\N
116	3	36	1	1	\N	\N	\N	\N
117	3	37	1	1	\N	\N	\N	\N
118	3	38	1	1	\N	\N	\N	\N
119	3	39	1	1	\N	\N	\N	\N
120	3	40	1	1	\N	\N	\N	\N
121	4	1	1	1	\N	\N	\N	\N
122	4	2	1	1	\N	\N	\N	\N
123	4	3	1	1	\N	\N	\N	\N
124	4	4	1	1	\N	\N	\N	\N
125	4	5	1	1	\N	\N	\N	\N
126	4	6	1	1	\N	\N	\N	\N
127	4	7	1	1	\N	\N	\N	\N
128	4	8	1	1	\N	\N	\N	\N
129	4	9	1	1	\N	\N	\N	\N
130	4	10	1	1	\N	\N	\N	\N
131	4	11	1	1	\N	\N	\N	\N
132	4	12	1	1	\N	\N	\N	\N
133	4	13	1	1	\N	\N	\N	\N
134	4	14	1	1	\N	\N	\N	\N
135	4	15	1	1	\N	\N	\N	\N
136	4	16	1	1	\N	\N	\N	\N
137	4	17	1	1	\N	\N	\N	\N
138	4	18	1	1	\N	\N	\N	\N
139	4	19	1	1	\N	\N	\N	\N
140	4	20	1	1	\N	\N	\N	\N
141	4	21	1	1	\N	\N	\N	\N
142	4	22	1	1	\N	\N	\N	\N
143	4	23	1	1	\N	\N	\N	\N
144	4	24	1	1	\N	\N	\N	\N
145	4	25	1	1	\N	\N	\N	\N
146	4	26	1	1	\N	\N	\N	\N
147	4	27	1	1	\N	\N	\N	\N
148	4	28	1	1	\N	\N	\N	\N
149	4	29	1	1	\N	\N	\N	\N
150	4	30	1	1	\N	\N	\N	\N
151	4	31	1	1	\N	\N	\N	\N
152	4	32	1	1	\N	\N	\N	\N
153	4	33	1	1	\N	\N	\N	\N
154	4	34	1	1	\N	\N	\N	\N
155	4	35	1	1	\N	\N	\N	\N
156	4	36	1	1	\N	\N	\N	\N
157	4	37	1	1	\N	\N	\N	\N
158	4	38	1	1	\N	\N	\N	\N
159	4	39	1	1	\N	\N	\N	\N
160	4	40	1	1	\N	\N	\N	\N
161	5	1	1	1	\N	\N	\N	\N
162	5	2	1	1	\N	\N	\N	\N
163	5	3	1	1	\N	\N	\N	\N
164	5	4	1	1	\N	\N	\N	\N
165	5	5	1	1	\N	\N	\N	\N
166	5	6	1	1	\N	\N	\N	\N
167	5	7	1	1	\N	\N	\N	\N
168	5	8	1	1	\N	\N	\N	\N
169	5	9	1	1	\N	\N	\N	\N
170	5	10	1	1	\N	\N	\N	\N
171	5	11	1	1	\N	\N	\N	\N
172	5	12	1	1	\N	\N	\N	\N
173	5	13	1	1	\N	\N	\N	\N
174	5	14	1	1	\N	\N	\N	\N
175	5	15	1	1	\N	\N	\N	\N
176	5	16	1	1	\N	\N	\N	\N
177	5	17	1	1	\N	\N	\N	\N
178	5	18	1	1	\N	\N	\N	\N
179	5	19	1	1	\N	\N	\N	\N
180	5	20	1	1	\N	\N	\N	\N
181	5	21	1	1	\N	\N	\N	\N
182	5	22	1	1	\N	\N	\N	\N
183	5	23	1	1	\N	\N	\N	\N
184	5	24	1	1	\N	\N	\N	\N
185	5	25	1	1	\N	\N	\N	\N
186	5	26	1	1	\N	\N	\N	\N
187	5	27	1	1	\N	\N	\N	\N
188	5	28	1	1	\N	\N	\N	\N
189	5	29	1	1	\N	\N	\N	\N
190	5	30	1	1	\N	\N	\N	\N
191	5	31	1	1	\N	\N	\N	\N
192	5	32	1	1	\N	\N	\N	\N
193	5	33	1	1	\N	\N	\N	\N
194	5	34	1	1	\N	\N	\N	\N
195	5	35	1	1	\N	\N	\N	\N
196	5	36	1	1	\N	\N	\N	\N
197	5	37	1	1	\N	\N	\N	\N
198	5	38	1	1	\N	\N	\N	\N
199	5	39	1	1	\N	\N	\N	\N
200	5	40	1	1	\N	\N	\N	\N
201	6	1	1	2	\N	\N	\N	\N
202	6	2	1	2	\N	\N	\N	\N
203	6	3	1	2	\N	\N	\N	\N
204	6	4	1	2	\N	\N	\N	\N
205	6	5	1	2	\N	\N	\N	\N
206	6	6	1	2	\N	\N	\N	\N
207	6	7	1	2	\N	\N	\N	\N
208	6	8	1	2	\N	\N	\N	\N
209	6	9	1	2	\N	\N	\N	\N
210	6	10	1	2	\N	\N	\N	\N
211	6	11	1	2	\N	\N	\N	\N
212	6	12	1	2	\N	\N	\N	\N
213	6	13	1	2	\N	\N	\N	\N
214	6	14	1	2	\N	\N	\N	\N
215	6	15	1	2	\N	\N	\N	\N
216	6	16	1	2	\N	\N	\N	\N
217	6	17	1	2	\N	\N	\N	\N
218	6	18	1	2	\N	\N	\N	\N
219	6	19	1	2	\N	\N	\N	\N
220	6	20	1	2	\N	\N	\N	\N
221	6	21	1	2	\N	\N	\N	\N
222	6	22	1	2	\N	\N	\N	\N
223	6	23	1	2	\N	\N	\N	\N
224	6	24	1	2	\N	\N	\N	\N
225	6	25	1	2	\N	\N	\N	\N
226	7	1	1	2	\N	\N	\N	\N
227	7	2	1	2	\N	\N	\N	\N
228	7	3	1	2	\N	\N	\N	\N
229	7	4	1	2	\N	\N	\N	\N
230	7	5	1	2	\N	\N	\N	\N
231	7	6	1	2	\N	\N	\N	\N
232	7	7	1	2	\N	\N	\N	\N
233	7	8	1	2	\N	\N	\N	\N
234	7	9	1	2	\N	\N	\N	\N
235	7	10	1	2	\N	\N	\N	\N
236	7	11	1	2	\N	\N	\N	\N
237	7	12	1	2	\N	\N	\N	\N
238	7	13	1	2	\N	\N	\N	\N
239	7	14	1	2	\N	\N	\N	\N
240	7	15	1	2	\N	\N	\N	\N
241	7	16	1	2	\N	\N	\N	\N
242	7	17	1	2	\N	\N	\N	\N
243	7	18	1	2	\N	\N	\N	\N
244	7	19	1	2	\N	\N	\N	\N
245	7	20	1	2	\N	\N	\N	\N
246	7	21	1	2	\N	\N	\N	\N
247	7	22	1	2	\N	\N	\N	\N
248	7	23	1	2	\N	\N	\N	\N
249	7	24	1	2	\N	\N	\N	\N
250	7	25	1	2	\N	\N	\N	\N
251	8	1	1	2	\N	\N	\N	\N
252	8	2	1	2	\N	\N	\N	\N
253	8	3	1	2	\N	\N	\N	\N
254	8	4	1	2	\N	\N	\N	\N
255	8	5	1	2	\N	\N	\N	\N
256	8	6	1	2	\N	\N	\N	\N
257	8	7	1	2	\N	\N	\N	\N
258	8	8	1	2	\N	\N	\N	\N
259	8	9	1	2	\N	\N	\N	\N
260	8	10	1	2	\N	\N	\N	\N
261	8	11	1	2	\N	\N	\N	\N
262	8	12	1	2	\N	\N	\N	\N
263	8	13	1	2	\N	\N	\N	\N
264	8	14	1	2	\N	\N	\N	\N
265	8	15	1	2	\N	\N	\N	\N
266	8	16	1	2	\N	\N	\N	\N
267	8	17	1	2	\N	\N	\N	\N
268	8	18	1	2	\N	\N	\N	\N
269	8	19	1	2	\N	\N	\N	\N
270	8	20	1	2	\N	\N	\N	\N
271	8	21	1	2	\N	\N	\N	\N
272	8	22	1	2	\N	\N	\N	\N
273	8	23	1	2	\N	\N	\N	\N
274	8	24	1	2	\N	\N	\N	\N
275	8	25	1	2	\N	\N	\N	\N
276	9	1	1	2	\N	\N	\N	\N
277	9	2	1	2	\N	\N	\N	\N
278	9	3	1	2	\N	\N	\N	\N
279	9	4	1	2	\N	\N	\N	\N
280	9	5	1	2	\N	\N	\N	\N
281	9	6	1	2	\N	\N	\N	\N
282	9	7	1	2	\N	\N	\N	\N
283	9	8	1	2	\N	\N	\N	\N
284	9	9	1	2	\N	\N	\N	\N
285	9	10	1	2	\N	\N	\N	\N
286	9	11	1	2	\N	\N	\N	\N
287	9	12	1	2	\N	\N	\N	\N
288	9	13	1	2	\N	\N	\N	\N
289	9	14	1	2	\N	\N	\N	\N
290	9	15	1	2	\N	\N	\N	\N
291	9	16	1	2	\N	\N	\N	\N
292	9	17	1	2	\N	\N	\N	\N
293	9	18	1	2	\N	\N	\N	\N
294	9	19	1	2	\N	\N	\N	\N
295	9	20	1	2	\N	\N	\N	\N
296	9	21	1	2	\N	\N	\N	\N
297	9	22	1	2	\N	\N	\N	\N
298	9	23	1	2	\N	\N	\N	\N
299	9	24	1	2	\N	\N	\N	\N
300	9	25	1	2	\N	\N	\N	\N
301	1	1	2	1	\N	\N	\N	\N
302	1	2	2	1	\N	\N	\N	\N
303	1	3	2	1	\N	\N	\N	\N
304	1	4	2	1	\N	\N	\N	\N
305	1	5	2	1	\N	\N	\N	\N
306	1	6	2	1	\N	\N	\N	\N
307	1	7	2	1	\N	\N	\N	\N
308	1	8	2	1	\N	\N	\N	\N
309	1	9	2	1	\N	\N	\N	\N
310	1	10	2	1	\N	\N	\N	\N
311	1	11	2	1	\N	\N	\N	\N
312	1	12	2	1	\N	\N	\N	\N
313	1	13	2	1	\N	\N	\N	\N
314	1	14	2	1	\N	\N	\N	\N
315	1	15	2	1	\N	\N	\N	\N
316	1	16	2	1	\N	\N	\N	\N
317	1	17	2	1	\N	\N	\N	\N
318	1	18	2	1	\N	\N	\N	\N
319	1	19	2	1	\N	\N	\N	\N
320	1	20	2	1	\N	\N	\N	\N
321	2	1	2	1	\N	\N	\N	\N
322	2	2	2	1	\N	\N	\N	\N
323	2	3	2	1	\N	\N	\N	\N
324	2	4	2	1	\N	\N	\N	\N
325	2	5	2	1	\N	\N	\N	\N
326	2	6	2	1	\N	\N	\N	\N
327	2	7	2	1	\N	\N	\N	\N
328	2	8	2	1	\N	\N	\N	\N
329	2	9	2	1	\N	\N	\N	\N
330	2	10	2	1	\N	\N	\N	\N
331	2	11	2	1	\N	\N	\N	\N
332	2	12	2	1	\N	\N	\N	\N
333	2	13	2	1	\N	\N	\N	\N
334	2	14	2	1	\N	\N	\N	\N
335	2	15	2	1	\N	\N	\N	\N
336	2	16	2	1	\N	\N	\N	\N
337	2	17	2	1	\N	\N	\N	\N
338	2	18	2	1	\N	\N	\N	\N
339	2	19	2	1	\N	\N	\N	\N
340	2	20	2	1	\N	\N	\N	\N
341	3	1	2	1	\N	\N	\N	\N
342	3	2	2	1	\N	\N	\N	\N
343	3	3	2	1	\N	\N	\N	\N
344	3	4	2	1	\N	\N	\N	\N
345	3	5	2	1	\N	\N	\N	\N
346	3	6	2	1	\N	\N	\N	\N
347	3	7	2	1	\N	\N	\N	\N
348	3	8	2	1	\N	\N	\N	\N
349	3	9	2	1	\N	\N	\N	\N
350	3	10	2	1	\N	\N	\N	\N
351	3	11	2	1	\N	\N	\N	\N
352	3	12	2	1	\N	\N	\N	\N
353	3	13	2	1	\N	\N	\N	\N
354	3	14	2	1	\N	\N	\N	\N
355	3	15	2	1	\N	\N	\N	\N
356	3	16	2	1	\N	\N	\N	\N
357	3	17	2	1	\N	\N	\N	\N
358	3	18	2	1	\N	\N	\N	\N
359	3	19	2	1	\N	\N	\N	\N
360	3	20	2	1	\N	\N	\N	\N
361	4	1	2	2	\N	\N	\N	\N
362	4	2	2	2	\N	\N	\N	\N
363	4	3	2	2	\N	\N	\N	\N
364	4	4	2	2	\N	\N	\N	\N
365	4	5	2	2	\N	\N	\N	\N
366	4	6	2	2	\N	\N	\N	\N
367	4	7	2	2	\N	\N	\N	\N
368	4	8	2	2	\N	\N	\N	\N
369	4	9	2	2	\N	\N	\N	\N
370	4	10	2	2	\N	\N	\N	\N
371	4	11	2	2	\N	\N	\N	\N
372	4	12	2	2	\N	\N	\N	\N
373	4	13	2	2	\N	\N	\N	\N
374	4	14	2	2	\N	\N	\N	\N
375	4	15	2	2	\N	\N	\N	\N
376	4	16	2	2	\N	\N	\N	\N
377	4	17	2	2	\N	\N	\N	\N
378	4	18	2	2	\N	\N	\N	\N
379	4	19	2	2	\N	\N	\N	\N
380	4	20	2	2	\N	\N	\N	\N
381	5	1	2	2	\N	\N	\N	\N
382	5	2	2	2	\N	\N	\N	\N
383	5	3	2	2	\N	\N	\N	\N
384	5	4	2	2	\N	\N	\N	\N
385	5	5	2	2	\N	\N	\N	\N
386	5	6	2	2	\N	\N	\N	\N
387	5	7	2	2	\N	\N	\N	\N
388	5	8	2	2	\N	\N	\N	\N
389	5	9	2	2	\N	\N	\N	\N
390	5	10	2	2	\N	\N	\N	\N
391	5	11	2	2	\N	\N	\N	\N
392	5	12	2	2	\N	\N	\N	\N
393	5	13	2	2	\N	\N	\N	\N
394	5	14	2	2	\N	\N	\N	\N
395	5	15	2	2	\N	\N	\N	\N
396	5	16	2	2	\N	\N	\N	\N
397	5	17	2	2	\N	\N	\N	\N
398	5	18	2	2	\N	\N	\N	\N
399	5	19	2	2	\N	\N	\N	\N
400	5	20	2	2	\N	\N	\N	\N
\.


--
-- Data for Name: premiere; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.premiere (id, show_id, time_start, hall_id) FROM stdin;
1	1	2026-12-05 10:00:00+03	1
2	1	2026-12-06 18:30:00+03	1
3	1	2026-12-12 10:00:00+03	1
4	1	2026-12-13 18:30:00+03	1
5	1	2026-12-19 10:00:00+03	1
6	1	2026-12-20 18:30:00+03	1
7	1	2026-12-26 10:00:00+03	1
8	1	2026-12-27 18:30:00+03	1
9	2	2026-12-05 14:00:00+03	2
10	2	2026-12-06 10:00:00+03	1
11	2	2026-12-12 14:00:00+03	2
12	2	2026-12-13 10:00:00+03	1
13	2	2026-12-19 14:00:00+03	2
14	2	2026-12-20 10:00:00+03	1
15	2	2026-12-26 14:00:00+03	2
16	2	2026-12-27 10:00:00+03	1
17	3	2026-12-05 18:30:00+03	1
18	3	2026-12-06 14:30:00+03	2
19	3	2026-12-12 18:30:00+03	1
20	3	2026-12-13 14:30:00+03	2
21	3	2026-12-19 18:30:00+03	1
22	3	2026-12-20 14:30:00+03	2
23	3	2026-12-26 18:30:00+03	1
24	3	2026-12-27 14:30:00+03	2
\.


--
-- Data for Name: premiere_history; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.premiere_history (history_id, premiere_id, show_id, time_start, hall_id, action_date, action_type, old_time_start, old_hall_id) FROM stdin;
\.


--
-- Data for Name: show; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.show (id, name, duration, base_cost, genre, age, description) FROM stdin;
1	Морозко	02:00:00	1500	Сказка	6	Новогодний спектакль
2	Щелкунчик	02:30:00	2000	Сказка	6	Новогодний спектакль
3	Снежная королева	01:45:00	1200	Сказка	6	Новогодний спектакль
\.


--
-- Data for Name: show_history; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.show_history (history_id, show_id, name, duration, base_cost, genre, age, description, action_date, action_type) FROM stdin;
\.


--
-- Data for Name: ticket; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.ticket (id, premiere_id, place_id, price, sale_date, status) FROM stdin;
1	1	242	960.00	2026-11-30 02:59:38.859144+03	paid
2	1	7	3375.00	2026-11-25 22:55:41.312723+03	paid
3	1	210	960.00	2026-11-27 04:30:08.227886+03	paid
4	1	142	3375.00	2026-11-30 21:33:49.693564+03	paid
5	1	188	3375.00	2026-11-22 21:33:40.837923+03	paid
6	1	125	3375.00	2026-11-23 09:23:33.268065+03	paid
7	1	293	960.00	2026-11-21 14:45:25.670869+03	paid
8	1	179	3375.00	2026-11-22 04:30:58.990308+03	paid
9	1	66	3375.00	2026-11-23 11:30:22.142987+03	paid
10	1	155	3375.00	2026-11-21 03:11:41.938091+03	paid
11	1	284	960.00	2026-11-27 04:40:14.309322+03	paid
12	1	115	3375.00	2026-11-22 06:41:28.621907+03	paid
13	1	205	960.00	2026-11-28 22:36:34.086771+03	paid
14	1	20	3375.00	2026-11-25 08:44:46.253816+03	paid
15	1	175	3375.00	2026-11-28 00:23:29.896274+03	paid
16	1	192	3375.00	2026-11-30 18:35:12.1216+03	paid
17	1	207	960.00	2026-11-29 05:23:06.722551+03	paid
18	1	161	3375.00	2026-11-21 14:04:21.585054+03	paid
19	1	144	3375.00	2026-11-25 08:15:52.289365+03	paid
20	1	84	3375.00	2026-11-22 06:03:32.586587+03	paid
21	1	13	3375.00	2026-11-22 19:05:35.196238+03	paid
22	1	297	960.00	2026-11-22 10:26:09.126795+03	paid
23	1	43	3375.00	2026-11-30 06:08:08.058086+03	paid
24	1	217	960.00	2026-11-27 13:45:59.674729+03	paid
25	1	269	960.00	2026-11-24 02:00:59.141933+03	paid
26	1	224	960.00	2026-11-21 21:06:07.36514+03	paid
27	1	162	3375.00	2026-11-28 08:30:13.271826+03	paid
28	1	98	3375.00	2026-11-26 01:32:20.297342+03	paid
29	1	200	3375.00	2026-11-29 20:32:17.669044+03	paid
30	1	238	960.00	2026-11-23 18:46:09.916887+03	paid
31	1	101	3375.00	2026-11-26 20:20:17.067047+03	paid
32	1	226	960.00	2026-11-27 15:30:35.732576+03	paid
33	1	109	3375.00	2026-11-28 05:29:35.515652+03	paid
34	1	187	3375.00	2026-11-22 14:46:15.109271+03	paid
35	1	19	3375.00	2026-11-29 23:39:42.836312+03	paid
36	1	147	3375.00	2026-11-25 20:58:24.986035+03	paid
37	1	136	3375.00	2026-11-27 08:54:49.249141+03	paid
38	1	117	3375.00	2026-11-29 13:24:35.339862+03	paid
39	1	46	3375.00	2026-11-22 21:54:00.019432+03	paid
40	1	273	960.00	2026-11-22 10:59:40.053887+03	paid
41	1	206	960.00	2026-11-22 21:56:38.455895+03	paid
42	1	70	3375.00	2026-11-25 10:00:35.243312+03	paid
43	1	33	3375.00	2026-11-26 08:53:19.730372+03	paid
44	1	166	3375.00	2026-11-26 08:12:33.652238+03	paid
45	1	97	3375.00	2026-11-22 09:21:30.035363+03	paid
46	1	107	3375.00	2026-11-28 23:12:07.185812+03	paid
47	1	119	3375.00	2026-11-29 08:56:22.226391+03	paid
48	1	78	3375.00	2026-11-22 22:28:03.832567+03	paid
49	1	63	3375.00	2026-11-21 13:03:29.162911+03	paid
50	1	17	3375.00	2026-11-26 03:55:55.148647+03	paid
51	1	54	3375.00	2026-11-25 06:04:41.577693+03	paid
52	1	215	960.00	2026-11-26 22:39:26.886438+03	paid
53	1	34	3375.00	2026-11-26 22:55:35.479976+03	paid
54	1	135	3375.00	2026-11-21 23:34:11.889871+03	paid
55	1	133	3375.00	2026-11-28 06:05:14.781674+03	paid
56	1	172	3375.00	2026-11-30 17:25:54.374883+03	paid
57	1	195	3375.00	2026-11-28 02:01:23.3357+03	paid
58	1	128	3375.00	2026-11-26 07:36:34.127229+03	paid
59	1	86	3375.00	2026-11-21 17:15:02.187386+03	paid
60	1	247	960.00	2026-11-28 14:13:57.820136+03	paid
61	1	41	3375.00	2026-11-30 09:01:26.915379+03	paid
62	1	272	960.00	2026-11-30 15:46:22.089218+03	paid
63	1	222	960.00	2026-11-29 10:22:57.779796+03	paid
64	1	298	960.00	2026-11-29 06:26:24.95403+03	paid
65	1	278	960.00	2026-11-21 19:29:28.211718+03	paid
66	1	124	3375.00	2026-11-26 09:28:53.766358+03	paid
67	1	130	3375.00	2026-11-25 12:14:41.096145+03	paid
68	1	218	960.00	2026-11-25 01:56:44.538964+03	paid
69	1	164	3375.00	2026-11-26 14:05:04.626359+03	paid
70	1	110	3375.00	2026-11-27 14:42:15.840731+03	paid
71	1	75	3375.00	2026-11-25 19:57:12.689388+03	paid
72	1	190	3375.00	2026-11-24 18:44:18.675515+03	paid
73	1	234	960.00	2026-11-22 09:32:44.997923+03	paid
74	1	23	3375.00	2026-11-27 03:13:42.114952+03	paid
75	1	39	3375.00	2026-11-27 23:38:49.251804+03	paid
76	1	114	3375.00	2026-11-22 19:45:46.661402+03	paid
77	1	48	3375.00	2026-11-23 06:41:27.491401+03	paid
78	1	191	3375.00	2026-11-30 08:26:21.732272+03	paid
79	1	157	3375.00	2026-11-24 15:23:36.154883+03	paid
80	1	12	3375.00	2026-11-30 04:43:46.815635+03	paid
81	1	150	3375.00	2026-11-29 09:39:32.306633+03	paid
82	1	10	3375.00	2026-11-24 16:59:17.983185+03	paid
83	1	2	3375.00	2026-11-24 06:34:37.871001+03	paid
84	1	257	960.00	2026-11-23 05:52:57.018543+03	paid
85	1	132	3375.00	2026-11-26 03:02:47.339156+03	paid
86	1	264	960.00	2026-11-23 18:41:14.033546+03	paid
87	1	26	3375.00	2026-11-30 06:27:58.528837+03	paid
88	1	52	3375.00	2026-11-20 21:51:05.140349+03	paid
89	1	239	960.00	2026-11-24 15:16:50.102636+03	paid
90	1	59	3375.00	2026-11-30 17:51:49.907339+03	paid
91	1	248	960.00	2026-11-24 14:16:25.260539+03	paid
92	1	201	960.00	2026-11-24 05:37:59.670222+03	paid
93	1	99	3375.00	2026-11-24 17:08:57.807001+03	paid
94	1	111	3375.00	2026-11-28 23:03:57.277878+03	paid
95	1	165	3375.00	2026-11-22 07:22:27.717799+03	paid
96	1	106	3375.00	2026-11-22 05:54:19.502628+03	paid
97	1	286	960.00	2026-11-29 20:33:09.647277+03	paid
98	1	38	3375.00	2026-11-23 05:27:03.464782+03	paid
99	1	240	960.00	2026-11-30 13:59:48.972763+03	paid
100	1	184	3375.00	2026-11-30 17:13:43.39782+03	paid
101	1	266	960.00	2026-11-21 13:13:08.509539+03	paid
102	1	255	960.00	2026-11-30 11:43:00.021505+03	paid
103	1	146	3375.00	2026-11-29 04:59:04.558438+03	paid
104	1	64	3375.00	2026-11-22 16:10:47.048086+03	paid
105	1	69	3375.00	2026-11-30 13:56:19.956577+03	paid
106	1	282	960.00	2026-11-30 11:27:13.836791+03	paid
107	1	49	3375.00	2026-11-27 13:44:26.575469+03	paid
108	1	251	960.00	2026-11-23 22:08:31.850309+03	paid
109	1	152	3375.00	2026-11-22 06:22:02.285632+03	paid
110	1	126	3375.00	2026-11-30 02:47:34.746721+03	paid
111	1	250	960.00	2026-11-21 06:46:50.06486+03	paid
112	1	209	960.00	2026-11-28 18:53:01.299895+03	paid
113	1	230	960.00	2026-11-29 16:29:41.791608+03	paid
114	1	29	3375.00	2026-11-30 16:11:02.106052+03	paid
115	1	268	960.00	2026-11-30 11:54:17.737301+03	paid
116	1	208	960.00	2026-11-24 20:25:08.704951+03	paid
117	1	140	3375.00	2026-11-24 12:34:33.791213+03	paid
118	1	65	3375.00	2026-11-27 04:28:43.839977+03	paid
119	1	202	960.00	2026-11-29 09:59:25.596214+03	paid
120	1	193	3375.00	2026-11-29 00:58:36.202837+03	paid
121	1	68	3375.00	2026-11-24 13:28:26.257737+03	paid
122	1	121	3375.00	2026-11-27 17:52:02.409808+03	paid
123	1	118	3375.00	2026-11-24 07:44:45.816433+03	paid
124	1	122	3375.00	2026-11-27 16:36:56.790992+03	paid
125	1	163	3375.00	2026-11-21 21:13:26.46124+03	paid
126	1	62	3375.00	2026-11-23 19:25:01.506615+03	paid
127	1	116	3375.00	2026-11-21 10:42:51.972643+03	paid
128	1	90	3375.00	2026-11-24 21:46:03.767583+03	paid
129	1	8	3375.00	2026-11-23 17:54:38.256277+03	paid
130	1	37	3375.00	2026-11-28 22:56:25.437526+03	paid
131	1	227	960.00	2026-11-30 17:02:20.138429+03	paid
132	1	252	960.00	2026-11-26 16:50:50.711466+03	paid
133	1	32	3375.00	2026-11-28 08:50:21.295653+03	paid
134	1	123	3375.00	2026-11-30 06:13:41.316528+03	paid
135	1	138	3375.00	2026-11-27 19:29:16.196871+03	paid
136	1	145	3375.00	2026-11-27 13:02:24.244798+03	paid
137	1	221	960.00	2026-11-28 01:39:08.952839+03	paid
138	1	55	3375.00	2026-11-21 15:00:56.859149+03	paid
139	1	183	3375.00	2026-11-22 14:19:29.158192+03	paid
140	1	223	960.00	2026-11-22 23:33:56.43756+03	paid
141	1	168	3375.00	2026-11-23 12:33:16.442152+03	paid
142	1	291	960.00	2026-11-24 06:25:44.275254+03	paid
143	1	67	3375.00	2026-11-21 20:27:53.697038+03	paid
144	1	233	960.00	2026-11-27 08:57:28.137378+03	paid
145	1	203	960.00	2026-11-20 23:25:24.964434+03	paid
146	1	1	3375.00	2026-11-26 11:56:56.588768+03	paid
147	1	6	3375.00	2026-11-24 06:02:07.71315+03	paid
148	1	169	3375.00	2026-11-27 20:44:52.015391+03	paid
149	1	129	3375.00	2026-11-29 07:29:39.871226+03	paid
150	1	103	3375.00	2026-11-30 21:37:45.610798+03	paid
151	1	277	960.00	2026-11-23 18:36:17.124212+03	paid
152	1	167	3375.00	2026-11-24 02:43:50.71906+03	paid
153	1	113	3375.00	2026-11-21 22:36:10.300201+03	paid
154	1	229	960.00	2026-11-22 04:19:35.126554+03	paid
155	1	249	960.00	2026-11-26 12:03:32.238931+03	paid
156	1	178	3375.00	2026-11-28 23:58:38.284769+03	paid
157	1	102	3375.00	2026-11-28 19:28:26.20466+03	paid
158	1	180	3375.00	2026-11-22 01:38:49.592091+03	paid
159	1	289	960.00	2026-11-25 12:49:46.215555+03	paid
160	1	283	960.00	2026-11-21 07:35:00.713454+03	paid
161	1	80	3375.00	2026-11-24 03:26:41.773405+03	paid
162	1	79	3375.00	2026-11-23 12:43:10.055061+03	paid
163	1	91	3375.00	2026-11-29 22:17:35.778592+03	paid
164	1	9	3375.00	2026-11-22 09:49:33.466955+03	paid
165	1	246	960.00	2026-11-28 01:00:33.468438+03	paid
166	1	27	3375.00	2026-11-23 06:37:20.974726+03	paid
167	1	58	3375.00	2026-11-26 15:54:51.242868+03	paid
168	1	174	3375.00	2026-11-25 23:57:43.202266+03	paid
169	1	214	960.00	2026-11-24 02:51:23.933104+03	paid
170	1	198	3375.00	2026-11-30 13:06:04.045097+03	paid
171	1	158	3375.00	2026-11-26 21:21:42.073001+03	paid
172	1	77	3375.00	2026-11-21 18:27:43.209457+03	paid
173	1	74	3375.00	2026-11-24 18:15:38.674749+03	paid
174	1	181	3375.00	2026-11-24 02:04:14.014075+03	paid
175	1	151	3375.00	2026-11-30 01:55:03.343896+03	paid
176	1	82	3375.00	2026-11-21 02:26:11.214922+03	paid
177	1	4	3375.00	2026-11-23 08:57:14.117357+03	paid
178	1	21	3375.00	2026-11-28 01:03:26.830376+03	paid
179	1	36	3375.00	2026-11-26 06:39:32.589869+03	paid
180	1	11	3375.00	2026-11-26 17:03:08.515241+03	paid
181	1	31	3375.00	2026-11-24 03:47:05.29459+03	paid
182	1	105	3375.00	2026-11-22 03:41:46.922777+03	paid
183	1	258	960.00	2026-11-26 03:41:35.019659+03	paid
184	1	61	3375.00	2026-11-25 06:46:49.391703+03	paid
185	1	225	960.00	2026-11-23 13:15:32.315572+03	paid
186	1	153	3375.00	2026-11-30 15:31:00.226753+03	paid
187	1	100	3375.00	2026-11-27 17:29:47.152766+03	paid
188	1	137	3375.00	2026-11-25 03:27:42.874691+03	paid
189	1	260	960.00	2026-11-29 07:35:00.455273+03	paid
190	1	212	960.00	2026-11-22 03:10:25.792539+03	paid
191	1	45	3375.00	2026-11-27 09:40:41.388575+03	paid
192	1	271	960.00	2026-11-29 09:01:54.292357+03	paid
193	1	40	3375.00	2026-11-25 16:48:04.840441+03	paid
194	1	143	3375.00	2026-11-28 02:36:54.216427+03	paid
195	1	244	960.00	2026-11-22 13:48:16.992921+03	paid
196	1	28	3375.00	2026-11-28 12:11:48.506631+03	paid
197	1	170	3375.00	2026-11-29 07:03:02.599554+03	paid
198	1	186	3375.00	2026-11-30 12:12:31.432021+03	paid
199	1	254	960.00	2026-11-25 12:09:13.004546+03	paid
200	1	281	960.00	2026-11-28 15:52:01.768568+03	paid
201	1	120	3375.00	2026-11-26 20:36:50.978045+03	paid
202	1	232	960.00	2026-11-28 03:15:46.125377+03	paid
203	1	213	960.00	2026-11-23 06:18:52.943351+03	paid
204	1	18	3375.00	2026-11-21 12:23:12.031167+03	paid
205	1	72	3375.00	2026-11-25 21:17:02.267923+03	paid
206	1	211	960.00	2026-11-24 15:28:04.320979+03	paid
207	1	231	960.00	2026-11-21 15:44:54.723487+03	paid
208	1	76	3375.00	2026-11-21 23:13:36.319214+03	paid
209	1	294	960.00	2026-11-21 22:09:15.701355+03	paid
210	1	237	960.00	2026-11-23 12:14:41.689262+03	paid
211	1	299	960.00	2026-11-25 19:23:40.617468+03	paid
212	1	42	3375.00	2026-11-28 01:19:09.446093+03	paid
213	1	159	3375.00	2026-11-23 05:31:06.704381+03	paid
214	1	189	3375.00	2026-11-26 13:50:02.648322+03	paid
215	1	262	960.00	2026-11-27 15:02:19.429877+03	paid
216	1	236	960.00	2026-11-23 05:16:25.403677+03	paid
217	1	243	960.00	2026-11-28 00:11:17.783164+03	paid
218	1	296	960.00	2026-11-23 11:24:40.875537+03	paid
219	1	261	960.00	2026-11-28 01:59:59.747271+03	paid
220	1	300	960.00	2026-11-26 05:07:39.339187+03	paid
221	1	112	3375.00	2026-11-26 16:59:25.585364+03	paid
222	1	94	3375.00	2026-11-29 13:26:57.145061+03	paid
223	1	176	3375.00	2026-11-28 06:35:02.433112+03	paid
224	1	259	960.00	2026-11-30 04:03:22.83856+03	paid
225	1	279	960.00	2026-11-23 00:51:34.453618+03	paid
226	1	185	3375.00	2026-11-23 05:07:23.127103+03	paid
227	1	263	960.00	2026-11-26 07:55:29.452935+03	paid
228	1	104	3375.00	2026-11-29 10:35:07.781188+03	paid
229	1	154	3375.00	2026-11-28 21:28:22.894045+03	paid
230	1	3	3375.00	2026-11-21 02:57:51.942607+03	paid
231	1	216	960.00	2026-11-30 14:19:10.194687+03	paid
232	1	22	3375.00	2026-11-30 21:45:35.203264+03	paid
233	1	127	3375.00	2026-11-21 08:49:00.291019+03	paid
234	1	53	3375.00	2026-11-23 14:42:05.464174+03	paid
235	1	148	3375.00	2026-11-22 21:01:46.843606+03	paid
236	1	73	3375.00	2026-11-29 21:17:49.854685+03	paid
237	1	235	960.00	2026-11-29 10:24:56.029715+03	paid
238	1	60	3375.00	2026-11-27 15:57:43.042553+03	paid
239	1	85	3375.00	2026-11-24 01:03:31.713186+03	paid
240	1	219	960.00	2026-11-29 11:50:06.615326+03	paid
241	1	292	960.00	2026-11-29 14:33:11.807893+03	paid
242	1	160	3375.00	2026-11-29 17:10:51.346381+03	paid
243	1	199	3375.00	2026-11-21 06:15:50.880294+03	paid
244	1	108	3375.00	2026-11-30 00:52:28.677631+03	paid
245	1	16	3375.00	2026-11-24 19:18:15.254249+03	paid
246	1	141	3375.00	2026-11-23 10:42:10.899084+03	paid
247	1	44	3375.00	2026-11-28 14:59:54.738615+03	paid
248	1	275	960.00	2026-11-24 14:24:48.896999+03	paid
249	2	186	3375.00	2026-11-29 13:59:58.402131+03	paid
250	2	48	3375.00	2026-11-30 19:02:46.719056+03	paid
251	2	164	3375.00	2026-11-29 10:22:50.213616+03	paid
252	2	247	960.00	2026-11-28 10:31:19.628264+03	paid
253	2	225	960.00	2026-11-22 03:59:17.299361+03	paid
254	2	253	960.00	2026-11-23 12:25:09.194121+03	paid
255	2	69	3375.00	2026-11-27 09:18:04.058972+03	paid
256	2	221	960.00	2026-11-25 02:26:48.962476+03	paid
257	2	274	960.00	2026-11-23 22:27:48.733852+03	paid
258	2	148	3375.00	2026-11-22 01:39:04.583635+03	paid
259	2	250	960.00	2026-11-25 12:46:13.957476+03	paid
260	2	284	960.00	2026-11-24 11:22:01.061789+03	paid
261	2	103	3375.00	2026-11-23 01:42:45.537691+03	paid
262	2	223	960.00	2026-11-27 17:02:47.948482+03	paid
263	2	177	3375.00	2026-11-22 09:16:17.63468+03	paid
264	2	183	3375.00	2026-11-21 05:33:29.139813+03	paid
265	2	99	3375.00	2026-11-28 09:53:50.218684+03	paid
266	2	200	3375.00	2026-11-27 15:08:42.390901+03	paid
267	2	257	960.00	2026-11-25 03:23:43.979648+03	paid
268	2	265	960.00	2026-11-23 22:04:26.259269+03	paid
269	2	231	960.00	2026-11-26 17:58:15.818381+03	paid
270	2	236	960.00	2026-11-27 21:48:25.691306+03	paid
271	2	245	960.00	2026-11-22 01:40:30.116069+03	paid
272	2	267	960.00	2026-11-25 19:57:56.9647+03	paid
273	2	209	960.00	2026-11-23 16:26:07.27958+03	paid
274	2	92	3375.00	2026-11-21 11:41:16.243255+03	paid
275	2	288	960.00	2026-11-26 12:26:56.520422+03	paid
276	2	113	3375.00	2026-11-22 11:49:20.014384+03	paid
277	2	151	3375.00	2026-11-24 00:24:04.99747+03	paid
278	2	234	960.00	2026-11-21 20:21:59.945259+03	paid
279	2	100	3375.00	2026-11-29 23:09:23.526265+03	paid
280	2	263	960.00	2026-11-22 20:31:37.217918+03	paid
281	2	111	3375.00	2026-11-22 01:33:04.131284+03	paid
282	2	211	960.00	2026-11-21 12:01:47.126209+03	paid
283	2	199	3375.00	2026-11-24 19:42:47.911737+03	paid
284	2	142	3375.00	2026-11-22 04:54:43.491874+03	paid
285	2	202	960.00	2026-11-30 02:31:40.152341+03	paid
286	2	130	3375.00	2026-11-29 06:19:21.231407+03	paid
287	2	137	3375.00	2026-11-27 10:14:19.284996+03	paid
288	2	139	3375.00	2026-11-22 16:45:54.385771+03	paid
289	2	159	3375.00	2026-11-28 17:58:47.478491+03	paid
290	2	23	3375.00	2026-11-29 05:28:30.176161+03	paid
291	2	255	960.00	2026-11-24 09:38:19.682469+03	paid
292	2	120	3375.00	2026-11-27 22:48:07.785427+03	paid
293	2	220	960.00	2026-11-26 16:06:59.457483+03	paid
294	2	252	960.00	2026-11-29 10:19:38.182855+03	paid
295	2	58	3375.00	2026-11-22 07:44:27.612981+03	paid
296	2	204	960.00	2026-11-22 17:51:27.725623+03	paid
297	2	42	3375.00	2026-11-21 18:46:25.859498+03	paid
298	2	156	3375.00	2026-11-26 05:38:12.117817+03	paid
299	2	36	3375.00	2026-11-24 16:18:00.116095+03	paid
300	2	153	3375.00	2026-11-22 16:14:02.946897+03	paid
301	2	56	3375.00	2026-11-25 10:55:28.110775+03	paid
302	2	17	3375.00	2026-11-24 06:19:21.787245+03	paid
303	2	180	3375.00	2026-11-21 02:57:18.536527+03	paid
304	2	5	3375.00	2026-11-26 20:31:45.881237+03	paid
305	2	216	960.00	2026-11-24 03:58:43.317866+03	paid
306	2	285	960.00	2026-11-28 07:10:18.11606+03	paid
307	2	300	960.00	2026-11-23 15:14:19.367599+03	paid
308	2	173	3375.00	2026-11-26 21:57:36.043538+03	paid
309	2	28	3375.00	2026-11-24 21:18:52.279045+03	paid
310	2	135	3375.00	2026-11-24 23:00:55.802345+03	paid
311	2	62	3375.00	2026-11-27 12:19:56.627493+03	paid
312	2	193	3375.00	2026-11-23 06:54:13.282836+03	paid
313	2	94	3375.00	2026-11-29 23:07:00.415067+03	paid
314	2	50	3375.00	2026-11-21 07:56:38.050262+03	paid
315	2	259	960.00	2026-11-29 08:20:46.643539+03	paid
316	2	75	3375.00	2026-11-26 16:45:17.794481+03	paid
317	2	141	3375.00	2026-11-24 23:17:51.744265+03	paid
318	2	277	960.00	2026-11-27 19:20:10.000054+03	paid
319	2	244	960.00	2026-11-22 16:48:17.219226+03	paid
320	2	165	3375.00	2026-11-28 07:56:16.436341+03	paid
321	2	238	960.00	2026-11-22 05:14:23.344597+03	paid
322	2	174	3375.00	2026-11-22 00:37:03.444795+03	paid
323	2	271	960.00	2026-11-29 11:40:07.270812+03	paid
324	2	194	3375.00	2026-11-22 02:39:44.083088+03	paid
325	2	60	3375.00	2026-11-27 17:52:26.071952+03	paid
326	2	281	960.00	2026-11-29 07:01:08.659644+03	paid
327	2	254	960.00	2026-11-25 13:45:56.714022+03	paid
328	2	239	960.00	2026-11-28 08:40:40.661897+03	paid
329	2	102	3375.00	2026-11-26 11:28:07.192656+03	paid
330	2	243	960.00	2026-11-23 08:21:16.091008+03	paid
331	2	203	960.00	2026-11-25 19:09:07.546983+03	paid
332	2	133	3375.00	2026-11-26 02:24:49.478128+03	paid
333	2	59	3375.00	2026-11-24 13:31:37.928342+03	paid
334	2	63	3375.00	2026-11-21 00:06:24.263503+03	paid
335	2	175	3375.00	2026-11-21 21:27:41.290342+03	paid
336	2	197	3375.00	2026-11-28 15:14:06.145253+03	paid
337	2	116	3375.00	2026-11-23 14:02:26.674853+03	paid
338	2	44	3375.00	2026-11-25 06:42:44.373751+03	paid
339	2	93	3375.00	2026-11-25 19:45:22.31891+03	paid
340	2	119	3375.00	2026-11-28 18:03:26.185408+03	paid
341	2	176	3375.00	2026-11-25 06:53:30.023144+03	paid
342	2	87	3375.00	2026-11-27 06:16:21.593748+03	paid
343	2	98	3375.00	2026-11-23 00:34:26.850697+03	paid
344	2	179	3375.00	2026-11-21 16:05:55.775474+03	paid
345	2	8	3375.00	2026-11-30 18:47:48.012749+03	paid
346	2	207	960.00	2026-11-30 07:50:21.116936+03	paid
347	2	66	3375.00	2026-11-27 05:33:39.044068+03	paid
348	2	79	3375.00	2026-11-21 15:29:58.067356+03	paid
349	2	145	3375.00	2026-11-22 18:01:02.44769+03	paid
350	2	2	3375.00	2026-11-21 07:21:29.982071+03	paid
351	2	127	3375.00	2026-11-21 11:17:56.902507+03	paid
352	2	29	3375.00	2026-11-24 00:33:10.464207+03	paid
353	2	162	3375.00	2026-11-29 04:43:59.997503+03	paid
354	2	129	3375.00	2026-11-26 13:14:31.076926+03	paid
355	2	67	3375.00	2026-11-21 00:25:58.701407+03	paid
356	2	77	3375.00	2026-11-28 15:16:25.366458+03	paid
357	2	54	3375.00	2026-11-23 16:24:04.851918+03	paid
358	2	37	3375.00	2026-11-21 06:45:35.100187+03	paid
359	2	208	960.00	2026-11-23 16:00:39.973315+03	paid
360	2	45	3375.00	2026-11-23 07:37:01.391219+03	paid
361	2	46	3375.00	2026-11-29 02:07:18.289387+03	paid
362	2	124	3375.00	2026-11-30 15:48:57.600458+03	paid
363	2	269	960.00	2026-11-29 02:13:36.729698+03	paid
364	2	105	3375.00	2026-11-23 08:22:08.247999+03	paid
365	2	96	3375.00	2026-11-28 03:28:43.649639+03	paid
366	2	61	3375.00	2026-11-28 12:02:56.507776+03	paid
367	2	249	960.00	2026-11-28 04:21:03.128788+03	paid
368	2	272	960.00	2026-11-24 15:01:24.588358+03	paid
369	2	24	3375.00	2026-11-25 12:49:38.856081+03	paid
370	2	293	960.00	2026-11-21 05:51:59.686578+03	paid
371	2	53	3375.00	2026-11-27 06:31:36.95345+03	paid
372	2	224	960.00	2026-11-23 17:33:54.595093+03	paid
373	2	89	3375.00	2026-11-26 02:35:23.713654+03	paid
374	2	109	3375.00	2026-11-26 10:58:57.707282+03	paid
375	2	152	3375.00	2026-11-29 11:26:17.189828+03	paid
376	2	41	3375.00	2026-11-27 12:13:47.535835+03	paid
377	2	217	960.00	2026-11-24 01:39:56.685085+03	paid
378	2	81	3375.00	2026-11-25 14:24:26.302932+03	paid
379	3	254	960.00	2026-11-26 09:56:33.914728+03	paid
380	3	123	3375.00	2026-11-22 16:47:21.726253+03	paid
381	3	222	960.00	2026-11-21 04:03:17.28209+03	paid
382	3	32	3375.00	2026-11-21 05:37:01.567025+03	paid
383	3	203	960.00	2026-11-28 05:35:21.384916+03	paid
384	3	219	960.00	2026-11-25 03:34:05.695996+03	paid
385	3	159	3375.00	2026-11-25 14:54:18.149968+03	paid
386	3	175	3375.00	2026-11-24 20:29:43.397666+03	paid
387	3	128	3375.00	2026-11-22 12:03:01.664676+03	paid
388	3	42	3375.00	2026-11-30 07:20:11.463332+03	paid
389	3	64	3375.00	2026-11-29 09:13:38.098781+03	paid
390	3	147	3375.00	2026-11-25 15:03:35.522309+03	paid
391	3	171	3375.00	2026-11-22 23:32:23.232443+03	paid
392	3	200	3375.00	2026-11-21 13:01:29.88809+03	paid
393	3	74	3375.00	2026-11-23 20:05:19.943816+03	paid
394	3	252	960.00	2026-11-23 15:48:24.279273+03	paid
395	3	119	3375.00	2026-11-22 17:30:37.855356+03	paid
396	3	190	3375.00	2026-11-22 05:56:31.681919+03	paid
397	3	182	3375.00	2026-11-28 19:08:59.698394+03	paid
398	3	265	960.00	2026-11-25 01:07:36.394814+03	paid
399	3	114	3375.00	2026-11-27 21:59:52.040807+03	paid
400	3	156	3375.00	2026-11-30 13:26:44.419395+03	paid
401	3	46	3375.00	2026-11-25 18:30:15.287436+03	paid
402	3	170	3375.00	2026-11-29 14:47:08.180409+03	paid
403	3	110	3375.00	2026-11-27 02:29:06.910655+03	paid
404	3	47	3375.00	2026-11-29 04:02:54.321804+03	paid
405	3	221	960.00	2026-11-28 13:07:35.227184+03	paid
406	3	246	960.00	2026-11-24 03:56:25.245629+03	paid
407	3	186	3375.00	2026-11-25 05:13:18.257615+03	paid
408	3	10	3375.00	2026-11-24 04:54:25.18024+03	paid
409	3	258	960.00	2026-11-22 00:29:19.239498+03	paid
410	3	94	3375.00	2026-11-21 16:15:13.181556+03	paid
411	3	25	3375.00	2026-11-28 01:42:03.812496+03	paid
412	3	248	960.00	2026-11-30 09:12:35.792401+03	paid
413	3	226	960.00	2026-11-28 04:57:49.58205+03	paid
414	3	173	3375.00	2026-11-28 19:35:11.397626+03	paid
415	3	59	3375.00	2026-11-23 06:41:20.435312+03	paid
416	3	112	3375.00	2026-11-24 08:09:43.625813+03	paid
417	3	154	3375.00	2026-11-22 22:12:13.709294+03	paid
418	3	296	960.00	2026-11-25 02:29:59.585663+03	paid
419	3	120	3375.00	2026-11-23 23:51:54.085999+03	paid
420	3	111	3375.00	2026-11-21 06:04:29.740653+03	paid
421	3	178	3375.00	2026-11-22 12:22:24.242209+03	paid
422	3	198	3375.00	2026-11-24 15:41:58.39444+03	paid
423	3	272	960.00	2026-11-28 04:06:56.027485+03	paid
424	3	157	3375.00	2026-11-21 06:14:39.36549+03	paid
425	3	144	3375.00	2026-11-30 20:09:40.484249+03	paid
426	3	244	960.00	2026-11-26 21:36:05.736722+03	paid
427	3	24	3375.00	2026-11-23 10:24:17.469315+03	paid
428	3	52	3375.00	2026-11-28 08:34:35.056993+03	paid
429	3	65	3375.00	2026-11-30 01:25:55.65734+03	paid
430	3	256	960.00	2026-11-24 03:05:24.248652+03	paid
431	3	297	960.00	2026-11-30 17:14:53.221845+03	paid
432	3	290	960.00	2026-11-24 13:06:46.060903+03	paid
433	3	250	960.00	2026-11-24 18:04:44.511965+03	paid
434	3	167	3375.00	2026-11-30 08:48:02.559308+03	paid
435	3	102	3375.00	2026-11-21 11:23:36.408921+03	paid
436	3	177	3375.00	2026-11-26 22:55:22.280169+03	paid
437	3	295	960.00	2026-11-28 06:39:22.702575+03	paid
438	3	78	3375.00	2026-11-23 12:48:23.074799+03	paid
439	3	261	960.00	2026-11-25 17:47:30.332563+03	paid
440	3	101	3375.00	2026-11-25 04:10:04.929289+03	paid
441	3	191	3375.00	2026-11-28 13:58:57.858387+03	paid
442	3	205	960.00	2026-11-24 06:01:19.63619+03	paid
443	3	286	960.00	2026-11-27 08:40:20.515995+03	paid
444	3	266	960.00	2026-11-27 17:35:24.120129+03	paid
445	3	36	3375.00	2026-11-30 15:15:13.206829+03	paid
446	3	233	960.00	2026-11-23 16:06:47.519005+03	paid
447	3	204	960.00	2026-11-22 16:15:09.443646+03	paid
448	3	21	3375.00	2026-11-21 12:12:52.877064+03	paid
449	3	107	3375.00	2026-11-26 17:35:06.002661+03	paid
450	3	220	960.00	2026-11-29 11:32:32.103119+03	paid
451	3	29	3375.00	2026-11-24 21:45:08.628568+03	paid
452	3	53	3375.00	2026-11-27 04:41:17.247442+03	paid
453	3	84	3375.00	2026-11-24 16:49:44.554293+03	paid
454	3	183	3375.00	2026-11-26 11:29:19.64295+03	paid
455	3	249	960.00	2026-11-29 21:06:42.442364+03	paid
456	3	20	3375.00	2026-11-29 05:11:00.708629+03	paid
457	3	126	3375.00	2026-11-28 08:21:51.875387+03	paid
458	3	67	3375.00	2026-11-28 01:48:38.930332+03	paid
459	3	276	960.00	2026-11-25 10:28:00.235066+03	paid
460	3	39	3375.00	2026-11-29 05:35:10.68871+03	paid
461	3	8	3375.00	2026-11-27 08:14:34.872925+03	paid
462	3	139	3375.00	2026-11-27 15:07:10.69637+03	paid
463	3	164	3375.00	2026-11-27 05:19:18.85186+03	paid
464	3	217	960.00	2026-11-26 12:32:45.689185+03	paid
465	3	262	960.00	2026-11-27 01:59:55.564801+03	paid
466	3	22	3375.00	2026-11-26 11:56:03.399473+03	paid
467	3	146	3375.00	2026-11-26 14:45:31.518106+03	paid
468	3	98	3375.00	2026-11-30 06:02:10.956728+03	paid
469	3	35	3375.00	2026-11-27 03:33:35.377711+03	paid
470	3	169	3375.00	2026-11-22 20:10:02.608326+03	paid
471	3	197	3375.00	2026-11-30 05:02:24.603014+03	paid
472	3	62	3375.00	2026-11-29 02:20:41.809264+03	paid
473	3	88	3375.00	2026-11-28 19:35:21.425764+03	paid
474	3	293	960.00	2026-11-22 13:58:24.287747+03	paid
475	3	275	960.00	2026-11-29 09:55:26.014647+03	paid
476	3	291	960.00	2026-11-27 18:36:27.858659+03	paid
477	3	1	3375.00	2026-11-27 04:03:33.762936+03	paid
478	3	133	3375.00	2026-11-27 12:47:43.484468+03	paid
479	3	89	3375.00	2026-11-24 14:53:51.33635+03	paid
480	3	234	960.00	2026-11-25 23:24:46.022921+03	paid
481	3	61	3375.00	2026-11-29 16:10:23.411713+03	paid
482	3	287	960.00	2026-11-29 10:01:43.522036+03	paid
483	3	214	960.00	2026-11-28 16:33:15.08518+03	paid
484	3	238	960.00	2026-11-26 17:29:18.639404+03	paid
485	3	225	960.00	2026-11-24 01:37:19.461418+03	paid
486	3	72	3375.00	2026-11-23 03:22:04.337611+03	paid
487	3	3	3375.00	2026-11-29 06:36:12.356092+03	paid
488	3	224	960.00	2026-11-23 07:25:54.381735+03	paid
489	3	194	3375.00	2026-11-21 23:30:31.959511+03	paid
490	3	185	3375.00	2026-11-27 19:56:17.490348+03	paid
491	3	253	960.00	2026-11-25 07:45:21.957981+03	paid
492	3	174	3375.00	2026-11-24 19:23:40.156592+03	paid
493	3	11	3375.00	2026-11-22 23:13:03.153463+03	paid
494	3	19	3375.00	2026-11-27 16:57:38.047535+03	paid
495	3	93	3375.00	2026-11-21 19:21:54.590275+03	paid
496	3	284	960.00	2026-11-21 19:19:15.189782+03	paid
497	3	4	3375.00	2026-11-23 01:44:10.314139+03	paid
498	3	77	3375.00	2026-11-22 08:02:29.872773+03	paid
499	3	66	3375.00	2026-11-26 19:51:24.535668+03	paid
500	3	31	3375.00	2026-11-30 21:00:02.741241+03	paid
501	3	57	3375.00	2026-11-30 17:30:26.601674+03	paid
502	3	152	3375.00	2026-11-30 10:37:26.151654+03	paid
503	3	138	3375.00	2026-11-27 00:33:17.167442+03	paid
504	3	103	3375.00	2026-11-29 02:52:37.039924+03	paid
505	3	150	3375.00	2026-11-24 16:00:38.292767+03	paid
506	3	83	3375.00	2026-11-29 13:57:05.42021+03	paid
507	3	207	960.00	2026-11-25 01:07:26.368241+03	paid
508	3	16	3375.00	2026-11-24 08:52:56.495615+03	paid
509	3	125	3375.00	2026-11-25 11:53:22.686744+03	paid
510	3	151	3375.00	2026-11-21 02:51:09.604126+03	paid
511	3	148	3375.00	2026-11-26 09:18:43.002255+03	paid
512	3	245	960.00	2026-11-24 21:50:21.735116+03	paid
513	3	30	3375.00	2026-11-20 22:57:39.982828+03	paid
514	3	192	3375.00	2026-11-26 22:13:20.839007+03	paid
515	3	289	960.00	2026-11-30 01:43:24.715422+03	paid
516	3	211	960.00	2026-11-25 08:20:40.886513+03	paid
517	3	230	960.00	2026-11-25 04:01:16.022318+03	paid
518	3	55	3375.00	2026-11-23 23:00:43.301738+03	paid
519	3	2	3375.00	2026-11-29 18:51:00.226587+03	paid
520	3	273	960.00	2026-11-29 07:46:29.580323+03	paid
521	3	100	3375.00	2026-11-27 15:08:24.818743+03	paid
522	3	257	960.00	2026-11-27 03:19:39.260855+03	paid
523	3	208	960.00	2026-11-23 15:01:23.08524+03	paid
524	3	118	3375.00	2026-11-24 13:25:25.786014+03	paid
525	3	6	3375.00	2026-11-21 15:19:26.010263+03	paid
526	3	223	960.00	2026-11-26 23:29:39.987348+03	paid
527	3	212	960.00	2026-11-22 14:54:59.0027+03	paid
528	3	236	960.00	2026-11-27 16:23:24.770844+03	paid
529	3	299	960.00	2026-11-24 18:31:05.633675+03	paid
530	3	58	3375.00	2026-11-21 20:07:26.146136+03	paid
531	3	280	960.00	2026-11-26 19:12:55.010239+03	paid
532	3	96	3375.00	2026-11-26 17:48:59.701035+03	paid
533	3	213	960.00	2026-11-25 10:33:27.504628+03	paid
534	3	43	3375.00	2026-11-29 16:42:50.310051+03	paid
535	3	70	3375.00	2026-11-29 08:17:46.432092+03	paid
536	3	149	3375.00	2026-11-20 23:39:37.509267+03	paid
537	3	282	960.00	2026-11-29 20:25:14.798423+03	paid
538	3	145	3375.00	2026-11-24 14:28:17.201105+03	paid
539	3	95	3375.00	2026-11-30 00:59:03.344145+03	paid
540	3	136	3375.00	2026-11-23 06:01:13.51404+03	paid
541	3	247	960.00	2026-11-28 23:53:24.918829+03	paid
542	3	109	3375.00	2026-11-24 13:09:17.317721+03	paid
543	3	260	960.00	2026-11-21 01:51:56.694082+03	paid
544	4	76	3375.00	2026-11-29 18:20:32.113449+03	paid
545	4	205	960.00	2026-11-25 06:21:51.721072+03	paid
546	4	78	3375.00	2026-11-30 15:35:18.721922+03	paid
547	4	266	960.00	2026-11-25 01:23:17.026648+03	paid
548	4	36	3375.00	2026-11-22 20:35:41.06092+03	paid
549	4	184	3375.00	2026-11-28 19:50:25.167463+03	paid
550	4	208	960.00	2026-11-27 11:40:22.988907+03	paid
551	4	158	3375.00	2026-11-29 20:54:29.061813+03	paid
552	4	33	3375.00	2026-11-25 19:45:38.417103+03	paid
553	4	92	3375.00	2026-11-29 23:45:17.360769+03	paid
554	4	282	960.00	2026-11-21 19:04:29.959215+03	paid
555	4	91	3375.00	2026-11-27 16:44:48.300308+03	paid
556	4	242	960.00	2026-11-28 21:57:24.188027+03	paid
557	4	90	3375.00	2026-11-29 22:33:27.052517+03	paid
558	4	120	3375.00	2026-11-21 00:29:17.743078+03	paid
559	4	38	3375.00	2026-11-24 19:52:06.029538+03	paid
560	4	275	960.00	2026-11-26 09:00:09.178093+03	paid
561	4	77	3375.00	2026-11-24 16:30:04.628329+03	paid
562	4	274	960.00	2026-11-30 15:39:15.934069+03	paid
563	4	14	3375.00	2026-11-26 11:40:13.991734+03	paid
564	4	65	3375.00	2026-11-23 08:01:18.684185+03	paid
565	4	169	3375.00	2026-11-23 02:42:23.23595+03	paid
566	4	101	3375.00	2026-11-30 13:49:35.741998+03	paid
567	4	277	960.00	2026-11-28 15:58:04.742299+03	paid
568	4	161	3375.00	2026-11-28 06:36:21.235254+03	paid
569	4	123	3375.00	2026-11-23 19:22:59.516737+03	paid
570	4	291	960.00	2026-11-28 09:30:24.837049+03	paid
571	4	278	960.00	2026-11-21 18:49:07.259307+03	paid
572	4	124	3375.00	2026-11-30 01:24:53.09629+03	paid
573	4	30	3375.00	2026-11-26 14:13:16.42424+03	paid
574	4	199	3375.00	2026-11-23 08:22:12.436077+03	paid
575	4	164	3375.00	2026-11-20 22:22:19.89041+03	paid
576	4	300	960.00	2026-11-29 14:50:07.456144+03	paid
577	4	168	3375.00	2026-11-27 15:53:55.94496+03	paid
578	4	20	3375.00	2026-11-21 23:24:56.043141+03	paid
579	4	172	3375.00	2026-11-23 00:52:17.748373+03	paid
580	4	110	3375.00	2026-11-26 14:46:21.106357+03	paid
581	4	186	3375.00	2026-11-21 18:26:39.664886+03	paid
582	4	21	3375.00	2026-11-22 20:06:02.587065+03	paid
583	4	193	3375.00	2026-11-23 22:04:17.950225+03	paid
584	4	150	3375.00	2026-11-30 08:31:28.683544+03	paid
585	4	93	3375.00	2026-11-22 04:10:21.831006+03	paid
586	4	149	3375.00	2026-11-23 22:45:59.723918+03	paid
587	4	233	960.00	2026-11-29 19:05:39.754473+03	paid
588	4	296	960.00	2026-11-25 06:12:35.123041+03	paid
589	4	27	3375.00	2026-11-28 05:38:09.040709+03	paid
590	4	89	3375.00	2026-11-30 00:16:58.502571+03	paid
591	4	57	3375.00	2026-11-27 01:29:48.617103+03	paid
592	4	230	960.00	2026-11-26 01:38:54.659498+03	paid
593	4	40	3375.00	2026-11-20 23:59:11.647575+03	paid
594	4	23	3375.00	2026-11-27 23:34:23.397936+03	paid
595	4	44	3375.00	2026-11-24 19:11:33.522537+03	paid
596	4	232	960.00	2026-11-21 00:16:55.319201+03	paid
597	4	153	3375.00	2026-11-23 17:42:33.219782+03	paid
598	4	204	960.00	2026-11-23 09:36:07.757473+03	paid
599	4	171	3375.00	2026-11-26 19:21:15.396874+03	paid
600	4	250	960.00	2026-11-25 19:34:31.379671+03	paid
601	4	260	960.00	2026-11-28 07:07:00.162705+03	paid
602	4	194	3375.00	2026-11-30 07:23:03.281545+03	paid
603	4	34	3375.00	2026-11-30 08:02:35.204622+03	paid
604	4	141	3375.00	2026-11-22 04:21:55.761556+03	paid
605	4	207	960.00	2026-11-21 12:59:56.028308+03	paid
606	4	264	960.00	2026-11-30 05:17:21.361335+03	paid
607	4	175	3375.00	2026-11-28 02:03:05.874147+03	paid
608	4	37	3375.00	2026-11-25 08:21:30.00756+03	paid
609	4	289	960.00	2026-11-27 00:55:47.804383+03	paid
610	4	42	3375.00	2026-11-24 22:28:42.90973+03	paid
611	4	71	3375.00	2026-11-23 22:21:39.675819+03	paid
612	4	240	960.00	2026-11-23 16:48:36.907684+03	paid
613	4	82	3375.00	2026-11-24 19:12:07.486123+03	paid
614	4	160	3375.00	2026-11-23 09:39:36.132349+03	paid
615	4	258	960.00	2026-11-29 04:33:52.742946+03	paid
616	4	209	960.00	2026-11-27 13:00:08.532858+03	paid
617	4	98	3375.00	2026-11-22 04:41:26.396104+03	paid
618	4	247	960.00	2026-11-27 07:12:11.569982+03	paid
619	4	79	3375.00	2026-11-24 12:28:42.272962+03	paid
620	4	218	960.00	2026-11-30 17:15:06.257425+03	paid
621	4	170	3375.00	2026-11-29 01:39:28.496427+03	paid
622	4	252	960.00	2026-11-25 06:23:22.623648+03	paid
623	4	81	3375.00	2026-11-30 15:02:51.624789+03	paid
624	4	177	3375.00	2026-11-28 10:28:36.783521+03	paid
625	4	223	960.00	2026-11-30 14:36:06.995224+03	paid
626	4	241	960.00	2026-11-27 00:14:11.465983+03	paid
627	4	80	3375.00	2026-11-26 18:37:30.941512+03	paid
628	4	5	3375.00	2026-11-26 04:20:48.815433+03	paid
629	4	99	3375.00	2026-11-29 10:01:54.683695+03	paid
630	4	235	960.00	2026-11-26 11:13:43.894091+03	paid
631	4	273	960.00	2026-11-29 07:23:01.470203+03	paid
632	4	290	960.00	2026-11-26 22:38:09.054815+03	paid
633	4	137	3375.00	2026-11-27 16:57:25.971653+03	paid
634	4	19	3375.00	2026-11-26 13:59:36.802698+03	paid
635	4	227	960.00	2026-11-22 21:17:18.062234+03	paid
636	4	234	960.00	2026-11-29 04:20:09.292421+03	paid
637	4	133	3375.00	2026-11-21 07:34:45.416849+03	paid
638	4	188	3375.00	2026-11-20 22:13:30.110941+03	paid
639	4	142	3375.00	2026-11-21 13:39:33.156213+03	paid
640	4	239	960.00	2026-11-26 00:35:09.074148+03	paid
641	4	53	3375.00	2026-11-28 14:11:30.08423+03	paid
642	4	106	3375.00	2026-11-22 17:39:52.134449+03	paid
643	4	32	3375.00	2026-11-21 14:49:29.484209+03	paid
644	4	276	960.00	2026-11-29 15:56:39.05023+03	paid
645	4	100	3375.00	2026-11-27 04:26:10.95126+03	paid
646	4	121	3375.00	2026-11-28 11:47:40.294201+03	paid
647	4	163	3375.00	2026-11-24 13:00:00.356297+03	paid
648	4	97	3375.00	2026-11-21 19:29:29.453922+03	paid
649	4	272	960.00	2026-11-22 23:55:06.335313+03	paid
650	4	94	3375.00	2026-11-26 00:39:45.251782+03	paid
651	4	122	3375.00	2026-11-22 19:19:03.538911+03	paid
652	4	47	3375.00	2026-11-30 07:12:16.801012+03	paid
653	4	243	960.00	2026-11-24 22:34:11.61814+03	paid
654	4	180	3375.00	2026-11-25 22:40:25.915762+03	paid
655	4	292	960.00	2026-11-23 08:42:19.336977+03	paid
656	4	283	960.00	2026-11-26 07:04:28.250506+03	paid
657	4	70	3375.00	2026-11-29 19:08:47.233491+03	paid
658	4	2	3375.00	2026-11-30 21:21:56.085614+03	paid
659	4	115	3375.00	2026-11-30 14:17:55.233925+03	paid
660	4	206	960.00	2026-11-21 02:20:51.324847+03	paid
661	4	156	3375.00	2026-11-20 23:07:46.060042+03	paid
662	4	286	960.00	2026-11-25 05:08:52.7161+03	paid
663	4	217	960.00	2026-11-21 12:07:36.238574+03	paid
664	4	61	3375.00	2026-11-24 15:54:18.032028+03	paid
665	4	68	3375.00	2026-11-24 20:45:35.760624+03	paid
666	4	298	960.00	2026-11-26 15:33:35.698655+03	paid
667	4	9	3375.00	2026-11-27 04:00:57.687197+03	paid
668	4	86	3375.00	2026-11-22 23:15:37.115111+03	paid
669	4	67	3375.00	2026-11-26 08:46:44.156785+03	paid
670	4	45	3375.00	2026-11-29 23:53:41.127412+03	paid
671	4	299	960.00	2026-11-28 23:14:44.683612+03	paid
672	4	221	960.00	2026-11-25 16:59:34.100211+03	paid
673	4	48	3375.00	2026-11-26 19:06:45.453166+03	paid
674	4	64	3375.00	2026-11-30 18:07:14.815013+03	paid
675	4	12	3375.00	2026-11-29 07:34:01.608892+03	paid
676	4	178	3375.00	2026-11-23 19:16:02.491875+03	paid
677	4	7	3375.00	2026-11-30 03:58:30.905697+03	paid
678	4	46	3375.00	2026-11-24 19:06:24.685438+03	paid
679	4	136	3375.00	2026-11-29 23:09:23.640388+03	paid
680	4	140	3375.00	2026-11-29 20:53:43.431193+03	paid
681	4	294	960.00	2026-11-22 21:40:31.601664+03	paid
682	4	192	3375.00	2026-11-29 07:47:59.709513+03	paid
683	4	201	960.00	2026-11-30 08:06:37.512337+03	paid
684	4	251	960.00	2026-11-21 12:08:12.323041+03	paid
685	4	257	960.00	2026-11-22 20:24:10.173025+03	paid
686	4	213	960.00	2026-11-28 17:57:06.604696+03	paid
687	4	219	960.00	2026-11-29 14:58:39.551017+03	paid
688	4	265	960.00	2026-11-30 19:20:31.771894+03	paid
689	4	1	3375.00	2026-11-21 19:53:33.002308+03	paid
690	4	284	960.00	2026-11-28 10:20:24.114867+03	paid
691	4	39	3375.00	2026-11-27 23:54:33.714259+03	paid
692	4	295	960.00	2026-11-27 00:53:02.344479+03	paid
693	4	229	960.00	2026-11-25 10:49:23.249848+03	paid
694	4	143	3375.00	2026-11-22 07:32:34.306531+03	paid
695	4	270	960.00	2026-11-29 22:53:27.013682+03	paid
696	4	83	3375.00	2026-11-27 09:51:37.529536+03	paid
697	4	59	3375.00	2026-11-24 20:29:24.973026+03	paid
698	4	85	3375.00	2026-11-26 18:18:29.428995+03	paid
699	4	202	960.00	2026-11-28 12:45:25.110381+03	paid
700	4	104	3375.00	2026-11-23 23:04:27.238766+03	paid
701	4	75	3375.00	2026-11-28 08:40:59.375044+03	paid
702	4	288	960.00	2026-11-23 14:16:33.117105+03	paid
703	4	43	3375.00	2026-11-24 04:40:45.615375+03	paid
704	4	225	960.00	2026-11-24 03:13:35.068866+03	paid
705	4	183	3375.00	2026-11-30 05:18:57.017252+03	paid
706	4	271	960.00	2026-11-22 13:12:31.136385+03	paid
707	4	35	3375.00	2026-11-23 14:12:42.477447+03	paid
708	4	146	3375.00	2026-11-22 21:33:42.915879+03	paid
709	4	130	3375.00	2026-11-29 00:09:29.799171+03	paid
710	4	4	3375.00	2026-11-26 17:50:19.51015+03	paid
711	4	216	960.00	2026-11-29 20:43:22.43926+03	paid
712	4	56	3375.00	2026-11-25 01:20:03.096135+03	paid
713	4	62	3375.00	2026-11-26 06:41:20.764838+03	paid
714	4	154	3375.00	2026-11-29 23:16:03.082915+03	paid
715	4	144	3375.00	2026-11-28 10:44:45.911047+03	paid
716	4	281	960.00	2026-11-25 02:25:31.791414+03	paid
717	4	189	3375.00	2026-11-21 08:55:26.368361+03	paid
718	4	249	960.00	2026-11-28 14:13:56.630265+03	paid
719	4	10	3375.00	2026-11-28 02:49:45.86953+03	paid
720	4	187	3375.00	2026-11-24 03:59:59.588256+03	paid
721	4	259	960.00	2026-11-27 14:18:57.712458+03	paid
722	4	117	3375.00	2026-11-21 20:20:28.989002+03	paid
723	4	118	3375.00	2026-11-24 23:14:28.465821+03	paid
724	4	84	3375.00	2026-11-26 06:49:56.687493+03	paid
725	4	51	3375.00	2026-11-24 03:09:43.584998+03	paid
726	4	8	3375.00	2026-11-22 02:26:50.075096+03	paid
727	4	128	3375.00	2026-11-26 08:44:28.114283+03	paid
728	4	72	3375.00	2026-11-27 22:52:01.524565+03	paid
729	4	103	3375.00	2026-11-29 15:45:12.274871+03	paid
730	4	41	3375.00	2026-11-25 01:05:39.098347+03	paid
731	4	13	3375.00	2026-11-21 10:22:38.652223+03	paid
732	4	116	3375.00	2026-11-26 08:26:18.789578+03	paid
733	4	148	3375.00	2026-11-22 08:49:23.016968+03	paid
734	4	280	960.00	2026-11-23 20:09:44.864427+03	paid
735	4	54	3375.00	2026-11-23 12:23:37.444431+03	paid
736	5	275	960.00	2026-11-26 14:40:23.449753+03	paid
737	5	145	3375.00	2026-11-25 13:07:10.053612+03	paid
738	5	79	3375.00	2026-11-25 19:35:43.582977+03	paid
739	5	107	3375.00	2026-11-25 08:16:00.372446+03	paid
740	5	138	3375.00	2026-11-28 00:00:22.997784+03	paid
741	5	106	3375.00	2026-11-26 20:26:16.766696+03	paid
742	5	218	960.00	2026-11-26 12:41:51.936984+03	paid
743	5	240	960.00	2026-11-24 03:00:45.152119+03	paid
744	5	139	3375.00	2026-11-27 09:37:52.248479+03	paid
745	5	27	3375.00	2026-11-25 21:53:58.848143+03	paid
746	5	17	3375.00	2026-11-30 18:00:44.699051+03	paid
747	5	195	3375.00	2026-11-24 04:47:47.710339+03	paid
748	5	98	3375.00	2026-11-24 10:24:48.433648+03	paid
749	5	84	3375.00	2026-11-25 03:23:01.543798+03	paid
750	5	141	3375.00	2026-11-23 13:41:19.165928+03	paid
751	5	35	3375.00	2026-11-21 04:24:45.535329+03	paid
752	5	201	960.00	2026-11-23 02:52:20.610494+03	paid
753	5	89	3375.00	2026-11-28 21:59:30.16713+03	paid
754	5	59	3375.00	2026-11-28 22:42:56.626304+03	paid
755	5	263	960.00	2026-11-29 05:31:58.405928+03	paid
756	5	70	3375.00	2026-11-20 22:09:19.291156+03	paid
757	5	169	3375.00	2026-11-24 03:15:14.232485+03	paid
758	5	160	3375.00	2026-11-25 18:37:47.060237+03	paid
759	5	86	3375.00	2026-11-27 08:08:02.878852+03	paid
760	5	128	3375.00	2026-11-29 08:31:30.496539+03	paid
761	5	110	3375.00	2026-11-26 21:52:03.450548+03	paid
762	5	119	3375.00	2026-11-21 22:30:14.700528+03	paid
763	5	116	3375.00	2026-11-20 23:15:06.552529+03	paid
764	5	147	3375.00	2026-11-22 06:15:45.196226+03	paid
765	5	168	3375.00	2026-11-21 10:43:55.306878+03	paid
766	5	95	3375.00	2026-11-30 16:27:33.612559+03	paid
767	5	289	960.00	2026-11-25 08:16:36.752467+03	paid
768	5	153	3375.00	2026-11-29 10:38:44.372962+03	paid
769	5	183	3375.00	2026-11-25 20:55:19.80406+03	paid
770	5	296	960.00	2026-11-24 23:25:50.614101+03	paid
771	5	125	3375.00	2026-11-30 17:21:03.685949+03	paid
772	5	18	3375.00	2026-11-29 04:33:16.691916+03	paid
773	5	26	3375.00	2026-11-23 23:19:18.981988+03	paid
774	5	51	3375.00	2026-11-30 07:03:40.615324+03	paid
775	5	74	3375.00	2026-11-29 05:38:02.468299+03	paid
776	5	148	3375.00	2026-11-26 13:15:01.34861+03	paid
777	5	55	3375.00	2026-11-22 10:26:07.173901+03	paid
778	5	90	3375.00	2026-11-21 20:51:28.711953+03	paid
779	5	71	3375.00	2026-11-27 14:16:41.769281+03	paid
780	5	154	3375.00	2026-11-21 15:36:59.646419+03	paid
781	5	155	3375.00	2026-11-26 19:27:57.304536+03	paid
782	5	164	3375.00	2026-11-29 21:54:50.58517+03	paid
783	5	213	960.00	2026-11-30 02:29:55.126774+03	paid
784	5	159	3375.00	2026-11-27 10:46:19.321361+03	paid
785	5	205	960.00	2026-11-24 21:22:06.41852+03	paid
786	5	78	3375.00	2026-11-22 12:44:51.423748+03	paid
787	5	149	3375.00	2026-11-25 19:46:10.382658+03	paid
788	5	256	960.00	2026-11-22 14:03:17.496704+03	paid
789	5	161	3375.00	2026-11-28 19:05:28.684629+03	paid
790	5	272	960.00	2026-11-23 20:33:06.641879+03	paid
791	5	209	960.00	2026-11-22 22:02:31.71183+03	paid
792	5	174	3375.00	2026-11-27 12:35:54.156678+03	paid
793	5	151	3375.00	2026-11-24 09:29:43.289911+03	paid
794	5	243	960.00	2026-11-27 12:40:56.611345+03	paid
795	5	62	3375.00	2026-11-22 15:58:25.533655+03	paid
796	5	208	960.00	2026-11-22 10:15:53.25072+03	paid
797	5	31	3375.00	2026-11-30 10:26:41.435037+03	paid
798	5	271	960.00	2026-11-23 16:08:12.472521+03	paid
799	5	122	3375.00	2026-11-22 16:25:58.715157+03	paid
800	5	111	3375.00	2026-11-26 05:12:13.9882+03	paid
801	5	222	960.00	2026-11-28 10:05:02.690416+03	paid
802	5	135	3375.00	2026-11-29 04:11:37.080101+03	paid
803	5	137	3375.00	2026-11-27 06:29:19.855949+03	paid
804	5	292	960.00	2026-11-23 03:43:19.366483+03	paid
805	5	6	3375.00	2026-11-24 03:16:52.510101+03	paid
806	5	57	3375.00	2026-11-22 00:20:10.52692+03	paid
807	5	48	3375.00	2026-11-30 03:05:22.813191+03	paid
808	5	66	3375.00	2026-11-21 19:34:53.188614+03	paid
809	5	33	3375.00	2026-11-28 03:18:51.192757+03	paid
810	5	266	960.00	2026-11-24 08:40:28.115591+03	paid
811	5	10	3375.00	2026-11-22 23:31:26.504796+03	paid
812	5	73	3375.00	2026-11-29 18:02:39.903062+03	paid
813	5	258	960.00	2026-11-29 01:03:49.634581+03	paid
814	5	285	960.00	2026-11-28 20:47:00.667064+03	paid
815	5	297	960.00	2026-11-24 03:30:32.145637+03	paid
816	5	7	3375.00	2026-11-24 07:58:11.526535+03	paid
817	5	53	3375.00	2026-11-25 11:40:36.523544+03	paid
818	5	9	3375.00	2026-11-21 18:06:05.679777+03	paid
819	5	248	960.00	2026-11-29 02:40:48.230817+03	paid
820	5	203	960.00	2026-11-25 14:13:21.682478+03	paid
821	5	173	3375.00	2026-11-30 10:12:25.390001+03	paid
822	5	274	960.00	2026-11-28 10:19:54.318347+03	paid
823	5	136	3375.00	2026-11-28 13:56:14.513726+03	paid
824	5	94	3375.00	2026-11-27 12:17:31.613202+03	paid
825	5	261	960.00	2026-11-22 17:24:56.342909+03	paid
826	5	49	3375.00	2026-11-27 03:29:33.22563+03	paid
827	5	236	960.00	2026-11-21 17:41:22.249484+03	paid
828	5	143	3375.00	2026-11-26 05:00:19.668253+03	paid
829	5	72	3375.00	2026-11-29 02:05:36.951457+03	paid
830	5	270	960.00	2026-11-28 05:25:36.430888+03	paid
831	5	220	960.00	2026-11-27 01:06:36.983746+03	paid
832	5	273	960.00	2026-11-27 04:23:53.132234+03	paid
833	5	45	3375.00	2026-11-27 21:02:55.563328+03	paid
834	5	211	960.00	2026-11-24 19:15:18.501721+03	paid
835	5	178	3375.00	2026-11-29 02:15:58.606915+03	paid
836	5	221	960.00	2026-11-28 13:25:39.79378+03	paid
837	5	219	960.00	2026-11-24 18:05:54.241205+03	paid
838	5	44	3375.00	2026-11-24 19:00:19.174702+03	paid
839	5	118	3375.00	2026-11-25 20:01:00.825763+03	paid
840	5	60	3375.00	2026-11-23 05:02:48.777501+03	paid
841	5	233	960.00	2026-11-27 17:43:01.874945+03	paid
842	5	232	960.00	2026-11-27 00:07:07.912561+03	paid
843	5	199	3375.00	2026-11-24 12:28:36.021599+03	paid
844	5	96	3375.00	2026-11-23 18:08:45.352378+03	paid
845	5	54	3375.00	2026-11-26 21:18:58.918203+03	paid
846	5	92	3375.00	2026-11-23 00:57:50.11599+03	paid
847	5	235	960.00	2026-11-28 14:13:27.590327+03	paid
848	5	230	960.00	2026-11-21 00:23:23.673125+03	paid
849	5	156	3375.00	2026-11-23 14:48:01.360376+03	paid
850	5	207	960.00	2026-11-26 02:47:51.953339+03	paid
851	5	202	960.00	2026-11-21 08:16:37.194711+03	paid
852	5	85	3375.00	2026-11-28 13:34:33.267488+03	paid
853	5	61	3375.00	2026-11-24 00:19:25.236888+03	paid
854	5	127	3375.00	2026-11-21 19:40:45.183343+03	paid
855	5	187	3375.00	2026-11-29 21:10:14.502413+03	paid
856	5	43	3375.00	2026-11-26 11:35:56.72683+03	paid
857	5	11	3375.00	2026-11-26 00:49:58.032508+03	paid
858	5	250	960.00	2026-11-22 18:36:24.685207+03	paid
859	5	109	3375.00	2026-11-26 08:18:13.437156+03	paid
860	5	4	3375.00	2026-11-21 03:37:53.295854+03	paid
861	5	5	3375.00	2026-11-27 02:56:00.773939+03	paid
862	5	63	3375.00	2026-11-24 19:34:06.973663+03	paid
863	5	299	960.00	2026-11-23 20:47:37.924661+03	paid
864	5	262	960.00	2026-11-25 02:10:34.674388+03	paid
865	5	189	3375.00	2026-11-28 11:29:50.685969+03	paid
866	5	157	3375.00	2026-11-29 13:29:12.574977+03	paid
867	5	2	3375.00	2026-11-29 02:03:53.299442+03	paid
868	5	190	3375.00	2026-11-28 07:40:39.26005+03	paid
869	5	104	3375.00	2026-11-26 07:02:46.233818+03	paid
870	5	69	3375.00	2026-11-28 09:49:32.773219+03	paid
871	5	101	3375.00	2026-11-24 04:44:49.471106+03	paid
872	5	102	3375.00	2026-11-25 09:20:13.27787+03	paid
873	5	108	3375.00	2026-11-24 21:15:36.671978+03	paid
874	5	146	3375.00	2026-11-20 21:48:22.975413+03	paid
875	5	114	3375.00	2026-11-23 14:48:25.450305+03	paid
876	5	193	3375.00	2026-11-20 23:49:35.158069+03	paid
877	5	186	3375.00	2026-11-26 23:04:43.872967+03	paid
878	5	171	3375.00	2026-11-25 00:53:10.901378+03	paid
879	5	214	960.00	2026-11-22 07:28:19.8303+03	paid
880	5	13	3375.00	2026-11-29 23:16:58.080703+03	paid
881	5	81	3375.00	2026-11-25 11:04:47.708402+03	paid
882	5	241	960.00	2026-11-23 03:22:29.273189+03	paid
883	5	197	3375.00	2026-11-21 03:23:49.399922+03	paid
884	5	56	3375.00	2026-11-25 06:41:16.643693+03	paid
885	5	172	3375.00	2026-11-29 22:04:17.513203+03	paid
886	5	167	3375.00	2026-11-28 08:55:24.914942+03	paid
887	5	300	960.00	2026-11-26 03:44:47.7857+03	paid
888	5	175	3375.00	2026-11-25 16:42:37.272189+03	paid
889	5	21	3375.00	2026-11-24 05:26:38.241554+03	paid
890	5	238	960.00	2026-11-28 03:05:52.51818+03	paid
891	5	162	3375.00	2026-11-30 13:13:17.867243+03	paid
892	5	246	960.00	2026-11-30 21:32:46.088963+03	paid
893	5	15	3375.00	2026-11-24 04:58:28.016739+03	paid
894	5	294	960.00	2026-11-22 09:32:09.41061+03	paid
895	5	28	3375.00	2026-11-21 12:49:36.412446+03	paid
896	5	124	3375.00	2026-11-24 07:10:11.770997+03	paid
897	5	105	3375.00	2026-11-30 13:38:31.096241+03	paid
898	5	249	960.00	2026-11-22 21:47:28.973669+03	paid
899	5	237	960.00	2026-11-30 19:14:42.778217+03	paid
900	5	99	3375.00	2026-11-26 14:38:26.338757+03	paid
901	5	131	3375.00	2026-11-24 09:22:17.424577+03	paid
902	5	117	3375.00	2026-11-30 17:28:35.29309+03	paid
903	5	8	3375.00	2026-11-23 11:58:01.072539+03	paid
904	5	259	960.00	2026-11-28 10:07:26.759166+03	paid
905	5	150	3375.00	2026-11-29 20:32:32.359426+03	paid
906	5	227	960.00	2026-11-24 16:30:19.819991+03	paid
907	5	130	3375.00	2026-11-29 17:31:12.828482+03	paid
908	5	100	3375.00	2026-11-23 17:17:35.94571+03	paid
909	5	206	960.00	2026-11-25 19:08:44.176953+03	paid
910	5	288	960.00	2026-11-21 11:37:43.227561+03	paid
911	5	23	3375.00	2026-11-23 07:20:03.132139+03	paid
912	5	37	3375.00	2026-11-28 13:44:06.340652+03	paid
913	5	97	3375.00	2026-11-26 22:50:46.461363+03	paid
914	5	278	960.00	2026-11-26 03:23:01.556844+03	paid
915	5	166	3375.00	2026-11-22 20:31:40.853825+03	paid
916	5	64	3375.00	2026-11-24 23:04:52.113475+03	paid
917	5	180	3375.00	2026-11-22 01:45:33.211812+03	paid
918	5	188	3375.00	2026-11-30 13:32:39.219266+03	paid
919	5	267	960.00	2026-11-21 22:45:02.422272+03	paid
920	5	24	3375.00	2026-11-22 01:17:39.858942+03	paid
921	5	16	3375.00	2026-11-23 10:27:11.747248+03	paid
922	5	251	960.00	2026-11-23 20:48:17.154456+03	paid
923	5	142	3375.00	2026-11-29 19:52:27.811527+03	paid
924	5	12	3375.00	2026-11-26 13:47:14.179157+03	paid
925	5	247	960.00	2026-11-21 09:02:50.650558+03	paid
926	5	179	3375.00	2026-11-29 04:44:24.792487+03	paid
927	5	191	3375.00	2026-11-23 01:09:12.968274+03	paid
928	5	290	960.00	2026-11-27 16:40:13.956236+03	paid
929	5	129	3375.00	2026-11-26 05:07:15.052876+03	paid
930	5	181	3375.00	2026-11-27 00:00:21.550244+03	paid
931	5	212	960.00	2026-11-27 07:56:11.560841+03	paid
932	5	265	960.00	2026-11-28 19:46:50.826607+03	paid
933	5	113	3375.00	2026-11-21 03:20:14.310247+03	paid
934	5	225	960.00	2026-11-26 11:14:23.418884+03	paid
935	5	41	3375.00	2026-11-23 00:25:30.196048+03	paid
936	5	133	3375.00	2026-11-24 13:27:59.300368+03	paid
937	5	46	3375.00	2026-11-24 16:48:51.551349+03	paid
938	5	40	3375.00	2026-11-28 13:22:22.844057+03	paid
939	5	194	3375.00	2026-11-28 03:58:17.033359+03	paid
940	5	204	960.00	2026-11-22 20:55:58.84798+03	paid
941	5	295	960.00	2026-11-22 19:12:33.481939+03	paid
942	5	182	3375.00	2026-11-21 23:32:07.761347+03	paid
943	5	152	3375.00	2026-11-22 08:27:39.570372+03	paid
944	5	280	960.00	2026-11-28 00:22:24.528265+03	paid
945	5	38	3375.00	2026-11-28 13:51:18.435191+03	paid
946	5	291	960.00	2026-11-21 23:59:11.92853+03	paid
947	5	260	960.00	2026-11-26 06:58:16.581988+03	paid
948	5	231	960.00	2026-11-29 01:23:40.290446+03	paid
949	5	58	3375.00	2026-11-24 04:03:02.831815+03	paid
950	5	25	3375.00	2026-11-27 18:24:07.904978+03	paid
951	5	76	3375.00	2026-11-24 22:49:06.942965+03	paid
952	5	277	960.00	2026-11-27 04:45:36.357875+03	paid
953	5	192	3375.00	2026-11-29 22:17:48.999107+03	paid
954	5	22	3375.00	2026-11-29 11:26:34.467401+03	paid
955	5	176	3375.00	2026-11-27 15:20:24.264747+03	paid
956	5	126	3375.00	2026-11-28 20:12:29.243643+03	paid
957	5	120	3375.00	2026-11-27 00:01:44.401902+03	paid
958	5	234	960.00	2026-11-24 22:15:18.759629+03	paid
959	5	242	960.00	2026-11-25 06:27:55.182822+03	paid
960	5	36	3375.00	2026-11-28 01:16:52.382351+03	paid
961	5	224	960.00	2026-11-21 05:39:32.485379+03	paid
962	5	293	960.00	2026-11-28 19:42:05.327059+03	paid
963	5	82	3375.00	2026-11-28 10:18:51.14753+03	paid
964	5	269	960.00	2026-11-25 05:41:29.080803+03	paid
965	5	281	960.00	2026-11-21 09:50:22.906644+03	paid
966	5	14	3375.00	2026-11-27 15:33:49.306423+03	paid
967	5	32	3375.00	2026-11-22 02:20:21.907036+03	paid
968	5	75	3375.00	2026-11-22 08:41:21.833608+03	paid
969	5	252	960.00	2026-11-27 00:08:59.546676+03	paid
970	5	50	3375.00	2026-11-28 23:39:46.200961+03	paid
971	5	184	3375.00	2026-11-28 15:36:24.670475+03	paid
972	5	276	960.00	2026-11-29 00:28:00.013063+03	paid
973	5	223	960.00	2026-11-27 13:40:37.445893+03	paid
974	5	29	3375.00	2026-11-30 15:34:49.610955+03	paid
975	5	298	960.00	2026-11-28 18:09:13.086161+03	paid
976	5	47	3375.00	2026-11-24 23:53:56.068794+03	paid
977	5	115	3375.00	2026-11-27 10:43:51.023493+03	paid
978	5	93	3375.00	2026-11-22 21:05:03.286738+03	paid
979	5	229	960.00	2026-11-27 18:41:36.267088+03	paid
980	5	67	3375.00	2026-11-29 01:20:18.120084+03	paid
981	5	123	3375.00	2026-11-28 08:25:47.153771+03	paid
982	5	19	3375.00	2026-11-28 19:07:28.22296+03	paid
983	5	286	960.00	2026-11-26 10:44:14.616309+03	paid
984	5	91	3375.00	2026-11-24 07:53:56.962827+03	paid
985	5	170	3375.00	2026-11-28 21:55:22.782342+03	paid
986	5	210	960.00	2026-11-21 22:26:57.415249+03	paid
987	5	177	3375.00	2026-11-23 20:50:00.034245+03	paid
988	5	253	960.00	2026-11-27 13:19:59.151105+03	paid
989	5	254	960.00	2026-11-28 08:26:03.446208+03	paid
990	6	58	3375.00	2026-11-22 23:39:17.85054+03	paid
991	6	141	3375.00	2026-11-27 13:07:32.62911+03	paid
992	6	99	3375.00	2026-11-21 12:42:49.614689+03	paid
993	6	89	3375.00	2026-11-28 22:32:35.957521+03	paid
994	6	159	3375.00	2026-11-24 21:47:54.222057+03	paid
995	6	112	3375.00	2026-11-21 14:27:20.24206+03	paid
996	6	227	960.00	2026-11-24 20:47:28.65061+03	paid
997	6	177	3375.00	2026-11-30 16:02:38.248842+03	paid
998	6	228	960.00	2026-11-25 23:16:45.724393+03	paid
999	6	146	3375.00	2026-11-21 00:32:50.152988+03	paid
1000	6	77	3375.00	2026-11-27 17:39:10.430915+03	paid
1001	6	220	960.00	2026-11-25 21:16:30.519579+03	paid
1002	6	95	3375.00	2026-11-27 20:17:51.028687+03	paid
1003	6	283	960.00	2026-11-29 13:55:30.144986+03	paid
1004	6	131	3375.00	2026-11-21 19:41:21.092201+03	paid
1005	6	190	3375.00	2026-11-23 16:11:54.632182+03	paid
1006	6	85	3375.00	2026-11-30 14:03:01.862581+03	paid
1007	6	26	3375.00	2026-11-26 06:38:40.897291+03	paid
1008	6	31	3375.00	2026-11-26 17:28:07.041364+03	paid
1009	6	164	3375.00	2026-11-22 06:29:34.329277+03	paid
1010	6	293	960.00	2026-11-27 08:41:11.002373+03	paid
1011	6	201	960.00	2026-11-21 08:05:41.534009+03	paid
1012	6	137	3375.00	2026-11-24 15:15:28.077331+03	paid
1013	6	105	3375.00	2026-11-27 16:49:20.183265+03	paid
1014	6	171	3375.00	2026-11-24 16:43:11.438202+03	paid
1015	6	14	3375.00	2026-11-27 06:22:20.817312+03	paid
1016	6	233	960.00	2026-11-21 04:04:44.373874+03	paid
1017	6	91	3375.00	2026-11-21 16:43:19.472613+03	paid
1018	6	199	3375.00	2026-11-21 23:38:32.486983+03	paid
1019	6	145	3375.00	2026-11-24 21:44:03.364091+03	paid
1020	6	279	960.00	2026-11-27 07:58:07.228052+03	paid
1021	6	126	3375.00	2026-11-28 11:49:06.666892+03	paid
1022	6	170	3375.00	2026-11-24 11:02:24.759642+03	paid
1023	6	121	3375.00	2026-11-25 06:52:11.939622+03	paid
1024	6	50	3375.00	2026-11-22 01:11:59.052993+03	paid
1025	6	285	960.00	2026-11-22 21:19:25.744157+03	paid
1026	6	16	3375.00	2026-11-27 06:28:46.65804+03	paid
1027	6	49	3375.00	2026-11-24 18:27:15.301866+03	paid
1028	6	223	960.00	2026-11-30 14:35:40.277316+03	paid
1029	6	35	3375.00	2026-11-25 06:51:36.761128+03	paid
1030	6	254	960.00	2026-11-27 12:15:42.884333+03	paid
1031	6	98	3375.00	2026-11-29 22:01:29.06864+03	paid
1032	6	18	3375.00	2026-11-28 07:19:33.970472+03	paid
1033	6	202	960.00	2026-11-27 09:42:00.232188+03	paid
1034	6	41	3375.00	2026-11-24 09:18:44.482857+03	paid
1035	6	104	3375.00	2026-11-22 18:51:28.982096+03	paid
1036	6	264	960.00	2026-11-25 11:25:15.046857+03	paid
1037	6	250	960.00	2026-11-25 00:37:37.010611+03	paid
1038	6	134	3375.00	2026-11-28 18:16:46.186224+03	paid
1039	6	86	3375.00	2026-11-27 20:15:57.568048+03	paid
1040	6	129	3375.00	2026-11-24 05:29:19.810824+03	paid
1041	6	127	3375.00	2026-11-27 01:55:47.937199+03	paid
1042	6	88	3375.00	2026-11-25 01:15:56.422384+03	paid
1043	6	51	3375.00	2026-11-25 18:47:00.369679+03	paid
1044	6	245	960.00	2026-11-28 22:23:53.676376+03	paid
1045	6	286	960.00	2026-11-26 05:54:03.979395+03	paid
1046	6	222	960.00	2026-11-30 12:15:47.20768+03	paid
1047	6	128	3375.00	2026-11-30 13:39:11.760001+03	paid
1048	6	192	3375.00	2026-11-22 12:57:46.904084+03	paid
1049	6	216	960.00	2026-11-29 00:12:57.428089+03	paid
1050	6	132	3375.00	2026-11-25 14:52:03.069948+03	paid
1051	6	147	3375.00	2026-11-27 12:42:54.956722+03	paid
1052	6	28	3375.00	2026-11-26 16:07:34.848372+03	paid
1053	6	248	960.00	2026-11-27 16:51:02.004094+03	paid
1054	6	149	3375.00	2026-11-27 13:46:27.691188+03	paid
1055	6	270	960.00	2026-11-28 16:55:34.731759+03	paid
1056	6	288	960.00	2026-11-28 06:59:16.824115+03	paid
1057	6	40	3375.00	2026-11-29 01:06:57.303619+03	paid
1058	6	90	3375.00	2026-11-21 05:59:40.613211+03	paid
1059	6	278	960.00	2026-11-25 05:16:17.233282+03	paid
1060	6	47	3375.00	2026-11-25 19:35:18.648342+03	paid
1061	6	96	3375.00	2026-11-21 05:53:56.12038+03	paid
1062	6	156	3375.00	2026-11-24 20:02:25.332178+03	paid
1063	6	214	960.00	2026-11-30 14:33:54.543667+03	paid
1064	6	6	3375.00	2026-11-21 03:17:12.018228+03	paid
1065	6	281	960.00	2026-11-30 00:01:31.535127+03	paid
1066	6	143	3375.00	2026-11-30 04:55:09.646961+03	paid
1067	6	38	3375.00	2026-11-22 15:33:37.265475+03	paid
1068	6	194	3375.00	2026-11-29 11:39:37.0021+03	paid
1069	6	244	960.00	2026-11-29 03:13:22.2443+03	paid
1070	6	13	3375.00	2026-11-30 03:38:38.425906+03	paid
1071	6	30	3375.00	2026-11-30 05:16:12.499057+03	paid
1072	6	246	960.00	2026-11-22 09:33:45.246205+03	paid
1073	6	224	960.00	2026-11-29 14:12:41.1525+03	paid
1074	6	138	3375.00	2026-11-25 12:37:34.841888+03	paid
1075	6	83	3375.00	2026-11-21 01:48:00.554005+03	paid
1076	6	29	3375.00	2026-11-25 12:11:44.045646+03	paid
1077	6	20	3375.00	2026-11-23 04:28:10.504006+03	paid
1078	6	52	3375.00	2026-11-27 00:19:59.653133+03	paid
1079	6	182	3375.00	2026-11-28 11:38:46.586872+03	paid
1080	6	133	3375.00	2026-11-29 17:22:53.06803+03	paid
1081	6	162	3375.00	2026-11-30 18:03:19.898461+03	paid
1082	6	191	3375.00	2026-11-29 14:53:47.212+03	paid
1083	6	60	3375.00	2026-11-24 22:26:21.633061+03	paid
1084	6	81	3375.00	2026-11-30 03:16:28.245327+03	paid
1085	6	140	3375.00	2026-11-29 20:46:28.083549+03	paid
1086	6	46	3375.00	2026-11-25 03:37:35.390528+03	paid
1087	6	42	3375.00	2026-11-22 17:36:10.082852+03	paid
1088	6	175	3375.00	2026-11-30 01:04:48.38179+03	paid
1089	6	181	3375.00	2026-11-23 08:41:05.142267+03	paid
1090	6	232	960.00	2026-11-24 09:29:59.688546+03	paid
1091	6	36	3375.00	2026-11-24 13:13:17.115241+03	paid
1092	6	71	3375.00	2026-11-24 16:39:51.924688+03	paid
1093	6	39	3375.00	2026-11-23 08:27:44.039752+03	paid
1094	6	237	960.00	2026-11-25 22:25:13.108321+03	paid
1095	6	215	960.00	2026-11-22 14:45:53.300904+03	paid
1096	6	269	960.00	2026-11-29 03:43:04.181557+03	paid
1097	6	63	3375.00	2026-11-26 04:47:15.240545+03	paid
1098	6	160	3375.00	2026-11-30 20:03:50.559871+03	paid
1099	6	111	3375.00	2026-11-23 14:38:12.358578+03	paid
1100	6	23	3375.00	2026-11-28 02:39:18.355703+03	paid
1101	6	226	960.00	2026-11-29 11:54:10.872903+03	paid
1102	6	298	960.00	2026-11-22 17:10:23.197255+03	paid
1103	6	210	960.00	2026-11-28 12:56:41.744008+03	paid
1104	6	56	3375.00	2026-11-26 03:28:54.434313+03	paid
1105	6	234	960.00	2026-11-28 01:07:53.994064+03	paid
1106	6	67	3375.00	2026-11-28 02:54:56.153055+03	paid
1107	6	102	3375.00	2026-11-26 23:14:09.672004+03	paid
1108	6	183	3375.00	2026-11-28 03:48:58.717541+03	paid
1109	6	125	3375.00	2026-11-27 13:41:40.86111+03	paid
1110	6	184	3375.00	2026-11-24 14:17:54.659901+03	paid
1111	6	295	960.00	2026-11-25 19:56:20.212158+03	paid
1112	6	7	3375.00	2026-11-25 01:10:35.81627+03	paid
1113	6	296	960.00	2026-11-25 19:27:33.166901+03	paid
1114	6	193	3375.00	2026-11-25 04:58:08.728111+03	paid
1115	6	289	960.00	2026-11-28 20:14:02.26664+03	paid
1116	6	64	3375.00	2026-11-27 23:37:31.610131+03	paid
1117	6	153	3375.00	2026-11-23 03:35:41.910128+03	paid
1118	6	203	960.00	2026-11-23 13:18:09.319848+03	paid
1119	6	217	960.00	2026-11-24 00:47:33.640175+03	paid
1120	6	19	3375.00	2026-11-29 00:36:14.577718+03	paid
1121	6	118	3375.00	2026-11-21 19:33:38.271553+03	paid
1122	6	195	3375.00	2026-11-24 13:16:15.881004+03	paid
1123	6	78	3375.00	2026-11-22 06:51:52.00923+03	paid
1124	6	54	3375.00	2026-11-26 16:37:34.124223+03	paid
1125	6	300	960.00	2026-11-27 04:02:55.831172+03	paid
1126	6	157	3375.00	2026-11-26 17:37:10.308631+03	paid
1127	6	168	3375.00	2026-11-24 19:18:44.559352+03	paid
1128	6	292	960.00	2026-11-22 10:25:19.11299+03	paid
1129	6	235	960.00	2026-11-26 12:36:47.000787+03	paid
1130	6	253	960.00	2026-11-27 20:57:25.298114+03	paid
1131	6	113	3375.00	2026-11-29 02:18:31.606059+03	paid
1132	6	24	3375.00	2026-11-29 10:33:18.318007+03	paid
1133	6	198	3375.00	2026-11-26 05:21:15.075487+03	paid
1134	6	103	3375.00	2026-11-29 00:09:58.304381+03	paid
1135	6	37	3375.00	2026-11-28 08:21:07.375501+03	paid
1136	6	73	3375.00	2026-11-27 22:23:53.554819+03	paid
1137	6	151	3375.00	2026-11-22 23:35:50.867424+03	paid
1138	6	268	960.00	2026-11-26 06:30:54.067944+03	paid
1139	6	256	960.00	2026-11-29 07:31:28.36834+03	paid
1140	6	94	3375.00	2026-11-23 10:00:54.908391+03	paid
1141	6	247	960.00	2026-11-30 14:24:24.986248+03	paid
1142	6	4	3375.00	2026-11-28 22:19:22.20503+03	paid
1143	6	2	3375.00	2026-11-30 19:02:06.624271+03	paid
1144	6	213	960.00	2026-11-29 19:27:56.067238+03	paid
1145	6	15	3375.00	2026-11-25 21:43:13.842225+03	paid
1146	6	178	3375.00	2026-11-21 23:57:12.744289+03	paid
1147	6	225	960.00	2026-11-30 01:30:26.344068+03	paid
1148	6	180	3375.00	2026-11-22 06:22:12.706548+03	paid
1149	6	291	960.00	2026-11-28 04:36:22.77113+03	paid
1150	6	92	3375.00	2026-11-22 12:03:36.757228+03	paid
1151	6	117	3375.00	2026-11-23 09:15:12.059373+03	paid
1152	6	57	3375.00	2026-11-27 00:00:43.17329+03	paid
1153	6	69	3375.00	2026-11-27 08:52:00.97546+03	paid
1154	6	211	960.00	2026-11-25 03:44:59.841245+03	paid
1155	6	262	960.00	2026-11-29 09:06:17.584304+03	paid
1156	6	188	3375.00	2026-11-27 21:56:39.993387+03	paid
1157	6	152	3375.00	2026-11-27 18:28:20.762157+03	paid
1158	6	48	3375.00	2026-11-27 02:44:15.274643+03	paid
1159	6	97	3375.00	2026-11-28 06:42:36.545565+03	paid
1160	6	70	3375.00	2026-11-21 23:34:33.989238+03	paid
1161	6	189	3375.00	2026-11-22 03:32:30.816244+03	paid
1162	6	84	3375.00	2026-11-24 06:11:12.284698+03	paid
1163	6	93	3375.00	2026-11-25 03:06:07.47153+03	paid
1164	6	166	3375.00	2026-11-22 19:22:52.695535+03	paid
1165	6	135	3375.00	2026-11-24 10:16:22.124395+03	paid
1166	6	172	3375.00	2026-11-25 12:26:22.67883+03	paid
1167	6	107	3375.00	2026-11-23 08:18:12.28111+03	paid
1168	6	76	3375.00	2026-11-24 17:12:56.066176+03	paid
1169	6	167	3375.00	2026-11-22 12:54:37.215926+03	paid
1170	6	5	3375.00	2026-11-28 02:53:29.571783+03	paid
1171	6	242	960.00	2026-11-29 23:01:16.163307+03	paid
1172	6	75	3375.00	2026-11-27 20:31:47.768471+03	paid
1173	6	287	960.00	2026-11-28 19:15:15.753667+03	paid
1174	6	34	3375.00	2026-11-23 10:52:12.856038+03	paid
1175	6	276	960.00	2026-11-26 23:49:08.554015+03	paid
1176	6	196	3375.00	2026-11-28 02:15:07.060033+03	paid
1177	6	252	960.00	2026-11-30 12:15:50.367509+03	paid
1178	6	272	960.00	2026-11-28 02:39:50.26793+03	paid
1179	6	115	3375.00	2026-11-29 20:36:11.808537+03	paid
1180	6	110	3375.00	2026-11-25 20:35:14.980186+03	paid
1181	6	27	3375.00	2026-11-21 00:17:34.468103+03	paid
1182	6	231	960.00	2026-11-26 22:08:23.94609+03	paid
1183	6	161	3375.00	2026-11-24 23:51:18.1921+03	paid
1184	6	150	3375.00	2026-11-25 17:14:57.698899+03	paid
1185	6	299	960.00	2026-11-30 00:53:02.97049+03	paid
1186	6	212	960.00	2026-11-27 20:10:28.025721+03	paid
1187	6	114	3375.00	2026-11-30 15:40:02.889259+03	paid
1188	6	165	3375.00	2026-11-24 21:48:28.31743+03	paid
1189	6	257	960.00	2026-11-29 21:28:36.770118+03	paid
1190	6	266	960.00	2026-11-22 18:58:57.028396+03	paid
1191	6	169	3375.00	2026-11-28 19:48:14.565169+03	paid
1192	6	290	960.00	2026-11-27 15:05:50.933415+03	paid
1193	6	271	960.00	2026-11-25 00:55:02.526622+03	paid
1194	6	277	960.00	2026-11-27 02:11:00.10578+03	paid
1195	6	82	3375.00	2026-11-24 19:09:02.731447+03	paid
1196	6	197	3375.00	2026-11-28 09:34:30.414613+03	paid
1197	6	100	3375.00	2026-11-25 21:12:03.923283+03	paid
1198	6	144	3375.00	2026-11-28 01:43:22.878105+03	paid
1199	6	11	3375.00	2026-11-27 02:29:54.621697+03	paid
1200	6	101	3375.00	2026-11-27 01:24:58.249485+03	paid
1201	6	284	960.00	2026-11-23 09:44:32.890077+03	paid
1202	6	130	3375.00	2026-11-24 15:56:52.439413+03	paid
1203	6	258	960.00	2026-11-30 08:07:13.583865+03	paid
1204	6	185	3375.00	2026-11-29 17:09:57.700372+03	paid
1205	6	158	3375.00	2026-11-26 02:08:43.281602+03	paid
1206	6	44	3375.00	2026-11-21 00:05:19.330398+03	paid
1207	6	72	3375.00	2026-11-29 09:35:08.972118+03	paid
1208	6	139	3375.00	2026-11-26 17:06:23.579381+03	paid
1209	6	45	3375.00	2026-11-24 04:34:34.446918+03	paid
1210	6	106	3375.00	2026-11-24 05:35:40.233348+03	paid
1211	6	230	960.00	2026-11-24 06:06:43.15338+03	paid
1212	6	124	3375.00	2026-11-21 22:27:31.594554+03	paid
1213	6	280	960.00	2026-11-22 06:37:47.104386+03	paid
1214	7	256	960.00	2026-11-22 00:22:31.73854+03	paid
1215	7	167	3375.00	2026-11-23 15:44:28.126311+03	paid
1216	7	196	3375.00	2026-11-26 00:08:26.218828+03	paid
1217	7	133	3375.00	2026-11-25 19:03:46.907171+03	paid
1218	7	201	960.00	2026-11-26 10:03:52.791093+03	paid
1219	7	57	3375.00	2026-11-29 04:47:47.545658+03	paid
1220	7	280	960.00	2026-11-27 05:42:27.987376+03	paid
1221	7	175	3375.00	2026-11-28 03:03:52.355938+03	paid
1222	7	141	3375.00	2026-11-25 05:48:30.532855+03	paid
1223	7	70	3375.00	2026-11-22 11:30:23.332415+03	paid
1224	7	54	3375.00	2026-11-25 02:50:14.423001+03	paid
1225	7	189	3375.00	2026-11-27 19:45:39.089943+03	paid
1226	7	237	960.00	2026-11-29 12:14:40.303454+03	paid
1227	7	99	3375.00	2026-11-29 03:16:38.722522+03	paid
1228	7	291	960.00	2026-11-28 08:14:02.688767+03	paid
1229	7	110	3375.00	2026-11-30 14:08:56.5218+03	paid
1230	7	139	3375.00	2026-11-21 17:32:07.669558+03	paid
1231	7	270	960.00	2026-11-21 03:37:11.327337+03	paid
1232	7	241	960.00	2026-11-20 22:55:10.199338+03	paid
1233	7	274	960.00	2026-11-24 22:28:00.08236+03	paid
1234	7	200	3375.00	2026-11-28 03:17:24.894503+03	paid
1235	7	128	3375.00	2026-11-27 02:35:28.399147+03	paid
1236	7	131	3375.00	2026-11-21 13:37:47.957116+03	paid
1237	7	109	3375.00	2026-11-28 00:37:27.149633+03	paid
1238	7	293	960.00	2026-11-23 08:21:40.61779+03	paid
1239	7	176	3375.00	2026-11-25 02:25:55.3559+03	paid
1240	7	55	3375.00	2026-11-20 23:44:26.06325+03	paid
1241	7	60	3375.00	2026-11-29 16:13:04.233307+03	paid
1242	7	87	3375.00	2026-11-23 23:39:59.601126+03	paid
1243	7	12	3375.00	2026-11-25 12:25:10.081016+03	paid
1244	7	71	3375.00	2026-11-27 00:29:13.269535+03	paid
1245	7	66	3375.00	2026-11-29 17:39:04.605699+03	paid
1246	7	239	960.00	2026-11-24 02:30:11.064816+03	paid
1247	7	249	960.00	2026-11-24 23:44:14.809443+03	paid
1248	7	260	960.00	2026-11-25 11:25:11.986359+03	paid
1249	7	193	3375.00	2026-11-28 17:56:29.289728+03	paid
1250	7	179	3375.00	2026-11-24 14:31:50.761982+03	paid
1251	7	41	3375.00	2026-11-27 23:39:39.10102+03	paid
1252	7	10	3375.00	2026-11-29 21:22:37.739277+03	paid
1253	7	39	3375.00	2026-11-21 06:29:50.856524+03	paid
1254	7	21	3375.00	2026-11-24 01:00:32.351144+03	paid
1255	7	263	960.00	2026-11-25 00:03:09.821588+03	paid
1256	7	129	3375.00	2026-11-23 10:04:29.516031+03	paid
1257	7	190	3375.00	2026-11-22 05:50:22.303113+03	paid
1258	7	276	960.00	2026-11-22 07:45:06.628832+03	paid
1259	7	120	3375.00	2026-11-30 05:09:14.242148+03	paid
1260	7	206	960.00	2026-11-27 16:13:16.60066+03	paid
1261	7	216	960.00	2026-11-23 05:47:39.637148+03	paid
1262	7	11	3375.00	2026-11-21 02:40:05.774761+03	paid
1263	7	218	960.00	2026-11-26 11:51:42.829735+03	paid
1264	7	279	960.00	2026-11-30 16:45:50.550914+03	paid
1265	7	74	3375.00	2026-11-28 12:53:20.419119+03	paid
1266	7	20	3375.00	2026-11-28 15:00:22.1589+03	paid
1267	7	78	3375.00	2026-11-27 05:47:25.448027+03	paid
1268	7	13	3375.00	2026-11-21 08:55:12.874037+03	paid
1269	7	245	960.00	2026-11-21 12:17:58.086963+03	paid
1270	7	251	960.00	2026-11-21 05:30:36.951798+03	paid
1271	7	67	3375.00	2026-11-21 10:53:07.622968+03	paid
1272	7	137	3375.00	2026-11-30 17:06:14.101684+03	paid
1273	7	194	3375.00	2026-11-28 13:55:54.952439+03	paid
1274	7	255	960.00	2026-11-29 19:13:06.627971+03	paid
1275	7	58	3375.00	2026-11-30 09:47:25.5647+03	paid
1276	7	269	960.00	2026-11-21 20:08:36.012696+03	paid
1277	7	295	960.00	2026-11-24 20:41:56.269081+03	paid
1278	7	123	3375.00	2026-11-25 11:25:58.017561+03	paid
1279	7	181	3375.00	2026-11-24 05:53:32.42266+03	paid
1280	7	3	3375.00	2026-11-23 12:30:46.435285+03	paid
1281	7	258	960.00	2026-11-25 23:15:16.204268+03	paid
1282	7	168	3375.00	2026-11-29 13:31:13.900324+03	paid
1283	7	204	960.00	2026-11-29 10:36:09.946776+03	paid
1284	7	143	3375.00	2026-11-21 19:11:20.560645+03	paid
1285	7	72	3375.00	2026-11-28 01:54:59.677664+03	paid
1286	7	91	3375.00	2026-11-27 09:17:00.905646+03	paid
1287	7	73	3375.00	2026-11-23 02:12:23.779614+03	paid
1288	7	119	3375.00	2026-11-26 06:30:47.930162+03	paid
1289	7	136	3375.00	2026-11-22 17:58:28.903624+03	paid
1290	7	96	3375.00	2026-11-25 15:14:27.362126+03	paid
1291	7	118	3375.00	2026-11-25 02:07:06.396559+03	paid
1292	7	37	3375.00	2026-11-24 10:51:21.455485+03	paid
1293	7	202	960.00	2026-11-26 09:42:13.433914+03	paid
1294	7	124	3375.00	2026-11-29 16:24:45.73124+03	paid
1295	7	285	960.00	2026-11-24 13:39:38.461938+03	paid
1296	7	222	960.00	2026-11-27 07:14:01.736864+03	paid
1297	7	14	3375.00	2026-11-27 10:48:45.442127+03	paid
1298	7	36	3375.00	2026-11-29 01:06:51.556399+03	paid
1299	7	211	960.00	2026-11-23 12:04:24.59131+03	paid
1300	7	27	3375.00	2026-11-30 10:48:25.593395+03	paid
1301	7	111	3375.00	2026-11-28 11:31:49.538076+03	paid
1302	7	207	960.00	2026-11-30 03:58:31.712331+03	paid
1303	7	85	3375.00	2026-11-30 15:56:08.351614+03	paid
1304	7	149	3375.00	2026-11-27 13:49:44.142805+03	paid
1305	7	62	3375.00	2026-11-26 13:13:10.195168+03	paid
1306	7	108	3375.00	2026-11-27 09:34:43.280605+03	paid
1307	7	186	3375.00	2026-11-27 18:45:28.061879+03	paid
1308	7	158	3375.00	2026-11-29 19:48:27.584356+03	paid
1309	7	117	3375.00	2026-11-24 03:11:05.7874+03	paid
1310	7	98	3375.00	2026-11-22 05:33:29.923988+03	paid
1311	7	156	3375.00	2026-11-23 11:06:05.392612+03	paid
1312	7	5	3375.00	2026-11-27 01:57:41.467289+03	paid
1313	7	45	3375.00	2026-11-27 03:18:10.85917+03	paid
1314	7	282	960.00	2026-11-30 12:32:28.146299+03	paid
1315	7	182	3375.00	2026-11-26 01:59:50.936966+03	paid
1316	7	90	3375.00	2026-11-27 05:30:57.162247+03	paid
1317	7	281	960.00	2026-11-29 05:15:40.722864+03	paid
1318	7	6	3375.00	2026-11-22 11:39:16.203884+03	paid
1319	7	153	3375.00	2026-11-22 03:55:19.405433+03	paid
1320	7	169	3375.00	2026-11-29 17:48:30.662276+03	paid
1321	7	234	960.00	2026-11-28 20:44:37.348275+03	paid
1322	7	26	3375.00	2026-11-24 03:16:32.526098+03	paid
1323	7	19	3375.00	2026-11-26 17:55:29.318625+03	paid
1324	7	15	3375.00	2026-11-22 22:23:58.057101+03	paid
1325	7	273	960.00	2026-11-26 19:19:00.030069+03	paid
1326	7	166	3375.00	2026-11-28 05:59:51.936386+03	paid
1327	7	77	3375.00	2026-11-22 23:52:56.737403+03	paid
1328	7	220	960.00	2026-11-26 19:54:45.692088+03	paid
1329	7	33	3375.00	2026-11-21 06:51:24.052425+03	paid
1330	7	275	960.00	2026-11-22 15:42:59.268663+03	paid
1331	7	164	3375.00	2026-11-21 00:06:07.027354+03	paid
1332	7	150	3375.00	2026-11-20 23:25:12.753652+03	paid
1333	7	59	3375.00	2026-11-28 19:52:23.853674+03	paid
1334	7	100	3375.00	2026-11-21 20:31:31.315163+03	paid
1335	7	152	3375.00	2026-11-25 20:13:56.132786+03	paid
1336	7	184	3375.00	2026-11-28 04:21:38.185329+03	paid
1337	7	174	3375.00	2026-11-30 02:22:37.251215+03	paid
1338	7	212	960.00	2026-11-22 17:12:54.355985+03	paid
1339	7	160	3375.00	2026-11-20 23:04:54.174189+03	paid
1340	7	23	3375.00	2026-11-29 21:07:16.863528+03	paid
1341	7	299	960.00	2026-11-22 21:34:37.361218+03	paid
1342	7	107	3375.00	2026-11-30 08:28:59.801569+03	paid
1343	7	298	960.00	2026-11-27 16:58:05.512071+03	paid
1344	7	288	960.00	2026-11-28 02:32:22.993532+03	paid
1345	7	105	3375.00	2026-11-26 22:15:04.67118+03	paid
1346	7	144	3375.00	2026-11-22 15:40:12.066707+03	paid
1347	7	94	3375.00	2026-11-23 21:50:32.961786+03	paid
1348	7	104	3375.00	2026-11-21 10:16:13.611472+03	paid
1349	7	289	960.00	2026-11-24 04:14:49.737951+03	paid
1350	7	40	3375.00	2026-11-27 10:46:10.086446+03	paid
1351	7	25	3375.00	2026-11-26 06:09:38.666046+03	paid
1352	7	126	3375.00	2026-11-28 08:20:56.719598+03	paid
1353	7	232	960.00	2026-11-30 10:36:32.471727+03	paid
1354	7	97	3375.00	2026-11-24 07:18:38.571105+03	paid
1355	7	177	3375.00	2026-11-28 08:12:03.017063+03	paid
1356	7	233	960.00	2026-11-20 22:24:19.414502+03	paid
1357	7	30	3375.00	2026-11-22 15:54:54.912472+03	paid
1358	7	188	3375.00	2026-11-30 06:35:55.126878+03	paid
1359	7	82	3375.00	2026-11-26 23:40:09.050652+03	paid
1360	7	250	960.00	2026-11-21 12:09:39.408686+03	paid
1361	8	27	3375.00	2026-11-22 02:36:38.276166+03	paid
1362	8	106	3375.00	2026-11-22 15:06:55.504308+03	paid
1363	8	115	3375.00	2026-11-28 09:35:05.503966+03	paid
1364	8	93	3375.00	2026-11-27 01:18:08.468816+03	paid
1365	8	54	3375.00	2026-11-29 22:26:02.007095+03	paid
1366	8	40	3375.00	2026-11-27 23:42:59.894271+03	paid
1367	8	221	960.00	2026-11-21 07:08:05.334148+03	paid
1368	8	186	3375.00	2026-11-21 02:31:57.118283+03	paid
1369	8	87	3375.00	2026-11-30 19:45:40.210983+03	paid
1370	8	56	3375.00	2026-11-21 12:13:06.663632+03	paid
1371	8	210	960.00	2026-11-23 14:00:28.787704+03	paid
1372	8	179	3375.00	2026-11-21 04:03:10.13483+03	paid
1373	8	32	3375.00	2026-11-27 08:45:16.410937+03	paid
1374	8	245	960.00	2026-11-25 02:22:45.395579+03	paid
1375	8	66	3375.00	2026-11-21 11:25:24.512017+03	paid
1376	8	219	960.00	2026-11-27 16:23:24.530891+03	paid
1377	8	82	3375.00	2026-11-23 23:04:01.212238+03	paid
1378	8	288	960.00	2026-11-28 11:28:22.937457+03	paid
1379	8	185	3375.00	2026-11-20 23:49:16.103071+03	paid
1380	8	290	960.00	2026-11-25 06:55:11.150473+03	paid
1381	8	209	960.00	2026-11-24 12:01:13.735178+03	paid
1382	8	77	3375.00	2026-11-26 01:35:24.520158+03	paid
1383	8	113	3375.00	2026-11-30 02:09:06.717544+03	paid
1384	8	203	960.00	2026-11-23 00:14:48.06861+03	paid
1385	8	112	3375.00	2026-11-22 07:19:36.806279+03	paid
1386	8	123	3375.00	2026-11-29 10:50:27.695516+03	paid
1387	8	300	960.00	2026-11-21 06:25:08.145616+03	paid
1388	8	174	3375.00	2026-11-23 18:34:47.152904+03	paid
1389	8	36	3375.00	2026-11-26 14:18:12.444657+03	paid
1390	8	16	3375.00	2026-11-28 16:10:26.034755+03	paid
1391	8	220	960.00	2026-11-26 10:37:32.370611+03	paid
1392	8	50	3375.00	2026-11-21 20:12:59.97453+03	paid
1393	8	38	3375.00	2026-11-26 22:14:21.756503+03	paid
1394	8	169	3375.00	2026-11-29 02:16:26.595771+03	paid
1395	8	265	960.00	2026-11-27 15:42:51.088836+03	paid
1396	8	33	3375.00	2026-11-22 12:43:24.527821+03	paid
1397	8	46	3375.00	2026-11-25 22:25:50.085331+03	paid
1398	8	117	3375.00	2026-11-22 14:02:54.825434+03	paid
1399	8	24	3375.00	2026-11-26 08:52:41.550232+03	paid
1400	8	129	3375.00	2026-11-29 13:41:12.914843+03	paid
1401	8	52	3375.00	2026-11-29 20:38:58.967596+03	paid
1402	8	45	3375.00	2026-11-20 22:45:50.271699+03	paid
1403	8	162	3375.00	2026-11-21 15:56:08.631276+03	paid
1404	8	85	3375.00	2026-11-27 12:18:30.79315+03	paid
1405	8	231	960.00	2026-11-22 20:37:50.784901+03	paid
1406	8	244	960.00	2026-11-21 23:38:58.098421+03	paid
1407	8	149	3375.00	2026-11-21 13:22:36.058006+03	paid
1408	8	114	3375.00	2026-11-29 17:00:38.074923+03	paid
1409	8	262	960.00	2026-11-30 01:42:36.477413+03	paid
1410	8	22	3375.00	2026-11-27 01:24:13.843227+03	paid
1411	8	138	3375.00	2026-11-29 20:09:48.273128+03	paid
1412	8	237	960.00	2026-11-21 11:26:15.08427+03	paid
1413	8	266	960.00	2026-11-24 06:30:18.37828+03	paid
1414	8	7	3375.00	2026-11-22 13:07:11.787456+03	paid
1415	8	8	3375.00	2026-11-28 14:08:18.699637+03	paid
1416	8	218	960.00	2026-11-28 00:26:15.267702+03	paid
1417	8	253	960.00	2026-11-27 17:28:53.384727+03	paid
1418	8	196	3375.00	2026-11-24 23:35:59.040832+03	paid
1419	8	13	3375.00	2026-11-28 06:45:32.686905+03	paid
1420	8	4	3375.00	2026-11-22 01:22:50.217821+03	paid
1421	8	166	3375.00	2026-11-28 14:48:15.701348+03	paid
1422	8	94	3375.00	2026-11-29 17:35:31.753779+03	paid
1423	8	81	3375.00	2026-11-30 09:15:55.951503+03	paid
1424	8	177	3375.00	2026-11-29 02:24:14.486888+03	paid
1425	8	222	960.00	2026-11-23 18:55:08.442539+03	paid
1426	8	226	960.00	2026-11-28 00:51:02.847446+03	paid
1427	8	155	3375.00	2026-11-24 06:26:58.358208+03	paid
1428	8	160	3375.00	2026-11-26 01:21:53.346121+03	paid
1429	8	60	3375.00	2026-11-29 18:21:08.438732+03	paid
1430	8	193	3375.00	2026-11-29 18:48:21.301731+03	paid
1431	8	98	3375.00	2026-11-28 07:47:01.154145+03	paid
1432	8	25	3375.00	2026-11-24 23:22:23.824281+03	paid
1433	8	65	3375.00	2026-11-23 07:30:42.693024+03	paid
1434	8	282	960.00	2026-11-27 15:55:48.30622+03	paid
1435	8	102	3375.00	2026-11-27 01:52:42.577635+03	paid
1436	8	5	3375.00	2026-11-26 14:48:06.88624+03	paid
1437	8	207	960.00	2026-11-25 10:24:20.12087+03	paid
1438	8	53	3375.00	2026-11-28 12:04:13.523481+03	paid
1439	8	152	3375.00	2026-11-21 15:04:21.206671+03	paid
1440	8	10	3375.00	2026-11-22 16:39:44.568103+03	paid
1441	8	191	3375.00	2026-11-28 20:40:00.448006+03	paid
1442	8	225	960.00	2026-11-21 07:24:43.651226+03	paid
1443	8	72	3375.00	2026-11-21 07:12:06.425622+03	paid
1444	8	30	3375.00	2026-11-23 20:43:39.534111+03	paid
1445	8	95	3375.00	2026-11-24 18:02:43.828831+03	paid
1446	8	242	960.00	2026-11-25 05:01:45.968196+03	paid
1447	8	141	3375.00	2026-11-24 20:28:37.845052+03	paid
1448	8	59	3375.00	2026-11-28 14:50:18.528076+03	paid
1449	8	189	3375.00	2026-11-21 12:22:06.539178+03	paid
1450	8	251	960.00	2026-11-29 15:04:46.311274+03	paid
1451	8	264	960.00	2026-11-27 22:07:20.737025+03	paid
1452	8	287	960.00	2026-11-23 23:11:39.305379+03	paid
1453	8	21	3375.00	2026-11-24 12:53:28.280935+03	paid
1454	8	133	3375.00	2026-11-26 20:36:13.333798+03	paid
1455	8	182	3375.00	2026-11-29 07:00:55.155359+03	paid
1456	8	163	3375.00	2026-11-29 15:07:54.497565+03	paid
1457	8	211	960.00	2026-11-24 20:21:11.036305+03	paid
1458	8	92	3375.00	2026-11-21 09:19:55.040763+03	paid
1459	8	47	3375.00	2026-11-22 14:55:15.585324+03	paid
1460	8	1	3375.00	2026-11-30 18:44:13.413197+03	paid
1461	8	199	3375.00	2026-11-26 16:27:09.200797+03	paid
1462	8	70	3375.00	2026-11-25 10:46:20.017436+03	paid
1463	8	252	960.00	2026-11-23 07:55:39.580199+03	paid
1464	8	135	3375.00	2026-11-24 13:04:03.575588+03	paid
1465	8	122	3375.00	2026-11-22 10:34:50.086666+03	paid
1466	8	295	960.00	2026-11-22 17:05:40.530076+03	paid
1467	8	208	960.00	2026-11-23 15:38:22.061354+03	paid
1468	8	105	3375.00	2026-11-21 17:26:28.870211+03	paid
1469	8	49	3375.00	2026-11-23 09:55:37.828824+03	paid
1470	8	103	3375.00	2026-11-23 04:55:57.370885+03	paid
1471	8	234	960.00	2026-11-30 08:17:29.025613+03	paid
1472	8	194	3375.00	2026-11-25 07:51:17.258745+03	paid
1473	8	286	960.00	2026-11-28 05:41:24.906533+03	paid
1474	8	3	3375.00	2026-11-26 01:08:21.795172+03	paid
1475	8	275	960.00	2026-11-26 22:27:27.129941+03	paid
1476	8	96	3375.00	2026-11-24 06:28:26.811736+03	paid
1477	8	90	3375.00	2026-11-22 21:00:42.446343+03	paid
1478	8	243	960.00	2026-11-26 21:02:53.848579+03	paid
1479	8	15	3375.00	2026-11-22 07:14:26.572271+03	paid
1480	8	261	960.00	2026-11-25 11:08:51.741501+03	paid
1481	8	273	960.00	2026-11-27 12:04:54.467087+03	paid
1482	8	255	960.00	2026-11-21 06:59:35.736737+03	paid
1483	8	248	960.00	2026-11-26 10:22:10.802494+03	paid
1484	8	126	3375.00	2026-11-28 13:17:37.612459+03	paid
1485	8	258	960.00	2026-11-22 09:47:56.250303+03	paid
1486	8	285	960.00	2026-11-22 22:57:17.721785+03	paid
1487	8	124	3375.00	2026-11-30 00:40:21.386158+03	paid
1488	8	205	960.00	2026-11-24 04:33:15.957141+03	paid
1489	8	68	3375.00	2026-11-28 10:35:09.889123+03	paid
1490	8	28	3375.00	2026-11-21 19:14:32.883372+03	paid
1491	8	272	960.00	2026-11-27 12:09:20.867761+03	paid
1492	8	187	3375.00	2026-11-21 02:05:42.461683+03	paid
1493	8	9	3375.00	2026-11-23 21:16:41.145453+03	paid
1494	8	156	3375.00	2026-11-27 04:57:18.386669+03	paid
1495	8	86	3375.00	2026-11-25 21:49:20.875135+03	paid
1496	8	190	3375.00	2026-11-26 13:30:19.615253+03	paid
1497	8	42	3375.00	2026-11-25 12:18:00.610223+03	paid
1498	8	84	3375.00	2026-11-21 08:26:24.051737+03	paid
1499	8	184	3375.00	2026-11-25 11:49:54.708558+03	paid
1500	8	214	960.00	2026-11-22 16:54:50.690494+03	paid
1501	8	267	960.00	2026-11-28 16:52:22.414737+03	paid
1502	8	263	960.00	2026-11-24 02:47:30.494453+03	paid
1503	8	26	3375.00	2026-11-22 19:19:12.595782+03	paid
1504	8	61	3375.00	2026-11-28 00:41:12.000447+03	paid
1505	8	192	3375.00	2026-11-30 15:31:07.664539+03	paid
1506	8	147	3375.00	2026-11-23 22:44:35.138828+03	paid
1507	8	270	960.00	2026-11-20 23:45:50.557896+03	paid
1508	8	83	3375.00	2026-11-28 08:20:25.887889+03	paid
1509	8	2	3375.00	2026-11-26 13:12:59.953387+03	paid
1510	9	388	1280.00	2026-11-26 11:27:31.865256+03	paid
1511	9	360	4500.00	2026-11-23 13:16:24.892727+03	paid
1512	9	331	4500.00	2026-11-20 23:07:51.140074+03	paid
1513	9	370	1280.00	2026-11-25 06:21:10.731705+03	paid
1514	9	318	4500.00	2026-11-29 19:07:08.310378+03	paid
1515	9	338	4500.00	2026-11-25 06:13:37.971807+03	paid
1516	9	356	4500.00	2026-11-30 16:03:12.432398+03	paid
1517	9	365	1280.00	2026-11-24 02:18:03.490016+03	paid
1518	9	396	1280.00	2026-11-27 05:15:59.66454+03	paid
1519	9	330	4500.00	2026-11-29 15:46:08.581542+03	paid
1520	9	380	1280.00	2026-11-30 16:37:16.777996+03	paid
1521	9	389	1280.00	2026-11-24 16:19:13.283971+03	paid
1522	9	397	1280.00	2026-11-23 13:59:45.645855+03	paid
1523	9	369	1280.00	2026-11-23 14:00:06.838161+03	paid
1524	9	368	1280.00	2026-11-22 15:07:15.283426+03	paid
1525	9	337	4500.00	2026-11-21 09:26:01.671548+03	paid
1526	9	322	4500.00	2026-11-22 02:31:04.260158+03	paid
1527	9	302	4500.00	2026-11-26 12:40:54.256986+03	paid
1528	9	355	4500.00	2026-11-27 06:16:25.715134+03	paid
1529	9	312	4500.00	2026-11-28 16:37:23.645543+03	paid
1530	9	344	4500.00	2026-11-22 13:24:21.196657+03	paid
1531	9	352	4500.00	2026-11-28 09:37:09.812236+03	paid
1532	9	378	1280.00	2026-11-28 20:04:05.230356+03	paid
1533	9	347	4500.00	2026-11-23 21:47:39.10279+03	paid
1534	9	335	4500.00	2026-11-26 02:25:44.166+03	paid
1535	9	321	4500.00	2026-11-24 11:55:54.087175+03	paid
1536	9	367	1280.00	2026-11-21 19:41:01.478547+03	paid
1537	9	328	4500.00	2026-11-28 16:56:39.212948+03	paid
1538	9	392	1280.00	2026-11-22 08:07:39.459718+03	paid
1539	9	327	4500.00	2026-11-21 10:58:50.557994+03	paid
1540	9	377	1280.00	2026-11-21 18:14:44.866818+03	paid
1541	9	348	4500.00	2026-11-25 23:04:16.86318+03	paid
1542	9	363	1280.00	2026-11-24 14:59:55.113948+03	paid
1543	9	391	1280.00	2026-11-27 23:48:38.877882+03	paid
1544	9	313	4500.00	2026-11-24 12:18:36.301474+03	paid
1545	9	376	1280.00	2026-11-20 23:21:54.070602+03	paid
1546	9	399	1280.00	2026-11-26 21:38:33.494382+03	paid
1547	9	307	4500.00	2026-11-27 03:38:15.53105+03	paid
1548	9	381	1280.00	2026-11-28 02:46:59.423045+03	paid
1549	9	303	4500.00	2026-11-26 22:09:09.107528+03	paid
1550	9	319	4500.00	2026-11-25 01:53:14.625808+03	paid
1551	9	387	1280.00	2026-11-27 18:33:50.350572+03	paid
1552	9	329	4500.00	2026-11-29 01:34:38.792563+03	paid
1553	9	304	4500.00	2026-11-24 11:17:35.89825+03	paid
1554	9	393	1280.00	2026-11-21 16:48:15.820288+03	paid
1555	9	308	4500.00	2026-11-29 13:08:16.894167+03	paid
1556	9	362	1280.00	2026-11-24 14:07:56.92974+03	paid
1557	9	350	4500.00	2026-11-23 16:17:46.054097+03	paid
1558	9	309	4500.00	2026-11-28 16:29:08.483279+03	paid
1559	9	345	4500.00	2026-11-27 21:53:23.880741+03	paid
1560	9	324	4500.00	2026-11-28 10:37:13.233308+03	paid
1561	9	353	4500.00	2026-11-25 16:47:12.308748+03	paid
1562	9	332	4500.00	2026-11-23 16:56:00.862219+03	paid
1563	10	275	1280.00	2026-11-21 09:59:58.225187+03	paid
1564	10	225	1280.00	2026-11-23 06:15:39.610477+03	paid
1565	10	249	1280.00	2026-11-28 03:43:44.632381+03	paid
1566	10	185	4500.00	2026-11-28 13:36:06.500955+03	paid
1567	10	11	4500.00	2026-11-21 14:14:40.707653+03	paid
1568	10	75	4500.00	2026-11-22 05:16:39.550597+03	paid
1569	10	221	1280.00	2026-11-26 01:02:16.869644+03	paid
1570	10	145	4500.00	2026-11-29 09:18:08.9267+03	paid
1571	10	192	4500.00	2026-11-22 21:18:34.93792+03	paid
1572	10	113	4500.00	2026-11-28 17:00:52.089732+03	paid
1573	10	157	4500.00	2026-11-28 11:45:17.517406+03	paid
1574	10	232	1280.00	2026-11-27 22:15:00.827928+03	paid
1575	10	9	4500.00	2026-11-23 09:59:54.137546+03	paid
1576	10	12	4500.00	2026-11-24 07:14:08.578363+03	paid
1577	10	167	4500.00	2026-11-30 07:19:20.853429+03	paid
1578	10	85	4500.00	2026-11-28 03:50:09.688045+03	paid
1579	10	161	4500.00	2026-11-23 08:23:08.80034+03	paid
1580	10	169	4500.00	2026-11-26 08:17:55.301345+03	paid
1581	10	84	4500.00	2026-11-26 07:55:36.883042+03	paid
1582	10	237	1280.00	2026-11-29 14:45:58.474449+03	paid
1583	10	159	4500.00	2026-11-26 17:21:52.641881+03	paid
1584	10	251	1280.00	2026-11-30 18:23:32.671276+03	paid
1585	10	26	4500.00	2026-11-29 20:05:30.374675+03	paid
1586	10	190	4500.00	2026-11-23 00:18:45.01146+03	paid
1587	10	31	4500.00	2026-11-27 12:06:01.014555+03	paid
1588	10	244	1280.00	2026-11-28 14:52:10.410676+03	paid
1589	10	109	4500.00	2026-11-20 23:08:03.920542+03	paid
1590	10	150	4500.00	2026-11-23 22:48:19.503313+03	paid
1591	10	135	4500.00	2026-11-22 10:03:54.983772+03	paid
1592	10	195	4500.00	2026-11-22 07:21:51.729477+03	paid
1593	10	180	4500.00	2026-11-26 03:31:12.912966+03	paid
1594	10	239	1280.00	2026-11-30 17:45:10.251464+03	paid
1595	10	52	4500.00	2026-11-25 10:00:17.9203+03	paid
1596	10	38	4500.00	2026-11-25 20:43:55.00461+03	paid
1597	10	236	1280.00	2026-11-28 04:21:03.133353+03	paid
1598	10	100	4500.00	2026-11-28 20:00:57.82428+03	paid
1599	10	6	4500.00	2026-11-23 16:58:36.047976+03	paid
1600	10	98	4500.00	2026-11-23 06:56:32.04657+03	paid
1601	10	280	1280.00	2026-11-28 05:14:17.720847+03	paid
1602	10	18	4500.00	2026-11-22 22:32:43.538148+03	paid
1603	10	90	4500.00	2026-11-30 03:06:54.597421+03	paid
1604	10	160	4500.00	2026-11-22 01:06:53.67089+03	paid
1605	10	77	4500.00	2026-11-29 03:16:29.267607+03	paid
1606	10	78	4500.00	2026-11-25 02:28:59.217096+03	paid
1607	10	107	4500.00	2026-11-25 22:19:05.519995+03	paid
1608	10	13	4500.00	2026-11-28 23:43:40.670172+03	paid
1609	10	172	4500.00	2026-11-26 07:58:55.964905+03	paid
1610	10	67	4500.00	2026-11-21 22:03:05.067555+03	paid
1611	10	248	1280.00	2026-11-27 21:37:29.903734+03	paid
1612	10	66	4500.00	2026-11-24 02:39:19.21097+03	paid
1613	10	102	4500.00	2026-11-25 18:27:12.663967+03	paid
1614	10	30	4500.00	2026-11-27 19:25:40.205002+03	paid
1615	10	123	4500.00	2026-11-27 16:14:45.810768+03	paid
1616	10	137	4500.00	2026-11-21 01:02:14.865488+03	paid
1617	10	95	4500.00	2026-11-24 06:51:32.500202+03	paid
1618	10	105	4500.00	2026-11-21 01:50:04.905731+03	paid
1619	10	124	4500.00	2026-11-27 13:13:52.043918+03	paid
1620	10	226	1280.00	2026-11-29 02:17:23.850078+03	paid
1621	10	60	4500.00	2026-11-28 23:14:57.689339+03	paid
1622	10	245	1280.00	2026-11-29 03:07:38.47507+03	paid
1623	10	168	4500.00	2026-11-26 12:57:39.086252+03	paid
1624	10	197	4500.00	2026-11-28 10:48:25.658213+03	paid
1625	10	73	4500.00	2026-11-27 21:24:36.056246+03	paid
1626	10	210	1280.00	2026-11-26 10:57:02.926655+03	paid
1627	10	152	4500.00	2026-11-22 05:45:20.373721+03	paid
1628	10	230	1280.00	2026-11-24 18:27:33.933546+03	paid
1629	10	3	4500.00	2026-11-29 01:11:11.625541+03	paid
1630	10	91	4500.00	2026-11-25 23:27:30.326998+03	paid
1631	10	212	1280.00	2026-11-29 21:36:53.43848+03	paid
1632	10	252	1280.00	2026-11-27 23:26:21.867928+03	paid
1633	10	207	1280.00	2026-11-28 05:36:29.298983+03	paid
1634	10	299	1280.00	2026-11-22 10:26:14.874207+03	paid
1635	10	138	4500.00	2026-11-30 05:59:36.667859+03	paid
1636	10	296	1280.00	2026-11-30 04:03:05.475009+03	paid
1637	10	261	1280.00	2026-11-27 12:06:55.736985+03	paid
1638	10	219	1280.00	2026-11-28 06:44:34.585968+03	paid
1639	10	283	1280.00	2026-11-23 13:08:07.738769+03	paid
1640	10	293	1280.00	2026-11-26 15:36:48.692013+03	paid
1641	10	62	4500.00	2026-11-27 18:46:16.806163+03	paid
1642	10	240	1280.00	2026-11-24 01:23:13.165473+03	paid
1643	10	94	4500.00	2026-11-22 12:07:06.8516+03	paid
1644	10	50	4500.00	2026-11-30 19:01:54.233582+03	paid
1645	10	68	4500.00	2026-11-26 18:12:50.7894+03	paid
1646	10	16	4500.00	2026-11-24 23:12:44.989828+03	paid
1647	10	70	4500.00	2026-11-21 14:38:43.623413+03	paid
1648	10	2	4500.00	2026-11-27 12:44:08.967813+03	paid
1649	10	59	4500.00	2026-11-22 10:03:51.097745+03	paid
1650	10	139	4500.00	2026-11-26 21:04:10.325376+03	paid
1651	10	142	4500.00	2026-11-29 10:25:47.898827+03	paid
1652	10	37	4500.00	2026-11-24 10:06:46.635426+03	paid
1653	10	176	4500.00	2026-11-24 19:53:13.042588+03	paid
1654	10	201	1280.00	2026-11-24 22:24:59.796486+03	paid
1655	10	178	4500.00	2026-11-24 14:59:11.011082+03	paid
1656	10	270	1280.00	2026-11-27 06:30:29.484304+03	paid
1657	10	194	4500.00	2026-11-21 08:10:54.836281+03	paid
1658	10	166	4500.00	2026-11-26 23:51:16.534988+03	paid
1659	10	112	4500.00	2026-11-25 11:01:45.724382+03	paid
1660	10	128	4500.00	2026-11-28 02:46:30.519862+03	paid
1661	10	121	4500.00	2026-11-30 06:09:30.156045+03	paid
1662	10	10	4500.00	2026-11-29 19:53:39.236754+03	paid
1663	10	143	4500.00	2026-11-22 03:36:23.84042+03	paid
1664	10	279	1280.00	2026-11-26 17:53:34.497109+03	paid
1665	10	46	4500.00	2026-11-22 15:55:04.082848+03	paid
1666	10	154	4500.00	2026-11-22 05:43:22.456815+03	paid
1667	10	49	4500.00	2026-11-25 03:00:32.880105+03	paid
1668	10	170	4500.00	2026-11-24 01:45:01.947471+03	paid
1669	10	277	1280.00	2026-11-27 08:19:50.211047+03	paid
1670	10	250	1280.00	2026-11-21 22:24:54.305343+03	paid
1671	10	44	4500.00	2026-11-20 22:07:12.612534+03	paid
1672	10	132	4500.00	2026-11-22 12:43:37.911757+03	paid
1673	10	133	4500.00	2026-11-23 00:36:24.561543+03	paid
1674	10	74	4500.00	2026-11-27 16:41:00.675059+03	paid
1675	10	257	1280.00	2026-11-21 01:34:58.604106+03	paid
1676	10	22	4500.00	2026-11-23 15:41:57.325629+03	paid
1677	10	213	1280.00	2026-11-22 10:48:33.751448+03	paid
1678	10	259	1280.00	2026-11-24 01:38:24.990181+03	paid
1679	10	165	4500.00	2026-11-29 11:23:32.159122+03	paid
1680	10	79	4500.00	2026-11-24 16:40:21.072626+03	paid
1681	10	131	4500.00	2026-11-21 03:32:51.72527+03	paid
1682	10	186	4500.00	2026-11-26 04:28:21.727428+03	paid
1683	10	141	4500.00	2026-11-28 21:29:16.481929+03	paid
1684	10	294	1280.00	2026-11-27 03:47:48.039505+03	paid
1685	10	276	1280.00	2026-11-26 11:39:09.598652+03	paid
1686	10	158	4500.00	2026-11-28 17:30:26.347699+03	paid
1687	10	256	1280.00	2026-11-22 23:56:30.216175+03	paid
1688	10	153	4500.00	2026-11-30 07:05:53.269754+03	paid
1689	10	33	4500.00	2026-11-30 16:05:58.37348+03	paid
1690	10	36	4500.00	2026-11-23 16:17:38.254667+03	paid
1691	10	264	1280.00	2026-11-30 12:00:02.986671+03	paid
1692	10	233	1280.00	2026-11-21 04:03:09.948295+03	paid
1693	10	53	4500.00	2026-11-22 11:27:13.401118+03	paid
1694	10	262	1280.00	2026-11-26 18:07:57.785165+03	paid
1695	10	122	4500.00	2026-11-23 01:42:52.537718+03	paid
1696	10	24	4500.00	2026-11-26 21:33:25.965929+03	paid
1697	10	156	4500.00	2026-11-26 15:27:36.197075+03	paid
1698	10	278	1280.00	2026-11-25 21:07:01.780469+03	paid
1699	10	254	1280.00	2026-11-28 19:27:12.152318+03	paid
1700	10	63	4500.00	2026-11-29 05:14:41.081228+03	paid
1701	10	173	4500.00	2026-11-22 07:31:56.198589+03	paid
1702	10	39	4500.00	2026-11-23 08:19:12.176164+03	paid
1703	10	134	4500.00	2026-11-26 01:57:33.953518+03	paid
1704	10	108	4500.00	2026-11-22 09:45:00.24261+03	paid
1705	10	144	4500.00	2026-11-25 16:04:41.4936+03	paid
1706	10	92	4500.00	2026-11-26 04:17:57.618393+03	paid
1707	10	96	4500.00	2026-11-21 18:22:10.132223+03	paid
1708	10	220	1280.00	2026-11-22 15:59:02.630825+03	paid
1709	10	209	1280.00	2026-11-24 00:46:33.869482+03	paid
1710	10	164	4500.00	2026-11-24 16:39:16.428947+03	paid
1711	10	71	4500.00	2026-11-24 05:56:55.828554+03	paid
1712	10	103	4500.00	2026-11-27 19:14:32.173959+03	paid
1713	10	114	4500.00	2026-11-30 08:35:26.54857+03	paid
1714	10	115	4500.00	2026-11-29 09:52:55.260733+03	paid
1715	10	126	4500.00	2026-11-28 19:57:22.138859+03	paid
1716	10	110	4500.00	2026-11-23 10:59:53.708687+03	paid
1717	10	116	4500.00	2026-11-22 20:13:32.272329+03	paid
1718	10	118	4500.00	2026-11-24 20:02:36.066284+03	paid
1719	10	119	4500.00	2026-11-29 02:05:26.201134+03	paid
1720	10	174	4500.00	2026-11-28 12:55:25.240221+03	paid
1721	10	217	1280.00	2026-11-23 22:11:16.445838+03	paid
1722	10	136	4500.00	2026-11-27 02:40:58.321107+03	paid
1723	10	291	1280.00	2026-11-28 04:15:53.866072+03	paid
1724	10	80	4500.00	2026-11-28 15:15:51.835353+03	paid
1725	10	235	1280.00	2026-11-30 02:13:23.239562+03	paid
1726	10	56	4500.00	2026-11-22 05:10:21.26327+03	paid
1727	10	97	4500.00	2026-11-21 18:43:51.91412+03	paid
1728	10	182	4500.00	2026-11-24 19:20:12.859081+03	paid
1729	10	117	4500.00	2026-11-24 14:59:27.097623+03	paid
1730	10	5	4500.00	2026-11-28 11:06:13.269841+03	paid
1731	10	99	4500.00	2026-11-23 03:09:18.700653+03	paid
1732	10	196	4500.00	2026-11-29 02:38:10.784542+03	paid
1733	10	129	4500.00	2026-11-23 10:07:01.932575+03	paid
1734	10	127	4500.00	2026-11-25 08:09:32.858671+03	paid
1735	10	120	4500.00	2026-11-30 14:09:39.696596+03	paid
1736	10	64	4500.00	2026-11-25 06:57:06.910351+03	paid
1737	10	211	1280.00	2026-11-28 12:50:52.50761+03	paid
1738	10	65	4500.00	2026-11-28 21:33:45.03044+03	paid
1739	10	193	4500.00	2026-11-29 14:49:35.656026+03	paid
1740	10	292	1280.00	2026-11-28 22:02:08.053355+03	paid
1741	10	215	1280.00	2026-11-21 04:54:40.75275+03	paid
1742	10	17	4500.00	2026-11-22 03:07:24.947333+03	paid
1743	10	47	4500.00	2026-11-26 18:28:19.831096+03	paid
1744	10	104	4500.00	2026-11-28 00:16:03.310158+03	paid
1745	10	243	1280.00	2026-11-24 02:30:14.855337+03	paid
1746	10	222	1280.00	2026-11-29 15:28:56.824799+03	paid
1747	10	242	1280.00	2026-11-24 05:45:51.307281+03	paid
1748	10	224	1280.00	2026-11-28 03:12:05.999884+03	paid
1749	10	247	1280.00	2026-11-26 02:19:06.376718+03	paid
1750	10	184	4500.00	2026-11-28 01:18:07.259515+03	paid
1751	10	200	4500.00	2026-11-24 16:59:39.28027+03	paid
1752	10	82	4500.00	2026-11-23 09:33:17.097779+03	paid
1753	10	89	4500.00	2026-11-26 18:49:38.120989+03	paid
1754	10	125	4500.00	2026-11-22 10:09:53.994014+03	paid
1755	10	69	4500.00	2026-11-27 21:16:27.36123+03	paid
1756	10	289	1280.00	2026-11-22 00:42:19.364437+03	paid
1757	10	55	4500.00	2026-11-27 04:36:07.291014+03	paid
1758	10	246	1280.00	2026-11-23 00:29:50.008704+03	paid
1759	10	269	1280.00	2026-11-27 13:36:34.868816+03	paid
1760	10	287	1280.00	2026-11-29 21:22:00.65088+03	paid
1761	11	367	1280.00	2026-11-26 04:53:18.54554+03	paid
1762	11	336	4500.00	2026-11-24 12:41:35.385161+03	paid
1763	11	395	1280.00	2026-11-24 19:11:14.097482+03	paid
1764	11	371	1280.00	2026-11-23 21:14:11.015001+03	paid
1765	11	303	4500.00	2026-11-21 21:27:48.987657+03	paid
1766	11	309	4500.00	2026-11-28 09:28:23.492821+03	paid
1767	11	305	4500.00	2026-11-24 16:44:56.661634+03	paid
1768	11	363	1280.00	2026-11-26 11:08:55.294625+03	paid
1769	11	388	1280.00	2026-11-21 04:45:27.18774+03	paid
1770	11	361	1280.00	2026-11-23 17:20:28.610434+03	paid
1771	11	306	4500.00	2026-11-29 21:59:19.794919+03	paid
1772	11	313	4500.00	2026-11-28 09:54:56.601672+03	paid
1773	11	326	4500.00	2026-11-22 04:04:00.476515+03	paid
1774	11	337	4500.00	2026-11-21 03:19:22.051302+03	paid
1775	11	318	4500.00	2026-11-21 08:34:08.368852+03	paid
1776	11	343	4500.00	2026-11-29 17:05:23.102725+03	paid
1777	11	368	1280.00	2026-11-29 21:40:50.804987+03	paid
1778	11	379	1280.00	2026-11-30 11:41:10.804266+03	paid
1779	11	325	4500.00	2026-11-30 02:01:32.297918+03	paid
1780	11	314	4500.00	2026-11-28 16:56:27.088108+03	paid
1781	11	356	4500.00	2026-11-24 04:57:05.702512+03	paid
1782	11	311	4500.00	2026-11-26 17:28:56.103135+03	paid
1783	11	320	4500.00	2026-11-26 16:43:59.208598+03	paid
1784	11	341	4500.00	2026-11-28 07:50:05.612628+03	paid
1785	11	329	4500.00	2026-11-29 09:12:09.665854+03	paid
1786	11	353	4500.00	2026-11-26 11:08:32.517074+03	paid
1787	11	390	1280.00	2026-11-24 20:14:03.440971+03	paid
1788	11	391	1280.00	2026-11-30 21:40:40.017756+03	paid
1789	11	357	4500.00	2026-11-28 12:11:52.820756+03	paid
1790	11	364	1280.00	2026-11-24 04:03:21.910839+03	paid
1791	11	352	4500.00	2026-11-22 11:05:52.090198+03	paid
1792	11	386	1280.00	2026-11-21 21:04:47.239087+03	paid
1793	11	378	1280.00	2026-11-22 00:00:57.460352+03	paid
1794	11	346	4500.00	2026-11-21 20:28:52.262363+03	paid
1795	11	394	1280.00	2026-11-27 01:22:33.307777+03	paid
1796	11	350	4500.00	2026-11-22 09:37:58.24922+03	paid
1797	11	365	1280.00	2026-11-30 01:19:06.70403+03	paid
1798	11	393	1280.00	2026-11-23 17:59:44.769561+03	paid
1799	11	348	4500.00	2026-11-29 01:18:12.274146+03	paid
1800	11	322	4500.00	2026-11-28 19:57:48.826001+03	paid
1801	11	383	1280.00	2026-11-29 10:54:14.017747+03	paid
1802	11	333	4500.00	2026-11-26 04:28:51.982572+03	paid
1803	11	316	4500.00	2026-11-28 23:40:03.248888+03	paid
1804	11	328	4500.00	2026-11-26 15:01:19.663675+03	paid
1805	11	310	4500.00	2026-11-30 04:10:39.448663+03	paid
1806	11	387	1280.00	2026-11-28 18:07:19.43416+03	paid
1807	11	385	1280.00	2026-11-25 21:51:49.102382+03	paid
1808	11	307	4500.00	2026-11-28 19:19:48.175091+03	paid
1809	11	323	4500.00	2026-11-26 17:07:26.163007+03	paid
1810	11	358	4500.00	2026-11-21 20:03:34.153843+03	paid
1811	11	389	1280.00	2026-11-26 01:14:22.1648+03	paid
1812	11	380	1280.00	2026-11-29 09:25:56.148224+03	paid
1813	11	370	1280.00	2026-11-30 05:59:43.617051+03	paid
1814	11	376	1280.00	2026-11-25 23:11:48.649984+03	paid
1815	11	345	4500.00	2026-11-24 10:05:54.917173+03	paid
1816	11	398	1280.00	2026-11-26 17:03:15.345446+03	paid
1817	11	369	1280.00	2026-11-24 22:30:58.055866+03	paid
1818	11	373	1280.00	2026-11-25 06:31:57.770407+03	paid
1819	11	359	4500.00	2026-11-28 04:27:12.215106+03	paid
1820	11	377	1280.00	2026-11-24 01:49:03.448588+03	paid
1821	11	354	4500.00	2026-11-29 14:06:15.517593+03	paid
1822	11	381	1280.00	2026-11-26 15:52:46.798947+03	paid
1823	11	399	1280.00	2026-11-22 02:23:51.795514+03	paid
1824	11	312	4500.00	2026-11-23 06:48:08.729345+03	paid
1825	11	319	4500.00	2026-11-27 16:48:53.436513+03	paid
1826	11	397	1280.00	2026-11-23 21:41:35.827006+03	paid
1827	11	374	1280.00	2026-11-30 04:32:41.968824+03	paid
1828	11	332	4500.00	2026-11-29 00:09:54.090149+03	paid
1829	11	342	4500.00	2026-11-28 22:55:44.444356+03	paid
1830	11	338	4500.00	2026-11-29 21:07:21.007157+03	paid
1831	11	315	4500.00	2026-11-26 09:29:50.635123+03	paid
1832	11	302	4500.00	2026-11-29 06:03:21.181965+03	paid
1833	11	308	4500.00	2026-11-26 10:58:14.922576+03	paid
1834	11	360	4500.00	2026-11-30 04:49:51.335176+03	paid
1835	11	330	4500.00	2026-11-21 20:34:26.358839+03	paid
1836	11	321	4500.00	2026-11-30 04:36:23.521186+03	paid
1837	11	382	1280.00	2026-11-21 14:05:27.781966+03	paid
1838	11	396	1280.00	2026-11-26 22:53:37.227761+03	paid
1839	11	347	4500.00	2026-11-30 00:51:31.291551+03	paid
1840	11	334	4500.00	2026-11-23 07:53:50.263568+03	paid
1841	11	375	1280.00	2026-11-29 01:28:55.385517+03	paid
1842	11	392	1280.00	2026-11-25 13:07:03.111219+03	paid
1843	12	96	4500.00	2026-11-26 17:03:51.891164+03	paid
1844	12	234	1280.00	2026-11-30 12:20:36.747659+03	paid
1845	12	83	4500.00	2026-11-22 17:16:16.836175+03	paid
1846	12	117	4500.00	2026-11-21 21:53:43.738068+03	paid
1847	12	97	4500.00	2026-11-27 23:08:53.548745+03	paid
1848	12	298	1280.00	2026-11-30 04:31:59.391283+03	paid
1849	12	288	1280.00	2026-11-21 18:52:01.335891+03	paid
1850	12	275	1280.00	2026-11-24 19:41:24.319658+03	paid
1851	12	277	1280.00	2026-11-23 07:05:49.122196+03	paid
1852	12	161	4500.00	2026-11-30 01:20:11.647537+03	paid
1853	12	152	4500.00	2026-11-23 15:56:04.920772+03	paid
1854	12	210	1280.00	2026-11-24 20:55:36.900129+03	paid
1855	12	257	1280.00	2026-11-21 02:56:46.992836+03	paid
1856	12	17	4500.00	2026-11-25 00:13:24.767671+03	paid
1857	12	196	4500.00	2026-11-24 07:28:44.562401+03	paid
1858	12	190	4500.00	2026-11-26 16:55:58.421869+03	paid
1859	12	154	4500.00	2026-11-21 06:39:43.293894+03	paid
1860	12	211	1280.00	2026-11-24 09:05:41.938771+03	paid
1861	12	65	4500.00	2026-11-21 13:00:37.566176+03	paid
1862	12	39	4500.00	2026-11-28 15:02:01.020898+03	paid
1863	12	216	1280.00	2026-11-26 14:48:03.546167+03	paid
1864	12	66	4500.00	2026-11-25 01:46:54.96072+03	paid
1865	12	294	1280.00	2026-11-26 03:28:59.047974+03	paid
1866	12	281	1280.00	2026-11-24 12:17:43.840264+03	paid
1867	12	64	4500.00	2026-11-24 23:46:13.734325+03	paid
1868	12	140	4500.00	2026-11-26 20:55:19.96394+03	paid
1869	12	183	4500.00	2026-11-21 20:00:04.20202+03	paid
1870	12	171	4500.00	2026-11-22 21:57:19.764973+03	paid
1871	12	176	4500.00	2026-11-26 03:21:55.205606+03	paid
1872	12	125	4500.00	2026-11-24 20:05:13.567653+03	paid
1873	12	175	4500.00	2026-11-28 23:20:52.826867+03	paid
1874	12	55	4500.00	2026-11-27 20:32:55.089591+03	paid
1875	12	46	4500.00	2026-11-26 05:49:56.197643+03	paid
1876	12	149	4500.00	2026-11-28 09:45:10.568718+03	paid
1877	12	286	1280.00	2026-11-30 15:15:40.051216+03	paid
1878	12	164	4500.00	2026-11-21 18:13:16.622108+03	paid
1879	12	172	4500.00	2026-11-25 11:05:00.675453+03	paid
1880	12	28	4500.00	2026-11-27 17:46:53.298683+03	paid
1881	12	226	1280.00	2026-11-25 08:29:52.042487+03	paid
1882	12	274	1280.00	2026-11-29 07:24:07.723982+03	paid
1883	12	276	1280.00	2026-11-29 22:35:17.917266+03	paid
1884	12	70	4500.00	2026-11-23 09:40:06.289742+03	paid
1885	12	238	1280.00	2026-11-24 07:38:08.466927+03	paid
1886	12	119	4500.00	2026-11-22 20:41:16.751889+03	paid
1887	12	9	4500.00	2026-11-28 15:44:30.537745+03	paid
1888	12	169	4500.00	2026-11-28 23:17:00.740912+03	paid
1889	12	32	4500.00	2026-11-24 02:15:26.008153+03	paid
1890	12	299	1280.00	2026-11-28 03:46:56.500076+03	paid
1891	12	189	4500.00	2026-11-26 22:28:55.468868+03	paid
1892	12	98	4500.00	2026-11-27 00:29:02.406328+03	paid
1893	12	72	4500.00	2026-11-21 01:18:24.847821+03	paid
1894	12	20	4500.00	2026-11-22 04:19:09.363867+03	paid
1895	12	245	1280.00	2026-11-28 04:45:48.521762+03	paid
1896	12	181	4500.00	2026-11-21 15:04:12.605417+03	paid
1897	12	243	1280.00	2026-11-22 14:51:48.394799+03	paid
1898	12	107	4500.00	2026-11-22 14:23:24.286681+03	paid
1899	12	165	4500.00	2026-11-23 08:17:35.345281+03	paid
1900	12	228	1280.00	2026-11-21 22:48:20.346021+03	paid
1901	12	170	4500.00	2026-11-25 08:53:46.115281+03	paid
1902	12	49	4500.00	2026-11-25 13:39:44.663159+03	paid
1903	12	113	4500.00	2026-11-24 10:27:57.041896+03	paid
1904	12	258	1280.00	2026-11-23 23:27:34.909697+03	paid
1905	12	25	4500.00	2026-11-21 10:18:45.30033+03	paid
1906	12	110	4500.00	2026-11-27 19:36:03.122488+03	paid
1907	12	260	1280.00	2026-11-29 13:09:21.11365+03	paid
1908	12	29	4500.00	2026-11-24 14:19:52.579812+03	paid
1909	12	59	4500.00	2026-11-30 18:07:22.02084+03	paid
1910	12	120	4500.00	2026-11-25 17:56:01.331901+03	paid
1911	12	150	4500.00	2026-11-24 05:17:18.583657+03	paid
1912	12	157	4500.00	2026-11-30 07:51:19.342005+03	paid
1913	12	231	1280.00	2026-11-24 22:18:43.596136+03	paid
1914	12	104	4500.00	2026-11-22 07:58:46.154215+03	paid
1915	12	273	1280.00	2026-11-27 17:51:54.649746+03	paid
1916	12	99	4500.00	2026-11-26 14:23:01.980406+03	paid
1917	12	217	1280.00	2026-11-25 20:32:46.236111+03	paid
1918	12	201	1280.00	2026-11-26 04:45:56.13557+03	paid
1919	12	153	4500.00	2026-11-24 02:19:02.72812+03	paid
1920	12	278	1280.00	2026-11-25 13:53:00.713014+03	paid
1921	12	100	4500.00	2026-11-21 03:46:24.598234+03	paid
1922	12	37	4500.00	2026-11-22 12:17:59.262863+03	paid
1923	12	47	4500.00	2026-11-21 11:26:25.907846+03	paid
1924	12	151	4500.00	2026-11-30 20:49:54.02428+03	paid
1925	12	3	4500.00	2026-11-27 11:26:42.329068+03	paid
1926	12	60	4500.00	2026-11-30 21:19:42.133615+03	paid
1927	12	57	4500.00	2026-11-26 02:40:52.959803+03	paid
1928	12	62	4500.00	2026-11-29 16:35:41.966921+03	paid
1929	12	268	1280.00	2026-11-28 13:39:46.459579+03	paid
1930	12	203	1280.00	2026-11-25 18:53:09.062566+03	paid
1931	12	182	4500.00	2026-11-29 08:58:09.762263+03	paid
1932	12	136	4500.00	2026-11-28 01:08:21.310421+03	paid
1933	12	5	4500.00	2026-11-25 14:43:20.261863+03	paid
1934	12	52	4500.00	2026-11-21 13:41:18.089805+03	paid
1935	12	30	4500.00	2026-11-28 18:45:44.177634+03	paid
1936	12	13	4500.00	2026-11-27 15:15:46.391083+03	paid
1937	12	68	4500.00	2026-11-29 01:40:58.633939+03	paid
1938	12	73	4500.00	2026-11-29 10:56:16.157419+03	paid
1939	12	279	1280.00	2026-11-26 08:11:15.53289+03	paid
1940	12	2	4500.00	2026-11-24 15:01:48.945555+03	paid
1941	12	10	4500.00	2026-11-27 22:48:15.180411+03	paid
1942	12	235	1280.00	2026-11-28 22:08:08.135412+03	paid
1943	12	284	1280.00	2026-11-21 05:26:49.310976+03	paid
1944	12	295	1280.00	2026-11-24 05:43:54.551277+03	paid
1945	12	194	4500.00	2026-11-28 01:06:29.394891+03	paid
1946	12	247	1280.00	2026-11-28 00:46:43.442281+03	paid
1947	12	148	4500.00	2026-11-29 08:24:23.11068+03	paid
1948	12	232	1280.00	2026-11-21 18:51:38.044349+03	paid
1949	12	297	1280.00	2026-11-27 12:07:23.444208+03	paid
1950	12	53	4500.00	2026-11-23 05:56:12.598341+03	paid
1951	12	265	1280.00	2026-11-24 13:03:50.282751+03	paid
1952	12	8	4500.00	2026-11-27 17:44:50.261828+03	paid
1953	12	248	1280.00	2026-11-23 20:20:22.968488+03	paid
1954	12	212	1280.00	2026-11-29 15:36:42.806747+03	paid
1955	12	128	4500.00	2026-11-28 03:04:19.914306+03	paid
1956	12	75	4500.00	2026-11-27 06:03:44.999134+03	paid
1957	12	11	4500.00	2026-11-21 14:46:04.632268+03	paid
1958	12	26	4500.00	2026-11-28 19:22:19.87655+03	paid
1959	12	127	4500.00	2026-11-29 17:57:08.721934+03	paid
1960	12	101	4500.00	2026-11-21 19:50:05.480694+03	paid
1961	12	263	1280.00	2026-11-24 10:57:15.694236+03	paid
1962	12	218	1280.00	2026-11-24 02:26:01.038972+03	paid
1963	12	132	4500.00	2026-11-21 04:49:16.430748+03	paid
1964	12	233	1280.00	2026-11-26 04:03:31.06793+03	paid
1965	12	54	4500.00	2026-11-28 05:18:47.939888+03	paid
1966	12	69	4500.00	2026-11-29 14:27:45.961308+03	paid
1967	12	115	4500.00	2026-11-30 18:43:52.845976+03	paid
1968	12	158	4500.00	2026-11-21 15:58:00.243465+03	paid
1969	12	74	4500.00	2026-11-24 17:17:11.065585+03	paid
1970	12	58	4500.00	2026-11-22 01:05:57.59372+03	paid
1971	12	135	4500.00	2026-11-30 02:05:45.649809+03	paid
1972	12	6	4500.00	2026-11-21 08:59:45.451459+03	paid
1973	12	254	1280.00	2026-11-26 05:50:42.001761+03	paid
1974	12	200	4500.00	2026-11-21 07:48:17.422938+03	paid
1975	12	147	4500.00	2026-11-22 21:04:56.177357+03	paid
1976	12	40	4500.00	2026-11-27 07:27:50.997889+03	paid
1977	12	230	1280.00	2026-11-24 05:39:13.945696+03	paid
1978	12	242	1280.00	2026-11-22 16:41:09.459804+03	paid
1979	12	162	4500.00	2026-11-22 00:37:52.508343+03	paid
1980	12	266	1280.00	2026-11-26 15:37:32.003733+03	paid
1981	12	130	4500.00	2026-11-23 00:13:02.942075+03	paid
1982	12	287	1280.00	2026-11-29 03:19:10.394118+03	paid
1983	12	272	1280.00	2026-11-29 06:23:58.73429+03	paid
1984	12	207	1280.00	2026-11-25 14:49:47.421895+03	paid
1985	12	129	4500.00	2026-11-27 13:24:16.261584+03	paid
1986	12	93	4500.00	2026-11-25 21:02:01.837524+03	paid
1987	12	163	4500.00	2026-11-24 03:59:29.600776+03	paid
1988	12	21	4500.00	2026-11-27 04:25:42.863749+03	paid
1989	12	250	1280.00	2026-11-29 03:53:08.379336+03	paid
1990	12	85	4500.00	2026-11-26 13:51:56.946209+03	paid
1991	12	87	4500.00	2026-11-27 02:07:24.240839+03	paid
1992	12	292	1280.00	2026-11-29 10:51:21.18978+03	paid
1993	12	289	1280.00	2026-11-30 03:52:02.662364+03	paid
1994	12	18	4500.00	2026-11-25 19:37:29.606277+03	paid
1995	12	208	1280.00	2026-11-25 12:00:00.342697+03	paid
1996	12	71	4500.00	2026-11-22 07:17:09.994062+03	paid
1997	12	19	4500.00	2026-11-27 08:13:55.04217+03	paid
1998	12	174	4500.00	2026-11-30 03:34:03.817652+03	paid
1999	12	78	4500.00	2026-11-21 23:13:11.075776+03	paid
2000	12	92	4500.00	2026-11-24 08:20:50.338397+03	paid
2001	12	102	4500.00	2026-11-22 04:46:49.307563+03	paid
2002	12	177	4500.00	2026-11-24 14:23:39.38175+03	paid
2003	12	61	4500.00	2026-11-24 01:47:36.840147+03	paid
2004	12	221	1280.00	2026-11-21 10:31:59.2043+03	paid
2005	12	187	4500.00	2026-11-26 10:46:53.682636+03	paid
2006	12	77	4500.00	2026-11-21 20:04:40.630673+03	paid
2007	12	283	1280.00	2026-11-29 17:25:45.186169+03	paid
2008	12	43	4500.00	2026-11-29 21:12:39.434589+03	paid
2009	12	155	4500.00	2026-11-24 06:27:33.12799+03	paid
2010	12	118	4500.00	2026-11-23 05:00:19.555428+03	paid
2011	12	114	4500.00	2026-11-21 17:30:33.159995+03	paid
2012	12	180	4500.00	2026-11-29 19:44:04.804257+03	paid
2013	12	237	1280.00	2026-11-23 09:29:22.577939+03	paid
2014	12	142	4500.00	2026-11-28 21:50:50.689303+03	paid
2015	12	79	4500.00	2026-11-27 04:42:57.356722+03	paid
2016	12	173	4500.00	2026-11-29 19:29:53.47189+03	paid
2017	12	199	4500.00	2026-11-23 19:12:04.293644+03	paid
2018	12	145	4500.00	2026-11-25 02:19:39.790831+03	paid
2019	12	209	1280.00	2026-11-28 10:55:17.456195+03	paid
2020	12	111	4500.00	2026-11-27 03:37:29.079061+03	paid
2021	12	103	4500.00	2026-11-26 23:44:02.546028+03	paid
2022	12	251	1280.00	2026-11-27 20:17:03.292716+03	paid
2023	12	38	4500.00	2026-11-28 03:24:19.621987+03	paid
2024	12	116	4500.00	2026-11-28 10:56:47.808642+03	paid
2025	12	168	4500.00	2026-11-26 19:56:26.872902+03	paid
2026	12	86	4500.00	2026-11-30 01:27:13.119777+03	paid
2027	13	330	4500.00	2026-11-28 21:00:48.873205+03	paid
2028	13	323	4500.00	2026-11-24 08:23:43.383478+03	paid
2029	13	396	1280.00	2026-11-22 01:19:50.240796+03	paid
2030	13	338	4500.00	2026-11-27 18:28:17.508892+03	paid
2031	13	332	4500.00	2026-11-24 02:24:42.627803+03	paid
2032	13	378	1280.00	2026-11-24 23:32:33.728839+03	paid
2033	13	395	1280.00	2026-11-25 18:39:38.804775+03	paid
2034	13	314	4500.00	2026-11-26 14:47:57.089747+03	paid
2035	13	373	1280.00	2026-11-23 14:19:01.691478+03	paid
2036	13	320	4500.00	2026-11-22 04:24:57.599968+03	paid
2037	13	321	4500.00	2026-11-28 15:47:04.255867+03	paid
2038	13	389	1280.00	2026-11-26 19:08:50.406531+03	paid
2039	13	345	4500.00	2026-11-22 05:53:37.085852+03	paid
2040	13	394	1280.00	2026-11-23 05:06:55.612419+03	paid
2041	13	354	4500.00	2026-11-21 10:05:54.302732+03	paid
2042	13	369	1280.00	2026-11-26 12:32:58.000847+03	paid
2043	13	361	1280.00	2026-11-22 06:57:21.79108+03	paid
2044	13	351	4500.00	2026-11-28 07:36:47.53836+03	paid
2045	13	370	1280.00	2026-11-27 16:18:01.147557+03	paid
2046	13	337	4500.00	2026-11-22 02:59:53.376083+03	paid
2047	13	381	1280.00	2026-11-30 05:48:09.200116+03	paid
2048	13	349	4500.00	2026-11-29 08:20:11.403393+03	paid
2049	13	336	4500.00	2026-11-25 17:25:48.378059+03	paid
2050	13	352	4500.00	2026-11-24 04:37:16.05033+03	paid
2051	13	303	4500.00	2026-11-24 20:43:21.941698+03	paid
2052	13	393	1280.00	2026-11-23 19:30:26.778396+03	paid
2053	13	301	4500.00	2026-11-25 08:54:46.738275+03	paid
2054	13	312	4500.00	2026-11-25 07:44:58.696152+03	paid
2055	13	374	1280.00	2026-11-29 00:33:56.331019+03	paid
2056	13	328	4500.00	2026-11-24 11:45:18.07219+03	paid
2057	13	342	4500.00	2026-11-26 16:34:14.710584+03	paid
2058	13	344	4500.00	2026-11-22 07:40:51.714044+03	paid
2059	13	371	1280.00	2026-11-28 20:28:16.854512+03	paid
2060	13	364	1280.00	2026-11-26 10:14:55.250265+03	paid
2061	13	339	4500.00	2026-11-26 20:15:35.109237+03	paid
2062	13	399	1280.00	2026-11-27 13:10:30.793914+03	paid
2063	13	380	1280.00	2026-11-22 22:25:34.620892+03	paid
2064	13	356	4500.00	2026-11-27 19:42:12.10271+03	paid
2065	13	355	4500.00	2026-11-30 20:04:11.38932+03	paid
2066	13	340	4500.00	2026-11-28 00:16:03.739834+03	paid
2067	13	362	1280.00	2026-11-26 17:06:14.770797+03	paid
2068	13	391	1280.00	2026-11-23 13:58:09.286263+03	paid
2069	13	385	1280.00	2026-11-26 05:04:48.601158+03	paid
2070	13	307	4500.00	2026-11-23 04:24:36.176024+03	paid
2071	13	386	1280.00	2026-11-26 15:26:51.136207+03	paid
2072	13	392	1280.00	2026-11-23 21:16:48.369339+03	paid
2073	13	398	1280.00	2026-11-23 05:20:42.666851+03	paid
2074	13	319	4500.00	2026-11-30 08:34:12.967966+03	paid
2075	13	348	4500.00	2026-11-22 08:25:53.081586+03	paid
2076	13	324	4500.00	2026-11-25 18:14:06.869668+03	paid
2077	13	309	4500.00	2026-11-28 18:07:35.765978+03	paid
2078	13	382	1280.00	2026-11-27 00:22:33.774097+03	paid
2079	13	376	1280.00	2026-11-23 21:49:14.513143+03	paid
2080	13	367	1280.00	2026-11-24 04:08:20.530228+03	paid
2081	13	316	4500.00	2026-11-22 13:08:56.353124+03	paid
2082	13	334	4500.00	2026-11-26 23:16:54.090834+03	paid
2083	13	372	1280.00	2026-11-24 04:58:44.548858+03	paid
2084	13	368	1280.00	2026-11-21 20:23:53.334968+03	paid
2085	13	363	1280.00	2026-11-22 05:06:30.748531+03	paid
2086	13	317	4500.00	2026-11-25 04:24:50.696738+03	paid
2087	13	397	1280.00	2026-11-25 14:18:02.855437+03	paid
2088	13	350	4500.00	2026-11-28 21:20:10.831186+03	paid
2089	13	357	4500.00	2026-11-30 08:40:35.194522+03	paid
2090	13	366	1280.00	2026-11-23 05:14:03.764765+03	paid
2091	13	304	4500.00	2026-11-22 11:50:28.004002+03	paid
2092	14	292	1280.00	2026-11-26 23:59:25.140912+03	paid
2093	14	122	4500.00	2026-11-26 17:35:09.872095+03	paid
2094	14	291	1280.00	2026-11-22 09:40:00.28274+03	paid
2095	14	118	4500.00	2026-11-27 13:22:11.242641+03	paid
2096	14	128	4500.00	2026-11-26 06:22:20.559249+03	paid
2097	14	54	4500.00	2026-11-27 17:16:00.807631+03	paid
2098	14	194	4500.00	2026-11-21 00:24:36.914619+03	paid
2099	14	181	4500.00	2026-11-26 00:39:13.772422+03	paid
2100	14	94	4500.00	2026-11-26 23:59:29.577186+03	paid
2101	14	210	1280.00	2026-11-23 06:25:09.324527+03	paid
2102	14	119	4500.00	2026-11-27 18:25:54.324708+03	paid
2103	14	198	4500.00	2026-11-25 09:05:36.559551+03	paid
2104	14	109	4500.00	2026-11-30 19:25:22.950756+03	paid
2105	14	28	4500.00	2026-11-21 13:03:56.501626+03	paid
2106	14	8	4500.00	2026-11-23 05:43:58.877112+03	paid
2107	14	169	4500.00	2026-11-24 08:09:14.440553+03	paid
2108	14	81	4500.00	2026-11-22 16:12:56.633844+03	paid
2109	14	136	4500.00	2026-11-23 02:46:43.732804+03	paid
2110	14	49	4500.00	2026-11-25 05:08:07.18368+03	paid
2111	14	67	4500.00	2026-11-24 16:39:56.27548+03	paid
2112	14	177	4500.00	2026-11-29 09:09:54.085889+03	paid
2113	14	179	4500.00	2026-11-29 21:04:43.511027+03	paid
2114	14	3	4500.00	2026-11-23 14:51:15.234567+03	paid
2115	14	30	4500.00	2026-11-28 00:28:41.16529+03	paid
2116	14	31	4500.00	2026-11-30 13:26:45.742376+03	paid
2117	14	79	4500.00	2026-11-20 23:44:34.112122+03	paid
2118	14	197	4500.00	2026-11-23 06:41:01.731969+03	paid
2119	14	209	1280.00	2026-11-24 18:17:36.190065+03	paid
2120	14	269	1280.00	2026-11-27 06:01:56.246414+03	paid
2121	14	35	4500.00	2026-11-23 09:39:51.033263+03	paid
2122	14	254	1280.00	2026-11-29 14:40:14.571453+03	paid
2123	14	260	1280.00	2026-11-30 07:29:32.461689+03	paid
2124	14	187	4500.00	2026-11-23 18:46:18.235566+03	paid
2125	14	52	4500.00	2026-11-23 08:00:51.294396+03	paid
2126	14	73	4500.00	2026-11-24 18:33:06.631052+03	paid
2127	14	207	1280.00	2026-11-21 00:08:54.373265+03	paid
2128	14	16	4500.00	2026-11-23 10:11:08.206459+03	paid
2129	14	61	4500.00	2026-11-28 12:53:07.911185+03	paid
2130	14	158	4500.00	2026-11-28 15:19:39.488011+03	paid
2131	14	117	4500.00	2026-11-22 09:41:15.60224+03	paid
2132	14	59	4500.00	2026-11-22 13:10:33.747869+03	paid
2133	14	234	1280.00	2026-11-23 10:12:44.43277+03	paid
2134	14	242	1280.00	2026-11-29 22:11:05.282618+03	paid
2135	14	98	4500.00	2026-11-25 14:57:37.538029+03	paid
2136	14	164	4500.00	2026-11-21 15:56:50.686839+03	paid
2137	14	293	1280.00	2026-11-28 19:14:14.621956+03	paid
2138	14	192	4500.00	2026-11-29 19:32:52.526124+03	paid
2139	14	193	4500.00	2026-11-21 10:58:11.585146+03	paid
2140	14	275	1280.00	2026-11-27 07:31:26.421705+03	paid
2141	14	216	1280.00	2026-11-29 02:37:24.424483+03	paid
2142	14	157	4500.00	2026-11-29 19:40:49.09849+03	paid
2143	14	195	4500.00	2026-11-29 04:10:28.359142+03	paid
2144	14	165	4500.00	2026-11-25 12:38:27.741037+03	paid
2145	14	153	4500.00	2026-11-20 23:36:37.743062+03	paid
2146	14	264	1280.00	2026-11-30 05:34:53.537801+03	paid
2147	14	133	4500.00	2026-11-20 22:44:27.20238+03	paid
2148	14	20	4500.00	2026-11-26 08:03:36.732943+03	paid
2149	14	299	1280.00	2026-11-30 11:05:36.546087+03	paid
2150	14	214	1280.00	2026-11-27 04:36:09.535493+03	paid
2151	14	131	4500.00	2026-11-28 20:15:37.065384+03	paid
2152	14	13	4500.00	2026-11-21 10:46:54.555587+03	paid
2153	14	5	4500.00	2026-11-28 15:40:36.995971+03	paid
2154	14	251	1280.00	2026-11-29 00:43:38.245382+03	paid
2155	14	93	4500.00	2026-11-29 09:36:52.25016+03	paid
2156	14	83	4500.00	2026-11-21 23:03:03.695921+03	paid
2157	14	221	1280.00	2026-11-25 22:36:16.982639+03	paid
2158	14	56	4500.00	2026-11-29 17:39:15.060943+03	paid
2159	14	27	4500.00	2026-11-29 05:45:06.849751+03	paid
2160	14	162	4500.00	2026-11-26 08:58:07.121118+03	paid
2161	14	2	4500.00	2026-11-29 16:02:23.480856+03	paid
2162	14	126	4500.00	2026-11-30 11:51:47.940942+03	paid
2163	14	176	4500.00	2026-11-25 11:36:07.143342+03	paid
2164	14	115	4500.00	2026-11-23 03:27:16.56469+03	paid
2165	14	9	4500.00	2026-11-21 22:50:50.997848+03	paid
2166	14	38	4500.00	2026-11-25 03:24:36.19164+03	paid
2167	14	74	4500.00	2026-11-23 04:11:17.04658+03	paid
2168	14	203	1280.00	2026-11-29 12:22:41.35873+03	paid
2169	14	19	4500.00	2026-11-23 11:17:52.212382+03	paid
2170	14	106	4500.00	2026-11-24 16:52:19.879246+03	paid
2171	14	70	4500.00	2026-11-25 03:29:09.555484+03	paid
2172	14	137	4500.00	2026-11-26 08:45:02.455953+03	paid
2173	14	255	1280.00	2026-11-22 15:00:02.194553+03	paid
2174	14	64	4500.00	2026-11-26 00:34:07.594289+03	paid
2175	14	116	4500.00	2026-11-30 20:21:18.532468+03	paid
2176	14	236	1280.00	2026-11-24 19:36:30.358795+03	paid
2177	14	129	4500.00	2026-11-29 05:30:41.502897+03	paid
2178	14	159	4500.00	2026-11-29 01:16:05.94801+03	paid
2179	14	138	4500.00	2026-11-28 19:42:20.592395+03	paid
2180	14	235	1280.00	2026-11-30 05:41:56.095491+03	paid
2181	14	212	1280.00	2026-11-24 10:22:37.55799+03	paid
2182	14	87	4500.00	2026-11-28 09:09:07.483439+03	paid
2183	14	256	1280.00	2026-11-30 16:26:40.962147+03	paid
2184	14	173	4500.00	2026-11-30 02:50:07.185714+03	paid
2185	14	290	1280.00	2026-11-25 11:22:35.834162+03	paid
2186	14	215	1280.00	2026-11-30 04:24:50.345729+03	paid
2187	14	265	1280.00	2026-11-25 11:12:00.31181+03	paid
2188	14	40	4500.00	2026-11-25 01:28:38.681458+03	paid
2189	14	76	4500.00	2026-11-20 22:48:12.314141+03	paid
2190	14	85	4500.00	2026-11-24 17:52:09.735416+03	paid
2191	14	89	4500.00	2026-11-24 13:24:19.209643+03	paid
2192	14	36	4500.00	2026-11-20 22:20:57.730315+03	paid
2193	14	163	4500.00	2026-11-30 15:58:36.028579+03	paid
2194	14	170	4500.00	2026-11-26 09:19:18.50172+03	paid
2195	14	166	4500.00	2026-11-22 09:07:56.893729+03	paid
2196	14	240	1280.00	2026-11-21 00:31:50.939493+03	paid
2197	14	223	1280.00	2026-11-26 12:08:15.311622+03	paid
2198	14	146	4500.00	2026-11-28 11:52:32.781209+03	paid
2199	14	65	4500.00	2026-11-29 08:06:40.755641+03	paid
2200	14	127	4500.00	2026-11-22 16:32:13.672733+03	paid
2201	14	229	1280.00	2026-11-27 10:04:04.77069+03	paid
2202	14	69	4500.00	2026-11-28 10:11:56.66886+03	paid
2203	14	213	1280.00	2026-11-28 17:56:11.03209+03	paid
2204	14	125	4500.00	2026-11-21 09:06:39.154993+03	paid
2205	14	46	4500.00	2026-11-30 12:27:28.770888+03	paid
2206	14	107	4500.00	2026-11-24 11:00:25.663279+03	paid
2207	14	168	4500.00	2026-11-21 22:21:53.66178+03	paid
2208	14	237	1280.00	2026-11-23 05:17:39.391085+03	paid
2209	14	141	4500.00	2026-11-23 03:19:35.555223+03	paid
2210	14	274	1280.00	2026-11-29 04:03:56.829056+03	paid
2211	14	41	4500.00	2026-11-27 11:53:10.862204+03	paid
2212	14	130	4500.00	2026-11-29 12:22:13.37459+03	paid
2213	14	57	4500.00	2026-11-29 13:02:43.908281+03	paid
2214	14	247	1280.00	2026-11-27 01:21:24.883549+03	paid
2215	14	225	1280.00	2026-11-26 21:09:35.781038+03	paid
2216	14	68	4500.00	2026-11-25 06:39:51.724542+03	paid
2217	14	140	4500.00	2026-11-22 19:36:02.340631+03	paid
2218	14	219	1280.00	2026-11-22 18:09:14.484095+03	paid
2219	14	287	1280.00	2026-11-30 06:21:30.221563+03	paid
2220	14	204	1280.00	2026-11-25 07:07:30.763528+03	paid
2221	14	134	4500.00	2026-11-21 00:10:43.824342+03	paid
2222	14	145	4500.00	2026-11-26 10:47:28.976011+03	paid
2223	14	252	1280.00	2026-11-21 10:51:10.994227+03	paid
2224	14	63	4500.00	2026-11-29 22:56:25.48851+03	paid
2225	14	171	4500.00	2026-11-24 02:33:55.411918+03	paid
2226	14	281	1280.00	2026-11-29 12:55:41.353964+03	paid
2227	14	43	4500.00	2026-11-30 19:37:02.815502+03	paid
2228	14	263	1280.00	2026-11-22 02:00:05.142027+03	paid
2229	14	199	4500.00	2026-11-27 03:49:50.157082+03	paid
2230	14	300	1280.00	2026-11-27 17:46:03.89551+03	paid
2231	14	90	4500.00	2026-11-23 19:51:34.751628+03	paid
2232	14	289	1280.00	2026-11-26 16:30:48.691839+03	paid
2233	14	245	1280.00	2026-11-26 02:43:05.481231+03	paid
2234	15	323	4500.00	2026-11-24 06:04:00.572329+03	paid
2235	15	383	1280.00	2026-11-28 11:35:48.505328+03	paid
2236	15	327	4500.00	2026-11-29 06:10:31.934906+03	paid
2237	15	366	1280.00	2026-11-24 10:01:47.046123+03	paid
2238	15	304	4500.00	2026-11-27 22:17:36.135066+03	paid
2239	15	390	1280.00	2026-11-21 11:49:43.548706+03	paid
2240	15	335	4500.00	2026-11-25 20:53:13.96762+03	paid
2241	15	345	4500.00	2026-11-21 08:58:13.49298+03	paid
2242	15	379	1280.00	2026-11-27 21:02:59.641378+03	paid
2243	15	301	4500.00	2026-11-24 23:31:34.658089+03	paid
2244	15	331	4500.00	2026-11-23 07:30:43.901184+03	paid
2245	15	329	4500.00	2026-11-25 10:54:50.484611+03	paid
2246	15	313	4500.00	2026-11-29 10:36:46.88575+03	paid
2247	15	367	1280.00	2026-11-22 21:24:48.576449+03	paid
2248	15	378	1280.00	2026-11-30 03:57:58.278116+03	paid
2249	15	370	1280.00	2026-11-23 04:03:06.317362+03	paid
2250	15	338	4500.00	2026-11-27 12:52:21.877177+03	paid
2251	15	349	4500.00	2026-11-30 12:43:05.21593+03	paid
2252	15	344	4500.00	2026-11-25 10:27:37.576608+03	paid
2253	15	375	1280.00	2026-11-28 13:46:29.169326+03	paid
2254	15	303	4500.00	2026-11-28 10:46:40.716175+03	paid
2255	15	341	4500.00	2026-11-22 23:59:02.546958+03	paid
2256	15	369	1280.00	2026-11-27 02:08:06.665851+03	paid
2257	15	394	1280.00	2026-11-26 14:21:50.447261+03	paid
2258	15	385	1280.00	2026-11-26 21:59:55.61295+03	paid
2259	15	325	4500.00	2026-11-25 09:15:59.464009+03	paid
2260	15	318	4500.00	2026-11-25 09:34:11.467104+03	paid
2261	15	398	1280.00	2026-11-23 02:00:32.241875+03	paid
2262	15	362	1280.00	2026-11-21 03:43:30.160694+03	paid
2263	15	302	4500.00	2026-11-21 17:52:44.580255+03	paid
2264	15	384	1280.00	2026-11-26 12:08:14.27034+03	paid
2265	15	389	1280.00	2026-11-21 20:32:42.100431+03	paid
2266	15	317	4500.00	2026-11-26 08:32:12.071181+03	paid
2267	15	348	4500.00	2026-11-29 14:44:56.270102+03	paid
2268	15	309	4500.00	2026-11-28 23:46:42.103852+03	paid
2269	15	388	1280.00	2026-11-29 11:45:35.135167+03	paid
2270	15	330	4500.00	2026-11-24 05:50:48.379301+03	paid
2271	15	353	4500.00	2026-11-23 11:44:04.036667+03	paid
2272	15	337	4500.00	2026-11-27 01:58:26.355736+03	paid
2273	15	350	4500.00	2026-11-30 18:31:27.919428+03	paid
2274	15	326	4500.00	2026-11-22 18:06:28.027367+03	paid
2275	15	363	1280.00	2026-11-27 01:28:42.902214+03	paid
2276	15	324	4500.00	2026-11-26 00:59:54.125365+03	paid
2277	15	315	4500.00	2026-11-29 07:11:41.393944+03	paid
2278	15	372	1280.00	2026-11-26 02:46:50.725057+03	paid
2279	15	347	4500.00	2026-11-22 05:40:42.386024+03	paid
2280	15	397	1280.00	2026-11-29 15:06:28.257562+03	paid
2281	15	352	4500.00	2026-11-26 21:24:36.735672+03	paid
2282	15	319	4500.00	2026-11-28 04:05:57.341126+03	paid
2283	15	306	4500.00	2026-11-24 21:42:41.1969+03	paid
2284	15	328	4500.00	2026-11-26 06:06:15.304274+03	paid
2285	15	321	4500.00	2026-11-27 14:11:06.551455+03	paid
2286	15	358	4500.00	2026-11-22 18:35:43.216565+03	paid
2287	16	199	4500.00	2026-11-30 02:05:38.342652+03	paid
2288	16	205	1280.00	2026-11-28 16:16:45.84772+03	paid
2289	16	242	1280.00	2026-11-29 05:40:40.193962+03	paid
2290	16	120	4500.00	2026-11-30 18:11:01.967166+03	paid
2291	16	188	4500.00	2026-11-28 15:20:51.597707+03	paid
2292	16	172	4500.00	2026-11-24 03:26:22.388973+03	paid
2293	16	285	1280.00	2026-11-24 05:04:28.972106+03	paid
2294	16	212	1280.00	2026-11-26 18:31:50.603391+03	paid
2295	16	171	4500.00	2026-11-25 14:12:54.285448+03	paid
2296	16	206	1280.00	2026-11-22 08:31:28.262838+03	paid
2297	16	55	4500.00	2026-11-30 04:43:12.498436+03	paid
2298	16	43	4500.00	2026-11-28 14:22:29.283601+03	paid
2299	16	193	4500.00	2026-11-27 00:22:18.133559+03	paid
2300	16	224	1280.00	2026-11-23 22:27:47.221689+03	paid
2301	16	88	4500.00	2026-11-23 07:21:30.748079+03	paid
2302	16	110	4500.00	2026-11-24 01:34:12.854178+03	paid
2303	16	115	4500.00	2026-11-26 19:10:26.088408+03	paid
2304	16	186	4500.00	2026-11-24 16:38:56.688855+03	paid
2305	16	258	1280.00	2026-11-21 08:14:07.233702+03	paid
2306	16	111	4500.00	2026-11-23 19:19:40.022605+03	paid
2307	16	103	4500.00	2026-11-30 08:29:26.496661+03	paid
2308	16	128	4500.00	2026-11-29 12:23:00.223178+03	paid
2309	16	29	4500.00	2026-11-28 17:13:23.698282+03	paid
2310	16	150	4500.00	2026-11-26 19:04:25.424775+03	paid
2311	16	141	4500.00	2026-11-21 16:53:00.944073+03	paid
2312	16	246	1280.00	2026-11-30 05:40:28.536602+03	paid
2313	16	25	4500.00	2026-11-22 15:44:25.002028+03	paid
2314	16	117	4500.00	2026-11-22 09:44:56.592742+03	paid
2315	16	36	4500.00	2026-11-22 15:59:51.293759+03	paid
2316	16	291	1280.00	2026-11-28 20:04:12.982214+03	paid
2317	16	254	1280.00	2026-11-21 18:36:14.348896+03	paid
2318	16	109	4500.00	2026-11-21 12:28:28.107557+03	paid
2319	16	200	4500.00	2026-11-26 10:54:21.009558+03	paid
2320	16	3	4500.00	2026-11-29 04:39:54.379338+03	paid
2321	16	198	4500.00	2026-11-24 06:10:33.671272+03	paid
2322	16	294	1280.00	2026-11-26 02:56:54.178425+03	paid
2323	16	177	4500.00	2026-11-26 17:24:58.956815+03	paid
2324	16	83	4500.00	2026-11-22 03:08:43.08716+03	paid
2325	16	94	4500.00	2026-11-25 08:50:08.315603+03	paid
2326	16	225	1280.00	2026-11-24 03:10:06.949623+03	paid
2327	16	142	4500.00	2026-11-22 15:13:32.048608+03	paid
2328	16	263	1280.00	2026-11-21 16:19:54.346614+03	paid
2329	16	15	4500.00	2026-11-26 10:42:44.492918+03	paid
2330	16	89	4500.00	2026-11-27 10:48:43.963253+03	paid
2331	16	105	4500.00	2026-11-23 08:07:20.229179+03	paid
2332	16	162	4500.00	2026-11-25 07:26:35.27055+03	paid
2333	16	245	1280.00	2026-11-24 20:38:40.997213+03	paid
2334	16	282	1280.00	2026-11-23 23:08:39.697942+03	paid
2335	16	174	4500.00	2026-11-27 14:49:04.498074+03	paid
2336	16	68	4500.00	2026-11-27 12:55:36.7025+03	paid
2337	16	49	4500.00	2026-11-24 19:30:18.801338+03	paid
2338	16	104	4500.00	2026-11-30 02:22:51.777091+03	paid
2339	16	239	1280.00	2026-11-30 17:09:56.122578+03	paid
2340	16	256	1280.00	2026-11-28 16:55:53.185277+03	paid
2341	16	39	4500.00	2026-11-26 08:16:14.124994+03	paid
2342	16	1	4500.00	2026-11-30 01:25:56.90865+03	paid
2343	16	260	1280.00	2026-11-21 13:06:30.644391+03	paid
2344	16	114	4500.00	2026-11-28 19:53:42.956506+03	paid
2345	16	2	4500.00	2026-11-21 18:39:09.198406+03	paid
2346	16	181	4500.00	2026-11-23 04:51:48.858336+03	paid
2347	16	136	4500.00	2026-11-21 22:37:38.852222+03	paid
2348	16	293	1280.00	2026-11-28 07:03:53.215768+03	paid
2349	16	73	4500.00	2026-11-22 20:22:18.045327+03	paid
2350	16	69	4500.00	2026-11-27 10:04:20.740665+03	paid
2351	16	163	4500.00	2026-11-29 03:45:06.884097+03	paid
2352	16	64	4500.00	2026-11-26 21:58:53.557529+03	paid
2353	16	300	1280.00	2026-11-27 19:51:35.019967+03	paid
2354	16	296	1280.00	2026-11-26 02:40:45.62517+03	paid
2355	16	156	4500.00	2026-11-28 18:26:13.23547+03	paid
2356	16	298	1280.00	2026-11-30 16:56:27.613583+03	paid
2357	16	9	4500.00	2026-11-27 15:37:19.50078+03	paid
2358	16	194	4500.00	2026-11-23 12:35:14.148912+03	paid
2359	16	52	4500.00	2026-11-23 08:24:30.032998+03	paid
2360	16	159	4500.00	2026-11-23 13:34:59.628166+03	paid
2361	16	155	4500.00	2026-11-27 12:56:11.812229+03	paid
2362	16	35	4500.00	2026-11-27 07:44:49.193155+03	paid
2363	16	97	4500.00	2026-11-21 19:32:07.763841+03	paid
2364	16	210	1280.00	2026-11-27 09:58:53.847332+03	paid
2365	16	292	1280.00	2026-11-26 01:58:13.731187+03	paid
2366	16	66	4500.00	2026-11-29 02:39:09.232881+03	paid
2367	16	82	4500.00	2026-11-23 09:32:31.117249+03	paid
2368	16	274	1280.00	2026-11-29 16:24:01.785322+03	paid
2369	16	297	1280.00	2026-11-23 23:23:11.883955+03	paid
2370	16	231	1280.00	2026-11-30 09:19:19.095296+03	paid
2371	16	164	4500.00	2026-11-23 01:11:51.096703+03	paid
2372	16	58	4500.00	2026-11-22 04:35:03.979374+03	paid
2373	16	30	4500.00	2026-11-29 18:09:19.2187+03	paid
2374	16	169	4500.00	2026-11-27 01:28:53.040334+03	paid
2375	16	252	1280.00	2026-11-30 05:46:02.599347+03	paid
2376	16	196	4500.00	2026-11-28 19:25:27.52889+03	paid
2377	16	166	4500.00	2026-11-27 04:45:47.957048+03	paid
2378	16	230	1280.00	2026-11-30 11:41:03.688938+03	paid
2379	16	255	1280.00	2026-11-26 06:13:19.889987+03	paid
2380	16	145	4500.00	2026-11-25 02:53:41.568896+03	paid
2381	16	289	1280.00	2026-11-28 21:53:46.292861+03	paid
2382	16	95	4500.00	2026-11-21 00:17:26.717042+03	paid
2383	16	31	4500.00	2026-11-23 23:12:40.030914+03	paid
2384	16	240	1280.00	2026-11-26 12:47:31.328674+03	paid
2385	16	47	4500.00	2026-11-28 07:47:37.583698+03	paid
2386	16	11	4500.00	2026-11-26 04:08:12.794409+03	paid
2387	16	207	1280.00	2026-11-27 19:53:26.231713+03	paid
2388	16	134	4500.00	2026-11-29 08:54:24.351476+03	paid
2389	16	158	4500.00	2026-11-22 00:18:51.838367+03	paid
2390	16	244	1280.00	2026-11-29 12:11:43.900222+03	paid
2391	16	148	4500.00	2026-11-24 08:11:50.648793+03	paid
2392	16	248	1280.00	2026-11-24 15:23:19.770531+03	paid
2393	16	81	4500.00	2026-11-25 06:17:54.341062+03	paid
2394	16	121	4500.00	2026-11-26 08:26:15.339151+03	paid
2395	16	54	4500.00	2026-11-27 10:34:58.090527+03	paid
2396	16	131	4500.00	2026-11-21 22:13:05.383997+03	paid
2397	16	23	4500.00	2026-11-26 18:35:06.797097+03	paid
2398	16	197	4500.00	2026-11-25 00:54:42.059139+03	paid
2399	16	153	4500.00	2026-11-28 17:07:34.548549+03	paid
2400	16	286	1280.00	2026-11-28 00:02:12.110926+03	paid
2401	16	238	1280.00	2026-11-23 05:09:07.869601+03	paid
2402	16	165	4500.00	2026-11-21 08:14:25.032884+03	paid
2403	16	276	1280.00	2026-11-26 01:15:30.153519+03	paid
2404	16	281	1280.00	2026-11-26 02:54:58.955035+03	paid
2405	16	44	4500.00	2026-11-27 00:08:52.696441+03	paid
2406	16	284	1280.00	2026-11-22 22:50:14.912573+03	paid
2407	17	7	2700.00	2026-11-24 07:47:10.919046+03	paid
2408	17	89	2700.00	2026-11-25 10:03:38.184552+03	paid
2409	17	91	2700.00	2026-11-22 13:48:28.306871+03	paid
2410	17	156	2700.00	2026-11-26 18:30:11.620901+03	paid
2411	17	127	2700.00	2026-11-21 00:48:14.348395+03	paid
2412	17	55	2700.00	2026-11-26 13:42:27.036011+03	paid
2413	17	171	2700.00	2026-11-28 02:15:53.165522+03	paid
2414	17	278	768.00	2026-11-22 04:01:47.500012+03	paid
2415	17	39	2700.00	2026-11-22 09:57:58.866627+03	paid
2416	17	292	768.00	2026-11-25 01:46:59.82291+03	paid
2417	17	244	768.00	2026-11-24 21:18:29.632753+03	paid
2418	17	212	768.00	2026-11-22 20:15:01.596149+03	paid
2419	17	226	768.00	2026-11-25 04:19:24.677421+03	paid
2420	17	38	2700.00	2026-11-22 23:52:39.451976+03	paid
2421	17	170	2700.00	2026-11-22 01:24:11.313544+03	paid
2422	17	247	768.00	2026-11-22 19:53:18.014771+03	paid
2423	17	121	2700.00	2026-11-26 19:51:28.161538+03	paid
2424	17	142	2700.00	2026-11-27 22:48:17.711134+03	paid
2425	17	46	2700.00	2026-11-23 04:18:26.98192+03	paid
2426	17	270	768.00	2026-11-30 08:13:20.594544+03	paid
2427	17	267	768.00	2026-11-22 20:03:11.338094+03	paid
2428	17	184	2700.00	2026-11-21 15:54:32.20289+03	paid
2429	17	178	2700.00	2026-11-28 11:04:51.690128+03	paid
2430	17	280	768.00	2026-11-25 17:49:24.251701+03	paid
2431	17	137	2700.00	2026-11-29 07:27:05.471287+03	paid
2432	17	227	768.00	2026-11-23 13:06:48.672935+03	paid
2433	17	130	2700.00	2026-11-30 07:32:54.289841+03	paid
2434	17	295	768.00	2026-11-30 15:38:12.500323+03	paid
2435	17	80	2700.00	2026-11-27 15:53:34.960477+03	paid
2436	17	98	2700.00	2026-11-25 01:13:53.381259+03	paid
2437	17	74	2700.00	2026-11-23 05:54:34.271961+03	paid
2438	17	276	768.00	2026-11-26 06:17:29.874311+03	paid
2439	17	18	2700.00	2026-11-21 10:22:17.780552+03	paid
2440	17	264	768.00	2026-11-24 09:05:44.989064+03	paid
2441	17	72	2700.00	2026-11-29 04:20:27.124161+03	paid
2442	17	237	768.00	2026-11-29 15:24:51.491432+03	paid
2443	17	283	768.00	2026-11-21 12:05:19.801489+03	paid
2444	17	214	768.00	2026-11-23 23:52:48.487262+03	paid
2445	17	23	2700.00	2026-11-23 21:42:48.9772+03	paid
2446	17	48	2700.00	2026-11-27 04:26:36.857951+03	paid
2447	17	107	2700.00	2026-11-23 05:53:00.394162+03	paid
2448	17	116	2700.00	2026-11-29 13:01:15.322063+03	paid
2449	17	179	2700.00	2026-11-25 22:32:26.835593+03	paid
2450	17	219	768.00	2026-11-29 11:12:46.659689+03	paid
2451	17	63	2700.00	2026-11-30 03:46:26.058368+03	paid
2452	17	205	768.00	2026-11-25 20:11:29.070903+03	paid
2453	17	76	2700.00	2026-11-26 16:26:09.988547+03	paid
2454	17	52	2700.00	2026-11-23 22:55:19.79668+03	paid
2455	17	225	768.00	2026-11-26 17:57:19.33619+03	paid
2456	17	269	768.00	2026-11-23 12:09:23.804827+03	paid
2457	17	163	2700.00	2026-11-28 08:55:26.400534+03	paid
2458	17	231	768.00	2026-11-21 20:27:05.488377+03	paid
2459	17	185	2700.00	2026-11-21 21:16:34.399564+03	paid
2460	17	67	2700.00	2026-11-27 14:36:26.094148+03	paid
2461	17	3	2700.00	2026-11-24 17:24:42.088291+03	paid
2462	17	136	2700.00	2026-11-28 21:25:42.662961+03	paid
2463	17	62	2700.00	2026-11-22 09:43:00.706612+03	paid
2464	17	241	768.00	2026-11-23 14:33:53.408086+03	paid
2465	17	169	2700.00	2026-11-29 21:02:15.136979+03	paid
2466	17	77	2700.00	2026-11-28 16:01:34.278677+03	paid
2467	17	2	2700.00	2026-11-30 14:29:45.199431+03	paid
2468	17	33	2700.00	2026-11-28 01:32:57.994392+03	paid
2469	17	139	2700.00	2026-11-30 17:09:01.256514+03	paid
2470	17	42	2700.00	2026-11-24 01:30:09.702884+03	paid
2471	17	191	2700.00	2026-11-25 12:54:18.576186+03	paid
2472	17	81	2700.00	2026-11-28 20:01:09.015522+03	paid
2473	17	19	2700.00	2026-11-21 11:56:01.273669+03	paid
2474	17	5	2700.00	2026-11-22 15:54:48.100796+03	paid
2475	17	177	2700.00	2026-11-22 05:04:55.299282+03	paid
2476	17	210	768.00	2026-11-29 11:09:54.254731+03	paid
2477	17	266	768.00	2026-11-25 15:12:11.822404+03	paid
2478	17	204	768.00	2026-11-24 22:18:24.001356+03	paid
2479	17	125	2700.00	2026-11-23 00:46:49.54492+03	paid
2480	17	176	2700.00	2026-11-29 07:56:54.649692+03	paid
2481	17	47	2700.00	2026-11-30 01:24:40.54772+03	paid
2482	17	108	2700.00	2026-11-25 04:50:09.028914+03	paid
2483	17	298	768.00	2026-11-29 22:34:15.975396+03	paid
2484	17	73	2700.00	2026-11-28 10:03:56.096792+03	paid
2485	17	66	2700.00	2026-11-23 08:12:03.717689+03	paid
2486	17	115	2700.00	2026-11-30 14:37:36.1134+03	paid
2487	17	70	2700.00	2026-11-26 10:52:04.436364+03	paid
2488	17	97	2700.00	2026-11-22 18:21:18.941042+03	paid
2489	17	68	2700.00	2026-11-27 07:58:03.895915+03	paid
2490	17	262	768.00	2026-11-29 21:13:11.878995+03	paid
2491	17	79	2700.00	2026-11-29 03:15:19.003339+03	paid
2492	17	182	2700.00	2026-11-30 04:04:02.124077+03	paid
2493	17	250	768.00	2026-11-28 08:33:26.034241+03	paid
2494	17	87	2700.00	2026-11-26 19:52:42.683766+03	paid
2495	17	56	2700.00	2026-11-29 21:59:07.068606+03	paid
2496	17	274	768.00	2026-11-29 00:25:44.681286+03	paid
2497	17	138	2700.00	2026-11-30 03:27:54.773371+03	paid
2498	17	152	2700.00	2026-11-25 01:20:01.920961+03	paid
2499	17	207	768.00	2026-11-24 06:47:37.954243+03	paid
2500	17	293	768.00	2026-11-24 18:43:58.312521+03	paid
2501	17	201	768.00	2026-11-27 18:25:48.256309+03	paid
2502	17	265	768.00	2026-11-23 15:38:24.480113+03	paid
2503	17	175	2700.00	2026-11-26 23:53:57.721334+03	paid
2504	17	271	768.00	2026-11-24 12:21:40.328273+03	paid
2505	17	26	2700.00	2026-11-22 10:48:25.667291+03	paid
2506	17	22	2700.00	2026-11-25 16:01:51.384717+03	paid
2507	17	208	768.00	2026-11-27 07:17:30.305105+03	paid
2508	17	51	2700.00	2026-11-23 23:56:56.660306+03	paid
2509	17	25	2700.00	2026-11-26 21:28:43.413362+03	paid
2510	17	150	2700.00	2026-11-30 01:13:59.362768+03	paid
2511	17	245	768.00	2026-11-22 16:17:11.68801+03	paid
2512	17	43	2700.00	2026-11-29 05:29:26.855562+03	paid
2513	17	196	2700.00	2026-11-25 00:17:21.318499+03	paid
2514	17	153	2700.00	2026-11-30 15:16:57.657917+03	paid
2515	17	216	768.00	2026-11-22 22:53:33.005576+03	paid
2516	17	69	2700.00	2026-11-25 06:14:52.919199+03	paid
2517	17	54	2700.00	2026-11-27 22:54:43.442525+03	paid
2518	17	24	2700.00	2026-11-23 15:31:46.060353+03	paid
2519	17	268	768.00	2026-11-30 10:03:55.281782+03	paid
2520	17	36	2700.00	2026-11-25 00:14:26.5448+03	paid
2521	17	202	768.00	2026-11-29 12:32:16.8205+03	paid
2522	17	296	768.00	2026-11-25 11:33:36.608919+03	paid
2523	17	289	768.00	2026-11-28 01:58:09.506386+03	paid
2524	17	157	2700.00	2026-11-25 05:49:58.962498+03	paid
2525	17	102	2700.00	2026-11-23 08:14:59.767623+03	paid
2526	17	12	2700.00	2026-11-21 06:45:49.911049+03	paid
2527	17	242	768.00	2026-11-30 03:56:49.908125+03	paid
2528	17	189	2700.00	2026-11-26 15:52:43.598097+03	paid
2529	17	101	2700.00	2026-11-26 11:35:19.602491+03	paid
2530	17	32	2700.00	2026-11-23 01:31:20.041746+03	paid
2531	17	119	2700.00	2026-11-24 18:39:17.60599+03	paid
2532	17	173	2700.00	2026-11-27 10:50:20.213223+03	paid
2533	17	167	2700.00	2026-11-30 03:35:14.093846+03	paid
2534	17	145	2700.00	2026-11-25 03:55:09.324912+03	paid
2535	17	281	768.00	2026-11-24 19:23:57.462786+03	paid
2536	17	95	2700.00	2026-11-29 11:42:59.318242+03	paid
2537	17	186	2700.00	2026-11-25 03:03:06.306396+03	paid
2538	17	133	2700.00	2026-11-30 07:04:59.933926+03	paid
2539	17	190	2700.00	2026-11-26 14:46:51.852956+03	paid
2540	17	193	2700.00	2026-11-26 07:37:32.613949+03	paid
2541	17	195	2700.00	2026-11-25 01:43:42.429053+03	paid
2542	17	71	2700.00	2026-11-24 20:45:12.150725+03	paid
2543	17	221	768.00	2026-11-27 07:39:10.491876+03	paid
2544	17	291	768.00	2026-11-29 18:28:39.237731+03	paid
2545	17	194	2700.00	2026-11-28 15:13:37.894327+03	paid
2546	17	287	768.00	2026-11-24 03:34:55.278601+03	paid
2547	17	37	2700.00	2026-11-23 08:31:13.241151+03	paid
2548	17	256	768.00	2026-11-26 22:55:01.034306+03	paid
2549	17	85	2700.00	2026-11-28 13:40:33.860299+03	paid
2550	17	188	2700.00	2026-11-25 11:34:24.138766+03	paid
2551	17	27	2700.00	2026-11-27 02:01:16.068276+03	paid
2552	17	249	768.00	2026-11-21 12:43:48.452518+03	paid
2553	17	255	768.00	2026-11-26 23:38:29.476142+03	paid
2554	17	288	768.00	2026-11-21 14:13:19.579637+03	paid
2555	17	260	768.00	2026-11-29 20:37:15.051439+03	paid
2556	17	144	2700.00	2026-11-30 04:32:14.882335+03	paid
2557	17	211	768.00	2026-11-20 23:07:19.778742+03	paid
2558	17	50	2700.00	2026-11-24 11:54:17.399909+03	paid
2559	17	59	2700.00	2026-11-24 16:13:28.820942+03	paid
2560	17	86	2700.00	2026-11-21 09:02:11.455505+03	paid
2561	17	229	768.00	2026-11-30 10:59:16.289591+03	paid
2562	17	64	2700.00	2026-11-28 05:03:37.642676+03	paid
2563	17	159	2700.00	2026-11-25 19:18:06.54091+03	paid
2564	17	220	768.00	2026-11-22 10:38:00.770368+03	paid
2565	17	84	2700.00	2026-11-30 11:00:58.374801+03	paid
2566	17	235	768.00	2026-11-22 03:54:32.648933+03	paid
2567	17	75	2700.00	2026-11-22 19:17:36.96715+03	paid
2568	17	261	768.00	2026-11-30 10:46:26.718729+03	paid
2569	17	40	2700.00	2026-11-29 08:33:41.656097+03	paid
2570	17	106	2700.00	2026-11-25 09:34:06.659423+03	paid
2571	17	151	2700.00	2026-11-29 17:49:41.284115+03	paid
2572	17	236	768.00	2026-11-23 20:47:21.357447+03	paid
2573	17	148	2700.00	2026-11-23 00:19:07.769487+03	paid
2574	17	134	2700.00	2026-11-26 19:20:35.671636+03	paid
2575	17	275	768.00	2026-11-23 14:14:00.772761+03	paid
2576	17	284	768.00	2026-11-29 00:51:51.134969+03	paid
2577	17	155	2700.00	2026-11-22 01:38:53.074369+03	paid
2578	17	21	2700.00	2026-11-28 13:01:08.698483+03	paid
2579	17	83	2700.00	2026-11-28 16:29:00.50454+03	paid
2580	17	183	2700.00	2026-11-26 16:38:05.017344+03	paid
2581	17	198	2700.00	2026-11-25 01:53:40.258238+03	paid
2582	17	122	2700.00	2026-11-24 11:50:13.693298+03	paid
2583	17	57	2700.00	2026-11-24 20:52:23.104969+03	paid
2584	17	13	2700.00	2026-11-24 06:35:47.195962+03	paid
2585	17	252	768.00	2026-11-28 20:26:50.493235+03	paid
2586	17	243	768.00	2026-11-21 17:00:36.11409+03	paid
2587	17	149	2700.00	2026-11-29 12:11:39.12254+03	paid
2588	17	224	768.00	2026-11-22 22:50:58.057258+03	paid
2589	17	158	2700.00	2026-11-21 06:28:52.220705+03	paid
2590	17	263	768.00	2026-11-27 16:12:45.245775+03	paid
2591	17	60	2700.00	2026-11-29 00:47:36.944001+03	paid
2592	17	92	2700.00	2026-11-21 21:27:20.069129+03	paid
2593	17	246	768.00	2026-11-29 12:45:09.341579+03	paid
2594	17	166	2700.00	2026-11-30 15:06:34.721949+03	paid
2595	17	126	2700.00	2026-11-24 13:27:44.618753+03	paid
2596	17	146	2700.00	2026-11-22 14:18:00.660051+03	paid
2597	17	14	2700.00	2026-11-21 04:57:13.192949+03	paid
2598	17	253	768.00	2026-11-28 19:22:02.802396+03	paid
2599	17	141	2700.00	2026-11-27 05:12:43.625088+03	paid
2600	17	285	768.00	2026-11-24 15:33:28.303824+03	paid
2601	17	113	2700.00	2026-11-29 05:17:11.843822+03	paid
2602	17	279	768.00	2026-11-28 01:34:27.791238+03	paid
2603	17	233	768.00	2026-11-26 14:32:11.027989+03	paid
2604	17	11	2700.00	2026-11-25 16:31:39.358085+03	paid
2605	17	258	768.00	2026-11-21 15:45:43.505709+03	paid
2606	17	254	768.00	2026-11-24 17:11:05.121443+03	paid
2607	17	110	2700.00	2026-11-30 21:22:05.655519+03	paid
2608	18	332	2700.00	2026-11-22 02:46:05.178274+03	paid
2609	18	344	2700.00	2026-11-30 15:38:39.593762+03	paid
2610	18	320	2700.00	2026-11-28 20:37:31.077508+03	paid
2611	18	308	2700.00	2026-11-28 01:22:57.888326+03	paid
2612	18	359	2700.00	2026-11-23 05:39:34.807453+03	paid
2613	18	390	768.00	2026-11-21 22:26:24.863125+03	paid
2614	18	388	768.00	2026-11-22 19:04:24.689383+03	paid
2615	18	337	2700.00	2026-11-29 11:20:21.540045+03	paid
2616	18	389	768.00	2026-11-25 14:06:19.340229+03	paid
2617	18	358	2700.00	2026-11-25 06:03:28.457604+03	paid
2618	18	326	2700.00	2026-11-26 22:04:54.524777+03	paid
2619	18	377	768.00	2026-11-28 12:42:06.164395+03	paid
2620	18	349	2700.00	2026-11-26 09:41:29.398134+03	paid
2621	18	347	2700.00	2026-11-27 22:10:39.685603+03	paid
2622	18	314	2700.00	2026-11-29 16:19:08.819193+03	paid
2623	18	343	2700.00	2026-11-29 09:46:42.068379+03	paid
2624	18	319	2700.00	2026-11-24 23:52:59.019754+03	paid
2625	18	345	2700.00	2026-11-28 09:32:20.599797+03	paid
2626	18	362	768.00	2026-11-21 18:03:17.963737+03	paid
2627	18	339	2700.00	2026-11-30 09:29:08.295031+03	paid
2628	18	322	2700.00	2026-11-22 06:09:04.941791+03	paid
2629	18	321	2700.00	2026-11-29 16:40:49.46996+03	paid
2630	18	351	2700.00	2026-11-26 20:09:11.415957+03	paid
2631	18	386	768.00	2026-11-23 23:46:59.973546+03	paid
2632	18	348	2700.00	2026-11-27 01:23:56.594536+03	paid
2633	18	395	768.00	2026-11-23 22:08:41.361315+03	paid
2634	18	380	768.00	2026-11-29 00:26:53.120451+03	paid
2635	18	391	768.00	2026-11-26 19:06:10.567389+03	paid
2636	18	305	2700.00	2026-11-21 20:58:52.778319+03	paid
2637	18	363	768.00	2026-11-21 08:04:10.707561+03	paid
2638	18	323	2700.00	2026-11-28 07:14:11.937858+03	paid
2639	18	381	768.00	2026-11-29 02:56:40.839967+03	paid
2640	18	325	2700.00	2026-11-21 18:36:46.684147+03	paid
2641	18	312	2700.00	2026-11-28 18:22:11.643745+03	paid
2642	18	331	2700.00	2026-11-21 06:30:53.753317+03	paid
2643	18	303	2700.00	2026-11-21 15:48:29.266753+03	paid
2644	18	376	768.00	2026-11-26 23:44:36.072152+03	paid
2645	18	384	768.00	2026-11-23 07:32:00.873702+03	paid
2646	18	330	2700.00	2026-11-22 01:46:01.09981+03	paid
2647	18	357	2700.00	2026-11-24 21:02:26.315977+03	paid
2648	18	335	2700.00	2026-11-21 20:55:59.999973+03	paid
2649	18	383	768.00	2026-11-30 14:57:53.577743+03	paid
2650	18	327	2700.00	2026-11-22 19:27:14.38396+03	paid
2651	18	372	768.00	2026-11-26 12:51:52.145998+03	paid
2652	18	315	2700.00	2026-11-23 10:33:43.023718+03	paid
2653	18	368	768.00	2026-11-25 09:19:02.93917+03	paid
2654	18	302	2700.00	2026-11-24 10:34:17.204581+03	paid
2655	18	318	2700.00	2026-11-21 15:26:46.643876+03	paid
2656	18	329	2700.00	2026-11-22 12:44:36.331775+03	paid
2657	18	324	2700.00	2026-11-26 22:50:24.635231+03	paid
2658	18	333	2700.00	2026-11-26 03:47:12.204732+03	paid
2659	18	338	2700.00	2026-11-24 14:30:22.519416+03	paid
2660	18	396	768.00	2026-11-29 01:15:46.433856+03	paid
2661	18	369	768.00	2026-11-21 23:15:51.111608+03	paid
2662	18	309	2700.00	2026-11-24 21:15:10.689081+03	paid
2663	18	336	2700.00	2026-11-20 23:22:30.830323+03	paid
2664	18	399	768.00	2026-11-22 12:54:08.329344+03	paid
2665	18	400	768.00	2026-11-28 22:21:22.903217+03	paid
2666	18	394	768.00	2026-11-25 15:25:10.384885+03	paid
2667	18	342	2700.00	2026-11-30 04:06:17.2717+03	paid
2668	18	350	2700.00	2026-11-25 23:42:48.378824+03	paid
2669	18	378	768.00	2026-11-23 07:15:47.290092+03	paid
2670	18	311	2700.00	2026-11-30 15:18:00.499245+03	paid
2671	18	354	2700.00	2026-11-27 09:18:21.276173+03	paid
2672	18	346	2700.00	2026-11-25 16:26:17.701087+03	paid
2673	18	313	2700.00	2026-11-26 10:24:33.442784+03	paid
2674	18	317	2700.00	2026-11-21 12:12:55.529476+03	paid
2675	18	306	2700.00	2026-11-30 12:48:51.228945+03	paid
2676	18	328	2700.00	2026-11-24 21:44:06.047071+03	paid
2677	18	397	768.00	2026-11-27 08:29:47.614783+03	paid
2678	18	367	768.00	2026-11-23 01:20:36.362757+03	paid
2679	18	307	2700.00	2026-11-30 17:26:56.223813+03	paid
2680	18	371	768.00	2026-11-27 22:33:11.484525+03	paid
2681	18	366	768.00	2026-11-30 02:40:24.824702+03	paid
2682	19	162	2700.00	2026-11-24 05:17:52.410942+03	paid
2683	19	23	2700.00	2026-11-22 10:24:37.013968+03	paid
2684	19	44	2700.00	2026-11-28 18:29:15.680978+03	paid
2685	19	213	768.00	2026-11-24 21:48:36.17579+03	paid
2686	19	268	768.00	2026-11-25 16:09:07.452302+03	paid
2687	19	63	2700.00	2026-11-23 01:41:11.345283+03	paid
2688	19	66	2700.00	2026-11-25 07:41:51.479956+03	paid
2689	19	207	768.00	2026-11-27 15:08:54.724467+03	paid
2690	19	38	2700.00	2026-11-26 07:15:21.041082+03	paid
2691	19	138	2700.00	2026-11-29 19:50:30.338026+03	paid
2692	19	160	2700.00	2026-11-27 07:25:49.23149+03	paid
2693	19	156	2700.00	2026-11-23 20:22:38.85752+03	paid
2694	19	106	2700.00	2026-11-26 15:55:43.251099+03	paid
2695	19	11	2700.00	2026-11-25 14:58:57.566438+03	paid
2696	19	290	768.00	2026-11-27 03:27:12.081491+03	paid
2697	19	289	768.00	2026-11-22 02:02:29.428273+03	paid
2698	19	85	2700.00	2026-11-23 04:43:40.307614+03	paid
2699	19	121	2700.00	2026-11-25 05:30:18.542114+03	paid
2700	19	137	2700.00	2026-11-26 20:46:55.977174+03	paid
2701	19	175	2700.00	2026-11-26 00:32:51.766239+03	paid
2702	19	186	2700.00	2026-11-25 11:38:18.393314+03	paid
2703	19	164	2700.00	2026-11-25 05:36:43.018103+03	paid
2704	19	250	768.00	2026-11-27 22:16:47.591437+03	paid
2705	19	278	768.00	2026-11-24 10:14:55.09028+03	paid
2706	19	71	2700.00	2026-11-26 00:20:16.123407+03	paid
2707	19	292	768.00	2026-11-28 00:06:31.247254+03	paid
2708	19	240	768.00	2026-11-24 05:18:52.562925+03	paid
2709	19	270	768.00	2026-11-25 16:18:00.713624+03	paid
2710	19	161	2700.00	2026-11-22 08:58:24.615673+03	paid
2711	19	111	2700.00	2026-11-26 19:54:21.563957+03	paid
2712	19	96	2700.00	2026-11-25 19:01:25.885366+03	paid
2713	19	67	2700.00	2026-11-23 10:32:46.808148+03	paid
2714	19	267	768.00	2026-11-24 03:25:56.018409+03	paid
2715	19	115	2700.00	2026-11-22 03:33:35.124327+03	paid
2716	19	217	768.00	2026-11-27 15:42:08.585073+03	paid
2717	19	298	768.00	2026-11-30 06:32:45.717089+03	paid
2718	19	228	768.00	2026-11-25 11:18:55.507964+03	paid
2719	19	273	768.00	2026-11-22 12:47:39.325385+03	paid
2720	19	105	2700.00	2026-11-28 23:59:50.158665+03	paid
2721	19	187	2700.00	2026-11-28 03:08:25.297482+03	paid
2722	19	132	2700.00	2026-11-25 06:43:20.83659+03	paid
2723	19	230	768.00	2026-11-23 00:39:44.810841+03	paid
2724	19	209	768.00	2026-11-28 00:57:57.189088+03	paid
2725	19	15	2700.00	2026-11-30 13:11:10.887622+03	paid
2726	19	28	2700.00	2026-11-27 01:31:55.654832+03	paid
2727	19	222	768.00	2026-11-29 06:37:56.29071+03	paid
2728	19	76	2700.00	2026-11-25 22:18:23.045751+03	paid
2729	19	265	768.00	2026-11-21 17:51:06.641795+03	paid
2730	19	22	2700.00	2026-11-29 13:06:28.244207+03	paid
2731	19	269	768.00	2026-11-22 21:30:23.502858+03	paid
2732	19	170	2700.00	2026-11-28 05:16:33.697873+03	paid
2733	19	171	2700.00	2026-11-30 13:47:08.481411+03	paid
2734	19	100	2700.00	2026-11-27 12:48:22.725641+03	paid
2735	19	150	2700.00	2026-11-30 03:35:34.769431+03	paid
2736	19	65	2700.00	2026-11-26 13:54:11.169862+03	paid
2737	19	136	2700.00	2026-11-24 14:43:08.612133+03	paid
2738	19	249	768.00	2026-11-27 06:32:50.954006+03	paid
2739	19	216	768.00	2026-11-30 03:39:35.911684+03	paid
2740	19	280	768.00	2026-11-22 11:18:06.446739+03	paid
2741	19	190	2700.00	2026-11-23 06:54:52.217595+03	paid
2742	19	78	2700.00	2026-11-21 02:17:26.340921+03	paid
2743	19	261	768.00	2026-11-22 08:58:52.65111+03	paid
2744	19	128	2700.00	2026-11-22 01:43:31.060791+03	paid
2745	19	293	768.00	2026-11-25 18:19:27.828174+03	paid
2746	19	27	2700.00	2026-11-22 11:26:55.823615+03	paid
2747	19	53	2700.00	2026-11-24 02:03:22.727869+03	paid
2748	19	256	768.00	2026-11-26 07:35:27.864523+03	paid
2749	19	295	768.00	2026-11-30 15:44:16.994078+03	paid
2750	19	185	2700.00	2026-11-23 20:19:54.636006+03	paid
2751	19	287	768.00	2026-11-25 04:30:07.881143+03	paid
2752	19	152	2700.00	2026-11-25 17:19:27.699628+03	paid
2753	19	131	2700.00	2026-11-30 04:15:55.194056+03	paid
2754	19	238	768.00	2026-11-27 23:58:33.298235+03	paid
2755	19	5	2700.00	2026-11-26 18:57:14.545765+03	paid
2756	19	17	2700.00	2026-11-21 22:06:06.129038+03	paid
2757	19	232	768.00	2026-11-24 00:19:13.245897+03	paid
2758	19	35	2700.00	2026-11-23 05:48:27.792629+03	paid
2759	19	257	768.00	2026-11-23 21:40:54.773923+03	paid
2760	19	205	768.00	2026-11-23 18:56:17.903571+03	paid
2761	19	2	2700.00	2026-11-25 02:30:59.541992+03	paid
2762	19	18	2700.00	2026-11-25 01:32:17.950219+03	paid
2763	19	225	768.00	2026-11-26 20:46:45.105715+03	paid
2764	19	144	2700.00	2026-11-23 01:54:43.479698+03	paid
2765	19	154	2700.00	2026-11-24 02:19:25.98998+03	paid
2766	19	79	2700.00	2026-11-22 12:51:46.802498+03	paid
2767	19	36	2700.00	2026-11-26 06:36:14.145278+03	paid
2768	19	194	2700.00	2026-11-29 16:50:27.557929+03	paid
2769	19	224	768.00	2026-11-29 03:19:16.939648+03	paid
2770	19	48	2700.00	2026-11-30 15:00:20.502813+03	paid
2771	19	7	2700.00	2026-11-28 16:44:24.60544+03	paid
2772	19	118	2700.00	2026-11-23 05:21:42.704824+03	paid
2773	19	56	2700.00	2026-11-28 23:41:25.003754+03	paid
2774	19	82	2700.00	2026-11-28 08:41:23.419296+03	paid
2775	19	32	2700.00	2026-11-21 01:34:57.123392+03	paid
2776	19	108	2700.00	2026-11-29 04:54:40.570622+03	paid
2777	19	92	2700.00	2026-11-22 01:28:43.980332+03	paid
2778	19	72	2700.00	2026-11-30 09:31:57.438479+03	paid
2779	19	90	2700.00	2026-11-20 22:07:36.604229+03	paid
2780	19	69	2700.00	2026-11-24 06:11:25.704133+03	paid
2781	19	55	2700.00	2026-11-23 11:33:44.91898+03	paid
2782	19	4	2700.00	2026-11-29 07:12:26.594195+03	paid
2783	19	25	2700.00	2026-11-21 07:28:16.023395+03	paid
2784	19	3	2700.00	2026-11-26 12:19:22.405741+03	paid
2785	19	20	2700.00	2026-11-26 17:51:29.238973+03	paid
2786	19	60	2700.00	2026-11-27 19:49:09.335791+03	paid
2787	19	271	768.00	2026-11-25 02:52:50.399976+03	paid
2788	19	237	768.00	2026-11-27 05:20:17.96834+03	paid
2789	19	255	768.00	2026-11-21 20:45:14.627137+03	paid
2790	19	281	768.00	2026-11-30 08:26:23.583782+03	paid
2791	19	229	768.00	2026-11-27 04:36:31.847444+03	paid
2792	19	46	2700.00	2026-11-28 07:45:34.702988+03	paid
2793	19	200	2700.00	2026-11-28 04:52:06.359401+03	paid
2794	19	294	768.00	2026-11-21 21:05:36.922747+03	paid
2795	19	253	768.00	2026-11-29 15:22:16.253669+03	paid
2796	19	68	2700.00	2026-11-27 03:19:59.450843+03	paid
2797	19	183	2700.00	2026-11-23 19:29:38.189743+03	paid
2798	19	198	2700.00	2026-11-26 10:27:30.446472+03	paid
2799	19	74	2700.00	2026-11-27 15:31:47.161265+03	paid
2800	19	135	2700.00	2026-11-24 11:53:54.58585+03	paid
2801	19	214	768.00	2026-11-23 12:36:06.191335+03	paid
2802	19	149	2700.00	2026-11-23 19:04:58.319569+03	paid
2803	19	266	768.00	2026-11-30 13:55:50.479655+03	paid
2804	19	235	768.00	2026-11-30 05:55:25.846455+03	paid
2805	19	58	2700.00	2026-11-27 05:14:22.952548+03	paid
2806	19	133	2700.00	2026-11-26 11:09:59.683981+03	paid
2807	19	210	768.00	2026-11-22 04:35:34.510254+03	paid
2808	19	165	2700.00	2026-11-22 12:36:26.053216+03	paid
2809	19	94	2700.00	2026-11-28 03:08:09.225518+03	paid
2810	19	12	2700.00	2026-11-24 06:53:34.339787+03	paid
2811	19	153	2700.00	2026-11-28 08:25:44.981459+03	paid
2812	19	254	768.00	2026-11-23 06:40:44.452107+03	paid
2813	19	1	2700.00	2026-11-22 05:17:52.485433+03	paid
2814	19	151	2700.00	2026-11-23 12:01:09.211924+03	paid
2815	19	19	2700.00	2026-11-22 15:37:11.891808+03	paid
2816	19	124	2700.00	2026-11-26 03:51:35.450038+03	paid
2817	19	21	2700.00	2026-11-22 23:28:03.608733+03	paid
2818	19	263	768.00	2026-11-27 05:21:06.723696+03	paid
2819	19	126	2700.00	2026-11-23 20:26:13.549931+03	paid
2820	19	10	2700.00	2026-11-21 18:13:33.062516+03	paid
2821	19	158	2700.00	2026-11-21 19:19:20.752357+03	paid
2822	20	338	2700.00	2026-11-24 21:23:23.03428+03	paid
2823	20	346	2700.00	2026-11-24 02:57:06.921241+03	paid
2824	20	332	2700.00	2026-11-25 21:33:29.470534+03	paid
2825	20	334	2700.00	2026-11-30 17:26:00.080128+03	paid
2826	20	372	768.00	2026-11-30 02:56:48.027969+03	paid
2827	20	380	768.00	2026-11-26 09:56:30.312636+03	paid
2828	20	305	2700.00	2026-11-28 02:15:28.774626+03	paid
2829	20	302	2700.00	2026-11-22 12:41:15.484629+03	paid
2830	20	344	2700.00	2026-11-26 07:09:29.398173+03	paid
2831	20	312	2700.00	2026-11-25 01:47:35.392329+03	paid
2832	20	309	2700.00	2026-11-21 08:25:44.393711+03	paid
2833	20	303	2700.00	2026-11-26 16:27:11.909915+03	paid
2834	20	393	768.00	2026-11-27 18:30:43.534926+03	paid
2835	20	325	2700.00	2026-11-22 21:50:26.934771+03	paid
2836	20	322	2700.00	2026-11-26 03:24:02.513977+03	paid
2837	20	333	2700.00	2026-11-28 14:52:08.27291+03	paid
2838	20	391	768.00	2026-11-30 07:43:18.440891+03	paid
2839	20	375	768.00	2026-11-28 10:06:27.138299+03	paid
2840	20	369	768.00	2026-11-28 04:03:42.94524+03	paid
2841	20	323	2700.00	2026-11-28 10:09:59.035439+03	paid
2842	20	389	768.00	2026-11-20 21:50:50.426583+03	paid
2843	20	342	2700.00	2026-11-24 06:51:55.172224+03	paid
2844	20	301	2700.00	2026-11-22 11:49:06.551091+03	paid
2845	20	307	2700.00	2026-11-24 06:52:09.383754+03	paid
2846	20	399	768.00	2026-11-27 19:59:12.007975+03	paid
2847	20	365	768.00	2026-11-26 10:29:30.107597+03	paid
2848	20	327	2700.00	2026-11-30 17:00:28.119895+03	paid
2849	20	392	768.00	2026-11-20 23:22:30.508024+03	paid
2850	20	386	768.00	2026-11-24 01:42:46.093108+03	paid
2851	20	353	2700.00	2026-11-27 14:48:41.548258+03	paid
2852	20	321	2700.00	2026-11-24 21:28:12.836104+03	paid
2853	20	358	2700.00	2026-11-26 16:09:38.381409+03	paid
2854	20	328	2700.00	2026-11-25 17:04:16.190599+03	paid
2855	20	362	768.00	2026-11-26 13:21:30.930294+03	paid
2856	20	388	768.00	2026-11-24 08:03:54.188012+03	paid
2857	20	370	768.00	2026-11-25 13:52:48.380133+03	paid
2858	20	335	2700.00	2026-11-27 15:37:15.006417+03	paid
2859	20	397	768.00	2026-11-22 22:57:08.203977+03	paid
2860	20	339	2700.00	2026-11-26 15:29:27.058896+03	paid
2861	20	337	2700.00	2026-11-24 18:47:16.834086+03	paid
2862	20	345	2700.00	2026-11-22 23:41:45.064048+03	paid
2863	20	381	768.00	2026-11-28 05:06:50.487208+03	paid
2864	20	356	2700.00	2026-11-23 12:16:05.18598+03	paid
2865	20	304	2700.00	2026-11-23 22:29:47.93913+03	paid
2866	20	330	2700.00	2026-11-27 18:16:44.289689+03	paid
2867	20	354	2700.00	2026-11-24 06:53:57.096963+03	paid
2868	20	313	2700.00	2026-11-21 15:26:52.377794+03	paid
2869	20	357	2700.00	2026-11-25 10:33:15.608637+03	paid
2870	20	395	768.00	2026-11-29 08:53:54.908334+03	paid
2871	20	324	2700.00	2026-11-22 14:17:50.833354+03	paid
2872	20	379	768.00	2026-11-21 04:17:20.33274+03	paid
2873	20	355	2700.00	2026-11-22 16:08:37.69141+03	paid
2874	20	359	2700.00	2026-11-24 21:24:07.178453+03	paid
2875	20	317	2700.00	2026-11-21 23:12:24.631283+03	paid
2876	20	396	768.00	2026-11-23 02:24:46.517906+03	paid
2877	20	350	2700.00	2026-11-25 21:55:36.40421+03	paid
2878	20	382	768.00	2026-11-30 21:13:12.101077+03	paid
2879	20	310	2700.00	2026-11-27 05:54:13.159446+03	paid
2880	20	378	768.00	2026-11-29 02:19:52.767745+03	paid
2881	20	341	2700.00	2026-11-29 11:15:04.787135+03	paid
2882	20	336	2700.00	2026-11-30 10:45:46.47892+03	paid
2883	20	308	2700.00	2026-11-27 14:20:38.122977+03	paid
2884	20	398	768.00	2026-11-29 08:00:49.086593+03	paid
2885	20	306	2700.00	2026-11-23 12:07:58.753256+03	paid
2886	20	368	768.00	2026-11-27 14:23:17.809801+03	paid
2887	20	329	2700.00	2026-11-21 23:00:49.647461+03	paid
2888	20	352	2700.00	2026-11-28 09:32:04.239628+03	paid
2889	20	348	2700.00	2026-11-27 12:56:32.610059+03	paid
2890	20	318	2700.00	2026-11-21 19:50:13.417469+03	paid
2891	20	319	2700.00	2026-11-25 00:33:37.182275+03	paid
2892	20	331	2700.00	2026-11-26 12:31:11.301366+03	paid
2893	20	374	768.00	2026-11-28 17:55:26.289847+03	paid
2894	20	326	2700.00	2026-11-26 19:08:28.864752+03	paid
2895	20	314	2700.00	2026-11-22 21:49:03.717559+03	paid
2896	20	366	768.00	2026-11-30 12:11:55.313493+03	paid
2897	20	347	2700.00	2026-11-25 02:37:34.705187+03	paid
2898	20	383	768.00	2026-11-26 13:12:33.777609+03	paid
2899	21	123	2700.00	2026-11-21 01:22:20.953407+03	paid
2900	21	100	2700.00	2026-11-30 19:49:54.575479+03	paid
2901	21	33	2700.00	2026-11-25 23:07:17.745176+03	paid
2902	21	216	768.00	2026-11-23 03:51:14.282236+03	paid
2903	21	229	768.00	2026-11-28 18:51:37.366798+03	paid
2904	21	281	768.00	2026-11-25 21:40:14.160576+03	paid
2905	21	87	2700.00	2026-11-25 06:44:55.170504+03	paid
2906	21	174	2700.00	2026-11-23 12:36:18.132881+03	paid
2907	21	248	768.00	2026-11-26 15:44:11.392993+03	paid
2908	21	293	768.00	2026-11-25 12:28:07.129633+03	paid
2909	21	11	2700.00	2026-11-27 16:07:38.59432+03	paid
2910	21	278	768.00	2026-11-25 18:26:04.800657+03	paid
2911	21	167	2700.00	2026-11-27 03:16:06.208634+03	paid
2912	21	97	2700.00	2026-11-24 10:44:01.737692+03	paid
2913	21	171	2700.00	2026-11-27 12:46:58.671552+03	paid
2914	21	198	2700.00	2026-11-27 21:59:02.84224+03	paid
2915	21	94	2700.00	2026-11-26 23:53:22.947309+03	paid
2916	21	246	768.00	2026-11-22 11:06:57.953271+03	paid
2917	21	263	768.00	2026-11-27 03:48:28.771119+03	paid
2918	21	108	2700.00	2026-11-27 04:01:24.193382+03	paid
2919	21	24	2700.00	2026-11-29 08:30:13.402779+03	paid
2920	21	84	2700.00	2026-11-23 18:11:45.616284+03	paid
2921	21	61	2700.00	2026-11-21 23:12:15.376749+03	paid
2922	21	18	2700.00	2026-11-21 03:20:18.592499+03	paid
2923	21	96	2700.00	2026-11-26 09:27:27.736691+03	paid
2924	21	162	2700.00	2026-11-28 06:32:37.153089+03	paid
2925	21	92	2700.00	2026-11-27 11:34:09.739809+03	paid
2926	21	153	2700.00	2026-11-25 03:50:10.688511+03	paid
2927	21	282	768.00	2026-11-22 14:32:35.6208+03	paid
2928	21	32	2700.00	2026-11-26 06:12:07.338895+03	paid
2929	21	98	2700.00	2026-11-23 03:33:44.456925+03	paid
2930	21	160	2700.00	2026-11-30 07:43:39.532713+03	paid
2931	21	175	2700.00	2026-11-28 09:55:01.671652+03	paid
2932	21	155	2700.00	2026-11-29 15:54:54.228563+03	paid
2933	21	274	768.00	2026-11-21 06:38:29.039511+03	paid
2934	21	54	2700.00	2026-11-30 05:37:42.377199+03	paid
2935	21	141	2700.00	2026-11-23 20:46:51.426236+03	paid
2936	21	76	2700.00	2026-11-21 15:30:17.978501+03	paid
2937	21	78	2700.00	2026-11-26 15:04:34.233869+03	paid
2938	21	284	768.00	2026-11-23 02:14:37.717689+03	paid
2939	21	103	2700.00	2026-11-27 22:06:47.756702+03	paid
2940	21	187	2700.00	2026-11-24 16:35:39.046571+03	paid
2941	21	194	2700.00	2026-11-23 15:13:33.328341+03	paid
2942	21	134	2700.00	2026-11-22 01:25:23.265555+03	paid
2943	21	159	2700.00	2026-11-24 02:31:47.07893+03	paid
2944	21	112	2700.00	2026-11-21 21:19:04.263509+03	paid
2945	21	288	768.00	2026-11-25 09:11:37.291037+03	paid
2946	21	273	768.00	2026-11-26 13:47:25.235699+03	paid
2947	21	165	2700.00	2026-11-25 19:59:45.650823+03	paid
2948	21	287	768.00	2026-11-29 14:53:38.786268+03	paid
2949	21	210	768.00	2026-11-24 03:18:41.604541+03	paid
2950	21	15	2700.00	2026-11-21 07:13:13.212547+03	paid
2951	21	129	2700.00	2026-11-24 11:14:26.533721+03	paid
2952	21	56	2700.00	2026-11-22 10:16:13.221046+03	paid
2953	21	218	768.00	2026-11-25 17:16:23.484029+03	paid
2954	21	285	768.00	2026-11-26 16:04:28.072274+03	paid
2955	21	234	768.00	2026-11-26 18:32:15.886858+03	paid
2956	21	5	2700.00	2026-11-22 23:55:08.885507+03	paid
2957	21	243	768.00	2026-11-22 19:16:25.464367+03	paid
2958	21	44	2700.00	2026-11-24 07:24:21.30276+03	paid
2959	21	207	768.00	2026-11-29 11:45:19.792399+03	paid
2960	21	41	2700.00	2026-11-28 11:43:10.589161+03	paid
2961	21	110	2700.00	2026-11-25 11:38:56.456559+03	paid
2962	21	45	2700.00	2026-11-25 03:28:46.82909+03	paid
2963	21	62	2700.00	2026-11-23 13:39:51.879807+03	paid
2964	21	145	2700.00	2026-11-21 20:16:17.116322+03	paid
2965	21	214	768.00	2026-11-23 05:58:11.688399+03	paid
2966	21	212	768.00	2026-11-28 12:53:01.40263+03	paid
2967	21	235	768.00	2026-11-23 04:24:17.307451+03	paid
2968	21	125	2700.00	2026-11-25 08:25:50.333719+03	paid
2969	21	298	768.00	2026-11-21 10:57:59.803866+03	paid
2970	21	176	2700.00	2026-11-27 17:36:56.42179+03	paid
2971	21	67	2700.00	2026-11-29 16:35:13.198006+03	paid
2972	21	93	2700.00	2026-11-26 16:38:23.92742+03	paid
2973	21	292	768.00	2026-11-24 17:47:06.421385+03	paid
2974	21	277	768.00	2026-11-25 01:01:51.067675+03	paid
2975	21	64	2700.00	2026-11-23 19:24:32.232522+03	paid
2976	21	73	2700.00	2026-11-22 12:36:36.945019+03	paid
2977	21	275	768.00	2026-11-23 03:53:47.025166+03	paid
2978	21	157	2700.00	2026-11-30 13:48:55.788752+03	paid
2979	21	75	2700.00	2026-11-27 15:41:08.774506+03	paid
2980	21	245	768.00	2026-11-25 23:40:27.593428+03	paid
2981	21	74	2700.00	2026-11-24 22:29:20.756981+03	paid
2982	21	43	2700.00	2026-11-26 05:59:11.061272+03	paid
2983	21	269	768.00	2026-11-26 09:22:07.381471+03	paid
2984	21	177	2700.00	2026-11-30 13:52:19.615906+03	paid
2985	21	156	2700.00	2026-11-25 22:48:44.662021+03	paid
2986	21	89	2700.00	2026-11-22 17:52:33.068509+03	paid
2987	21	266	768.00	2026-11-25 17:18:53.17397+03	paid
2988	21	106	2700.00	2026-11-28 00:17:20.494089+03	paid
2989	21	117	2700.00	2026-11-27 19:33:30.28001+03	paid
2990	21	257	768.00	2026-11-25 23:34:03.872414+03	paid
2991	21	158	2700.00	2026-11-26 13:29:47.896912+03	paid
2992	21	180	2700.00	2026-11-26 07:49:52.507854+03	paid
2993	21	20	2700.00	2026-11-26 06:49:10.627741+03	paid
2994	21	193	2700.00	2026-11-24 10:01:12.907923+03	paid
2995	21	126	2700.00	2026-11-22 13:39:20.849832+03	paid
2996	21	215	768.00	2026-11-23 11:59:24.977593+03	paid
2997	21	17	2700.00	2026-11-22 08:28:47.795609+03	paid
2998	21	261	768.00	2026-11-30 18:39:28.04641+03	paid
2999	21	104	2700.00	2026-11-21 10:10:17.862522+03	paid
3000	21	183	2700.00	2026-11-28 07:38:47.675521+03	paid
3001	21	182	2700.00	2026-11-21 02:57:44.170288+03	paid
3002	21	221	768.00	2026-11-27 13:00:41.924833+03	paid
3003	21	219	768.00	2026-11-30 03:29:40.697629+03	paid
3004	21	247	768.00	2026-11-25 18:31:33.264639+03	paid
3005	21	208	768.00	2026-11-21 06:01:49.599769+03	paid
3006	21	47	2700.00	2026-11-22 07:45:57.679417+03	paid
3007	21	22	2700.00	2026-11-21 17:49:06.337893+03	paid
3008	21	79	2700.00	2026-11-25 02:46:24.836316+03	paid
3009	21	279	768.00	2026-11-29 17:24:45.695185+03	paid
3010	21	244	768.00	2026-11-22 05:34:32.184162+03	paid
3011	21	36	2700.00	2026-11-22 05:43:13.199919+03	paid
3012	21	16	2700.00	2026-11-27 03:12:25.395512+03	paid
3013	21	135	2700.00	2026-11-26 10:27:19.058375+03	paid
3014	21	255	768.00	2026-11-22 09:06:25.536039+03	paid
3015	21	271	768.00	2026-11-28 13:29:10.742242+03	paid
3016	21	225	768.00	2026-11-22 11:13:44.33311+03	paid
3017	21	122	2700.00	2026-11-23 05:22:38.55219+03	paid
3018	21	113	2700.00	2026-11-23 02:17:41.982463+03	paid
3019	21	80	2700.00	2026-11-23 04:34:35.667144+03	paid
3020	21	146	2700.00	2026-11-29 10:57:52.546322+03	paid
3021	21	63	2700.00	2026-11-26 18:02:09.60618+03	paid
3022	21	4	2700.00	2026-11-26 21:47:55.003804+03	paid
3023	21	173	2700.00	2026-11-21 18:14:46.852725+03	paid
3024	21	139	2700.00	2026-11-22 16:27:48.546889+03	paid
3025	21	188	2700.00	2026-11-21 21:22:39.93988+03	paid
3026	22	375	768.00	2026-11-28 20:42:54.759849+03	paid
3027	22	397	768.00	2026-11-29 06:49:35.825799+03	paid
3028	22	303	2700.00	2026-11-29 02:39:25.248095+03	paid
3029	22	310	2700.00	2026-11-28 14:13:43.5491+03	paid
3030	22	361	768.00	2026-11-25 19:57:00.986688+03	paid
3031	22	360	2700.00	2026-11-26 00:26:02.543938+03	paid
3032	22	346	2700.00	2026-11-22 08:28:16.723276+03	paid
3033	22	334	2700.00	2026-11-21 06:37:52.327634+03	paid
3034	22	372	768.00	2026-11-30 08:20:50.464205+03	paid
3035	22	352	2700.00	2026-11-23 14:42:41.623731+03	paid
3036	22	336	2700.00	2026-11-22 11:42:43.146595+03	paid
3037	22	321	2700.00	2026-11-29 19:36:09.661495+03	paid
3038	22	382	768.00	2026-11-24 06:07:45.987313+03	paid
3039	22	389	768.00	2026-11-28 00:24:58.532131+03	paid
3040	22	314	2700.00	2026-11-26 05:15:32.782289+03	paid
3041	22	320	2700.00	2026-11-29 11:00:10.04105+03	paid
3042	22	364	768.00	2026-11-25 03:23:16.099623+03	paid
3043	22	302	2700.00	2026-11-27 09:14:14.859233+03	paid
3044	22	347	2700.00	2026-11-29 13:10:18.501412+03	paid
3045	22	311	2700.00	2026-11-26 11:22:11.428283+03	paid
3046	22	363	768.00	2026-11-23 14:29:05.989197+03	paid
3047	22	306	2700.00	2026-11-21 03:08:21.00036+03	paid
3048	22	383	768.00	2026-11-22 15:27:19.42026+03	paid
3049	22	393	768.00	2026-11-25 02:36:17.172508+03	paid
3050	22	355	2700.00	2026-11-30 01:03:25.138604+03	paid
3051	22	396	768.00	2026-11-21 07:55:09.301588+03	paid
3052	22	395	768.00	2026-11-30 15:20:00.240869+03	paid
3053	22	385	768.00	2026-11-26 18:50:49.9416+03	paid
3054	22	333	2700.00	2026-11-22 17:55:34.32943+03	paid
3055	22	348	2700.00	2026-11-30 15:51:57.538829+03	paid
3056	22	384	768.00	2026-11-29 21:54:33.88994+03	paid
3057	22	322	2700.00	2026-11-22 07:56:24.614391+03	paid
3058	22	356	2700.00	2026-11-21 15:39:08.385886+03	paid
3059	22	315	2700.00	2026-11-27 14:27:09.116327+03	paid
3060	22	359	2700.00	2026-11-21 15:45:13.556971+03	paid
3061	22	400	768.00	2026-11-26 07:05:09.174633+03	paid
3062	22	318	2700.00	2026-11-23 18:27:23.26362+03	paid
3063	22	365	768.00	2026-11-30 15:33:50.911035+03	paid
3064	22	380	768.00	2026-11-21 22:38:17.815661+03	paid
3065	22	332	2700.00	2026-11-23 10:34:47.898469+03	paid
3066	22	307	2700.00	2026-11-26 00:30:46.401702+03	paid
3067	22	351	2700.00	2026-11-29 00:29:34.534953+03	paid
3068	22	388	768.00	2026-11-24 02:46:37.852976+03	paid
3069	22	354	2700.00	2026-11-28 01:36:59.450233+03	paid
3070	22	373	768.00	2026-11-28 05:30:28.598185+03	paid
3071	22	343	2700.00	2026-11-30 00:04:40.858697+03	paid
3072	22	353	2700.00	2026-11-26 15:02:45.632401+03	paid
3073	22	335	2700.00	2026-11-22 18:52:32.658131+03	paid
3074	22	367	768.00	2026-11-21 09:26:06.163047+03	paid
3075	22	301	2700.00	2026-11-28 23:26:59.180199+03	paid
3076	22	341	2700.00	2026-11-27 17:13:24.962366+03	paid
3077	22	342	2700.00	2026-11-26 09:45:30.157986+03	paid
3078	22	312	2700.00	2026-11-27 01:26:52.395549+03	paid
3079	22	350	2700.00	2026-11-21 09:16:41.928259+03	paid
3080	22	366	768.00	2026-11-26 07:14:03.214801+03	paid
3081	22	399	768.00	2026-11-24 17:29:47.597086+03	paid
3082	22	357	2700.00	2026-11-23 21:34:12.699319+03	paid
3083	22	309	2700.00	2026-11-27 11:04:50.372591+03	paid
3084	22	391	768.00	2026-11-29 12:04:01.253852+03	paid
3085	22	316	2700.00	2026-11-21 23:51:44.292163+03	paid
3086	22	327	2700.00	2026-11-25 05:36:24.572766+03	paid
3087	22	329	2700.00	2026-11-26 04:48:36.784915+03	paid
3088	22	370	768.00	2026-11-28 07:13:44.593333+03	paid
3089	22	328	2700.00	2026-11-27 04:17:01.771978+03	paid
3090	22	323	2700.00	2026-11-29 16:47:33.866959+03	paid
3091	22	345	2700.00	2026-11-22 21:35:05.638231+03	paid
3092	22	362	768.00	2026-11-21 05:38:11.56705+03	paid
3093	22	371	768.00	2026-11-28 06:10:12.373325+03	paid
3094	22	319	2700.00	2026-11-24 15:30:39.955178+03	paid
3095	22	305	2700.00	2026-11-29 05:53:07.374277+03	paid
3096	22	304	2700.00	2026-11-24 08:14:22.328126+03	paid
3097	22	349	2700.00	2026-11-24 06:57:51.364201+03	paid
3098	22	337	2700.00	2026-11-29 23:42:44.662142+03	paid
3099	22	390	768.00	2026-11-24 05:44:43.877393+03	paid
3100	22	386	768.00	2026-11-29 13:54:11.118903+03	paid
3101	22	317	2700.00	2026-11-21 22:33:56.099329+03	paid
3102	23	137	2700.00	2026-11-21 12:48:29.924161+03	paid
3103	23	209	768.00	2026-11-29 11:17:53.418724+03	paid
3104	23	123	2700.00	2026-11-30 16:04:06.393504+03	paid
3105	23	56	2700.00	2026-11-29 19:26:03.461293+03	paid
3106	23	227	768.00	2026-11-25 03:09:38.181202+03	paid
3107	23	48	2700.00	2026-11-23 13:53:34.880054+03	paid
3108	23	222	768.00	2026-11-25 19:45:20.434178+03	paid
3109	23	277	768.00	2026-11-30 04:36:29.463353+03	paid
3110	23	283	768.00	2026-11-29 05:15:11.091994+03	paid
3111	23	14	2700.00	2026-11-30 11:02:49.671401+03	paid
3112	23	135	2700.00	2026-11-27 02:52:47.100802+03	paid
3113	23	259	768.00	2026-11-29 14:46:48.061404+03	paid
3114	23	84	2700.00	2026-11-24 20:15:13.320312+03	paid
3115	23	185	2700.00	2026-11-26 06:43:24.834649+03	paid
3116	23	208	768.00	2026-11-23 22:38:46.946382+03	paid
3117	23	15	2700.00	2026-11-30 04:38:09.495262+03	paid
3118	23	207	768.00	2026-11-28 02:37:23.926432+03	paid
3119	23	168	2700.00	2026-11-28 02:18:22.009267+03	paid
3120	23	186	2700.00	2026-11-27 07:19:58.542219+03	paid
3121	23	204	768.00	2026-11-26 07:17:25.314241+03	paid
3122	23	32	2700.00	2026-11-27 07:37:09.554878+03	paid
3123	23	196	2700.00	2026-11-26 09:26:31.703749+03	paid
3124	23	195	2700.00	2026-11-24 14:42:23.45193+03	paid
3125	23	242	768.00	2026-11-30 08:12:37.603487+03	paid
3126	23	31	2700.00	2026-11-27 18:03:54.547188+03	paid
3127	23	260	768.00	2026-11-22 16:35:09.498024+03	paid
3128	23	215	768.00	2026-11-28 03:16:42.346392+03	paid
3129	23	213	768.00	2026-11-25 10:08:43.132056+03	paid
3130	23	214	768.00	2026-11-21 23:20:34.6379+03	paid
3131	23	141	2700.00	2026-11-22 09:04:26.703153+03	paid
3132	23	199	2700.00	2026-11-24 11:34:55.682894+03	paid
3133	23	237	768.00	2026-11-22 04:00:35.135724+03	paid
3134	23	162	2700.00	2026-11-23 15:57:46.341676+03	paid
3135	23	238	768.00	2026-11-23 00:08:10.301955+03	paid
3136	23	293	768.00	2026-11-29 15:55:50.8703+03	paid
3137	23	157	2700.00	2026-11-23 06:11:00.047702+03	paid
3138	23	252	768.00	2026-11-28 18:33:41.716123+03	paid
3139	23	291	768.00	2026-11-22 13:57:51.01804+03	paid
3140	23	122	2700.00	2026-11-22 15:47:16.413547+03	paid
3141	23	230	768.00	2026-11-25 01:00:00.324076+03	paid
3142	23	189	2700.00	2026-11-27 10:51:35.731017+03	paid
3143	23	49	2700.00	2026-11-27 06:43:44.079799+03	paid
3144	23	206	768.00	2026-11-29 19:24:48.880236+03	paid
3145	23	16	2700.00	2026-11-23 09:15:47.549418+03	paid
3146	23	245	768.00	2026-11-22 15:54:41.450199+03	paid
3147	23	176	2700.00	2026-11-29 07:12:08.627741+03	paid
3148	23	275	768.00	2026-11-26 12:29:47.618991+03	paid
3149	23	172	2700.00	2026-11-24 14:19:18.009756+03	paid
3150	23	223	768.00	2026-11-30 20:36:49.680059+03	paid
3151	23	263	768.00	2026-11-28 15:20:21.05575+03	paid
3152	23	161	2700.00	2026-11-22 09:02:50.022819+03	paid
3153	23	151	2700.00	2026-11-27 08:41:57.983693+03	paid
3154	23	182	2700.00	2026-11-22 02:05:50.180294+03	paid
3155	23	1	2700.00	2026-11-23 04:37:06.492453+03	paid
3156	23	6	2700.00	2026-11-27 14:39:21.27413+03	paid
3157	23	226	768.00	2026-11-21 12:00:15.481775+03	paid
3158	23	18	2700.00	2026-11-23 22:59:19.412419+03	paid
3159	23	145	2700.00	2026-11-22 23:34:10.955496+03	paid
3160	23	205	768.00	2026-11-25 12:31:16.649699+03	paid
3161	23	97	2700.00	2026-11-28 22:23:13.74122+03	paid
3162	23	188	2700.00	2026-11-24 17:17:00.561036+03	paid
3163	23	156	2700.00	2026-11-23 02:08:42.666383+03	paid
3164	23	82	2700.00	2026-11-26 22:38:15.494308+03	paid
3165	23	85	2700.00	2026-11-25 22:56:16.513182+03	paid
3166	23	191	2700.00	2026-11-21 03:09:47.322395+03	paid
3167	23	132	2700.00	2026-11-28 19:54:53.209807+03	paid
3168	23	69	2700.00	2026-11-22 00:40:16.957324+03	paid
3169	23	174	2700.00	2026-11-25 18:44:03.5135+03	paid
3170	23	95	2700.00	2026-11-23 08:24:29.440496+03	paid
3171	23	94	2700.00	2026-11-26 22:47:29.096042+03	paid
3172	23	72	2700.00	2026-11-25 10:12:47.305035+03	paid
3173	23	147	2700.00	2026-11-27 00:13:09.393545+03	paid
3174	23	133	2700.00	2026-11-30 21:42:44.718389+03	paid
3175	23	148	2700.00	2026-11-30 09:56:45.971132+03	paid
3176	23	30	2700.00	2026-11-30 01:09:02.786614+03	paid
3177	23	58	2700.00	2026-11-28 08:10:17.320528+03	paid
3178	23	99	2700.00	2026-11-23 01:17:26.196192+03	paid
3179	23	126	2700.00	2026-11-30 13:00:50.185889+03	paid
3180	23	128	2700.00	2026-11-22 17:50:38.893461+03	paid
3181	23	243	768.00	2026-11-23 06:49:15.547518+03	paid
3182	23	253	768.00	2026-11-28 17:59:55.114991+03	paid
3183	23	68	2700.00	2026-11-30 11:25:57.007606+03	paid
3184	23	155	2700.00	2026-11-29 09:15:35.586785+03	paid
3185	23	146	2700.00	2026-11-26 17:52:25.196432+03	paid
3186	23	159	2700.00	2026-11-24 21:33:43.411724+03	paid
3187	23	46	2700.00	2026-11-29 05:55:47.370747+03	paid
3188	23	224	768.00	2026-11-29 13:13:02.705585+03	paid
3189	23	184	2700.00	2026-11-21 11:14:27.535207+03	paid
3190	23	113	2700.00	2026-11-26 23:05:29.433058+03	paid
3191	23	180	2700.00	2026-11-25 17:44:33.436617+03	paid
3192	23	290	768.00	2026-11-26 08:39:40.493951+03	paid
3193	23	149	2700.00	2026-11-21 07:01:34.800128+03	paid
3194	23	203	768.00	2026-11-28 13:28:50.407196+03	paid
3195	23	55	2700.00	2026-11-30 20:58:32.667225+03	paid
3196	23	23	2700.00	2026-11-30 09:40:55.312116+03	paid
3197	23	19	2700.00	2026-11-22 12:44:06.464758+03	paid
3198	23	258	768.00	2026-11-21 07:26:12.546703+03	paid
3199	23	267	768.00	2026-11-23 22:00:23.964676+03	paid
3200	23	210	768.00	2026-11-23 00:05:26.249349+03	paid
3201	23	64	2700.00	2026-11-29 18:54:02.269049+03	paid
3202	23	112	2700.00	2026-11-24 04:06:36.535801+03	paid
3203	23	197	2700.00	2026-11-28 10:26:43.301466+03	paid
3204	23	246	768.00	2026-11-26 00:44:08.243338+03	paid
3205	23	216	768.00	2026-11-28 19:44:54.739525+03	paid
3206	23	297	768.00	2026-11-27 19:42:59.993939+03	paid
3207	23	298	768.00	2026-11-24 01:50:34.390071+03	paid
3208	23	153	2700.00	2026-11-22 05:05:39.833887+03	paid
3209	23	24	2700.00	2026-11-27 14:16:30.745341+03	paid
3210	23	42	2700.00	2026-11-30 06:54:39.161813+03	paid
3211	23	25	2700.00	2026-11-30 11:10:32.603193+03	paid
3212	23	77	2700.00	2026-11-24 23:34:35.190534+03	paid
3213	23	142	2700.00	2026-11-30 16:33:31.063377+03	paid
3214	23	271	768.00	2026-11-21 11:02:09.427446+03	paid
3215	23	54	2700.00	2026-11-23 00:12:52.469148+03	paid
3216	23	17	2700.00	2026-11-28 20:07:37.29193+03	paid
3217	23	33	2700.00	2026-11-22 16:28:49.642963+03	paid
3218	23	66	2700.00	2026-11-23 19:46:16.940953+03	paid
3219	23	105	2700.00	2026-11-26 01:34:33.827258+03	paid
3220	23	187	2700.00	2026-11-23 11:54:46.338315+03	paid
3221	23	38	2700.00	2026-11-21 02:39:06.317348+03	paid
3222	23	247	768.00	2026-11-26 00:24:08.220065+03	paid
3223	23	244	768.00	2026-11-25 20:55:38.782871+03	paid
3224	23	272	768.00	2026-11-24 19:04:54.976199+03	paid
3225	23	233	768.00	2026-11-28 07:26:07.146144+03	paid
3226	23	236	768.00	2026-11-24 05:03:32.656607+03	paid
3227	23	89	2700.00	2026-11-27 10:30:24.575491+03	paid
3228	23	37	2700.00	2026-11-28 09:45:29.91637+03	paid
3229	23	35	2700.00	2026-11-24 19:54:04.241888+03	paid
3230	23	175	2700.00	2026-11-25 01:00:15.147464+03	paid
3231	23	75	2700.00	2026-11-25 00:37:09.556458+03	paid
3232	23	3	2700.00	2026-11-23 10:49:58.484919+03	paid
3233	23	5	2700.00	2026-11-26 23:47:15.939268+03	paid
3234	23	61	2700.00	2026-11-21 20:36:15.133529+03	paid
3235	23	40	2700.00	2026-11-30 19:02:30.187192+03	paid
3236	23	296	768.00	2026-11-24 04:20:30.325196+03	paid
3237	23	200	2700.00	2026-11-30 08:22:45.625972+03	paid
3238	23	143	2700.00	2026-11-26 08:47:38.758419+03	paid
3239	23	256	768.00	2026-11-24 06:55:36.85798+03	paid
3240	23	255	768.00	2026-11-23 13:49:02.228741+03	paid
3241	23	294	768.00	2026-11-21 13:44:12.345294+03	paid
3242	23	220	768.00	2026-11-24 20:48:13.645824+03	paid
3243	23	73	2700.00	2026-11-30 20:01:16.606352+03	paid
3244	23	27	2700.00	2026-11-24 22:42:22.06894+03	paid
3245	23	239	768.00	2026-11-28 06:36:59.524935+03	paid
3246	23	90	2700.00	2026-11-28 19:16:11.297386+03	paid
3247	23	51	2700.00	2026-11-25 11:14:38.392867+03	paid
3248	23	165	2700.00	2026-11-22 07:54:06.879235+03	paid
3249	23	43	2700.00	2026-11-29 00:25:23.708759+03	paid
3250	23	121	2700.00	2026-11-23 05:59:35.840554+03	paid
3251	23	34	2700.00	2026-11-27 21:44:39.234522+03	paid
3252	23	240	768.00	2026-11-21 00:33:49.809235+03	paid
3253	23	257	768.00	2026-11-30 02:17:11.351675+03	paid
3254	23	102	2700.00	2026-11-21 17:03:09.268222+03	paid
3255	23	177	2700.00	2026-11-23 19:43:03.002032+03	paid
3256	23	152	2700.00	2026-11-27 02:02:42.073696+03	paid
3257	23	101	2700.00	2026-11-27 21:07:20.570531+03	paid
3258	23	62	2700.00	2026-11-27 19:28:13.280477+03	paid
3259	23	169	2700.00	2026-11-23 21:47:24.699421+03	paid
3260	23	270	768.00	2026-11-28 12:07:15.168312+03	paid
3261	23	83	2700.00	2026-11-25 18:58:30.486877+03	paid
3262	23	276	768.00	2026-11-24 09:25:27.897992+03	paid
3263	23	194	2700.00	2026-11-26 00:10:52.760419+03	paid
3264	23	29	2700.00	2026-11-27 21:10:38.250963+03	paid
3265	23	158	2700.00	2026-11-24 09:17:18.640851+03	paid
3266	23	78	2700.00	2026-11-25 18:34:07.724825+03	paid
3267	23	150	2700.00	2026-11-24 13:51:04.247598+03	paid
3268	23	11	2700.00	2026-11-27 16:32:29.726795+03	paid
3269	23	120	2700.00	2026-11-24 11:53:43.893171+03	paid
3270	23	52	2700.00	2026-11-25 01:35:09.512988+03	paid
3271	23	80	2700.00	2026-11-21 09:15:25.241853+03	paid
3272	23	91	2700.00	2026-11-24 16:29:58.003996+03	paid
3273	23	164	2700.00	2026-11-22 20:51:35.352077+03	paid
3274	23	173	2700.00	2026-11-21 04:15:23.897703+03	paid
3275	23	232	768.00	2026-11-28 17:44:21.84825+03	paid
3276	23	36	2700.00	2026-11-30 12:45:33.005746+03	paid
3277	23	47	2700.00	2026-11-22 18:03:19.425234+03	paid
3278	23	269	768.00	2026-11-27 19:46:09.062469+03	paid
3279	23	221	768.00	2026-11-28 16:52:41.460067+03	paid
3280	23	280	768.00	2026-11-24 18:07:08.216536+03	paid
3281	23	65	2700.00	2026-11-22 03:52:39.394428+03	paid
3282	23	129	2700.00	2026-11-25 16:54:48.074252+03	paid
3283	23	229	768.00	2026-11-22 23:10:01.232608+03	paid
3284	23	134	2700.00	2026-11-30 06:33:47.44748+03	paid
3285	23	138	2700.00	2026-11-28 19:19:46.836573+03	paid
3286	23	44	2700.00	2026-11-24 00:57:31.724886+03	paid
3287	23	50	2700.00	2026-11-22 15:05:03.839279+03	paid
3288	23	114	2700.00	2026-11-27 22:43:14.701953+03	paid
3289	23	124	2700.00	2026-11-23 09:52:49.401909+03	paid
3290	23	118	2700.00	2026-11-22 11:58:17.743028+03	paid
3291	23	87	2700.00	2026-11-25 18:58:07.677889+03	paid
3292	23	166	2700.00	2026-11-21 04:02:48.762568+03	paid
3293	23	261	768.00	2026-11-22 18:39:18.009214+03	paid
3294	23	241	768.00	2026-11-26 13:46:36.881929+03	paid
3295	23	219	768.00	2026-11-21 05:57:46.903667+03	paid
3296	23	266	768.00	2026-11-27 06:46:30.118394+03	paid
3297	23	299	768.00	2026-11-25 10:03:29.177622+03	paid
3298	23	202	768.00	2026-11-23 02:57:10.041293+03	paid
3299	23	292	768.00	2026-11-26 12:04:18.550104+03	paid
3300	23	57	2700.00	2026-11-25 20:57:01.390583+03	paid
3301	23	81	2700.00	2026-11-30 03:23:16.190701+03	paid
3302	23	234	768.00	2026-11-23 05:31:06.962989+03	paid
3303	23	116	2700.00	2026-11-28 13:43:58.212746+03	paid
3304	23	288	768.00	2026-11-29 10:20:43.868107+03	paid
3305	23	235	768.00	2026-11-22 08:35:18.53385+03	paid
3306	23	193	2700.00	2026-11-21 17:41:14.495537+03	paid
3307	23	7	2700.00	2026-11-23 05:16:03.593891+03	paid
3308	23	282	768.00	2026-11-30 04:44:18.516123+03	paid
3309	23	278	768.00	2026-11-30 02:45:37.97415+03	paid
3310	23	106	2700.00	2026-11-23 20:09:15.191073+03	paid
3311	23	139	2700.00	2026-11-30 01:59:14.204447+03	paid
3312	23	268	768.00	2026-11-29 09:23:48.664194+03	paid
3313	23	107	2700.00	2026-11-27 18:47:26.463661+03	paid
3314	23	251	768.00	2026-11-27 07:24:53.767228+03	paid
3315	23	28	2700.00	2026-11-27 02:20:00.88715+03	paid
3316	23	86	2700.00	2026-11-25 18:55:48.064863+03	paid
3317	24	336	2700.00	2026-11-27 17:42:19.368638+03	paid
3318	24	382	768.00	2026-11-24 12:16:31.530268+03	paid
3319	24	375	768.00	2026-11-22 07:25:09.424913+03	paid
3320	24	352	2700.00	2026-11-29 18:02:14.660232+03	paid
3321	24	366	768.00	2026-11-25 06:37:04.678856+03	paid
3322	24	379	768.00	2026-11-29 10:39:34.349552+03	paid
3323	24	311	2700.00	2026-11-26 17:53:30.704579+03	paid
3324	24	373	768.00	2026-11-28 10:50:20.182403+03	paid
3325	24	387	768.00	2026-11-26 10:41:10.259538+03	paid
3326	24	395	768.00	2026-11-26 23:57:57.529672+03	paid
3327	24	332	2700.00	2026-11-24 02:35:13.914955+03	paid
3328	24	324	2700.00	2026-11-24 03:42:01.372849+03	paid
3329	24	359	2700.00	2026-11-30 07:25:08.345729+03	paid
3330	24	343	2700.00	2026-11-29 12:28:12.192209+03	paid
3331	24	351	2700.00	2026-11-21 10:55:18.6055+03	paid
3332	24	312	2700.00	2026-11-22 19:29:20.050289+03	paid
3333	24	326	2700.00	2026-11-23 06:25:51.544056+03	paid
3334	24	388	768.00	2026-11-30 00:15:25.993236+03	paid
3335	24	398	768.00	2026-11-21 06:36:04.761815+03	paid
3336	24	315	2700.00	2026-11-23 15:15:19.763202+03	paid
3337	24	368	768.00	2026-11-28 02:28:03.474192+03	paid
3338	24	331	2700.00	2026-11-21 02:42:29.381687+03	paid
3339	24	370	768.00	2026-11-27 12:48:01.707535+03	paid
3340	24	341	2700.00	2026-11-29 02:34:46.734304+03	paid
3341	24	330	2700.00	2026-11-27 21:35:29.135314+03	paid
3342	24	333	2700.00	2026-11-22 01:04:26.297209+03	paid
3343	24	386	768.00	2026-11-21 11:09:46.972295+03	paid
3344	24	337	2700.00	2026-11-26 13:48:47.143394+03	paid
3345	24	363	768.00	2026-11-23 23:05:47.500592+03	paid
3346	24	316	2700.00	2026-11-28 15:43:16.047475+03	paid
3347	24	345	2700.00	2026-11-29 05:38:39.518158+03	paid
3348	24	371	768.00	2026-11-28 07:08:56.223146+03	paid
3349	24	349	2700.00	2026-11-26 04:21:53.516698+03	paid
3350	24	369	768.00	2026-11-27 16:56:55.50315+03	paid
3351	24	358	2700.00	2026-11-27 01:40:38.630555+03	paid
3352	24	399	768.00	2026-11-23 21:30:47.012963+03	paid
3353	24	320	2700.00	2026-11-28 07:43:23.499943+03	paid
3354	24	302	2700.00	2026-11-23 03:17:25.123434+03	paid
3355	24	306	2700.00	2026-11-29 17:18:04.988116+03	paid
3356	24	381	768.00	2026-11-24 10:41:35.729496+03	paid
3357	24	314	2700.00	2026-11-29 23:33:32.652843+03	paid
3358	24	342	2700.00	2026-11-24 06:10:08.868035+03	paid
3359	24	348	2700.00	2026-11-21 00:05:14.281921+03	paid
3360	24	397	768.00	2026-11-24 17:54:32.698168+03	paid
3361	24	325	2700.00	2026-11-25 21:41:05.960725+03	paid
3362	24	346	2700.00	2026-11-24 23:32:56.271683+03	paid
3363	24	391	768.00	2026-11-25 00:07:18.351162+03	paid
3364	24	309	2700.00	2026-11-30 11:24:03.148863+03	paid
3365	24	380	768.00	2026-11-21 03:37:00.034465+03	paid
3366	24	317	2700.00	2026-11-21 09:00:58.591493+03	paid
3367	24	360	2700.00	2026-11-22 08:57:53.100635+03	paid
3368	24	400	768.00	2026-11-29 19:44:51.811427+03	paid
3369	24	313	2700.00	2026-11-20 22:30:27.898323+03	paid
3370	24	376	768.00	2026-11-21 10:48:59.979062+03	paid
3371	24	319	2700.00	2026-11-24 15:52:32.666084+03	paid
3372	24	365	768.00	2026-11-25 00:52:59.660096+03	paid
3373	24	372	768.00	2026-11-27 05:35:23.415753+03	paid
3374	24	344	2700.00	2026-11-29 19:15:12.375591+03	paid
3375	8	213	1800.00	2026-12-03 18:14:43.143477+03	booked
3376	8	212	1800.00	2026-12-03 18:17:25.304989+03	booked
3377	8	215	1800.00	2026-12-03 18:17:35.051175+03	booked
3378	8	216	1800.00	2026-12-03 18:17:35.051175+03	booked
3379	2	18	3375.00	2026-12-03 18:41:50.675602+03	booked
3380	2	19	3375.00	2026-12-03 18:41:50.675602+03	booked
3381	2	138	3375.00	2026-12-03 18:41:50.675602+03	booked
3382	2	15	3375.00	2026-12-03 18:46:00.83722+03	booked
3383	2	16	3375.00	2026-12-03 18:46:00.83722+03	booked
3384	2	6	3375.00	2026-12-03 18:46:06.756863+03	booked
3385	1	15	3375.00	2026-12-03 18:54:03.901887+03	booked
\.


--
-- Data for Name: ticket_history; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.ticket_history (history_id, ticket_id, premiere_id, place_id, price, sale_date, action_date, action_type) FROM stdin;
\.


--
-- Data for Name: type_place; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.type_place (id, name, cost_coeff) FROM stdin;
1	Партер	1.5
2	Балкон	0.8
\.


--
-- Name: hall_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.hall_id_seq', 2, true);


--
-- Name: place_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.place_id_seq', 400, true);


--
-- Name: premiere_history_history_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.premiere_history_history_id_seq', 1, false);


--
-- Name: premiere_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.premiere_id_seq', 24, true);


--
-- Name: show_history_history_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.show_history_history_id_seq', 1, false);


--
-- Name: show_id_seq1; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.show_id_seq1', 3, true);


--
-- Name: ticket_history_history_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.ticket_history_history_id_seq', 1, false);


--
-- Name: ticket_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.ticket_id_seq', 3385, true);


--
-- Name: type_place_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.type_place_id_seq', 2, true);


--
-- Name: hall hall_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.hall
    ADD CONSTRAINT hall_pkey PRIMARY KEY (id);


--
-- Name: place place_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.place
    ADD CONSTRAINT place_pkey PRIMARY KEY (id);


--
-- Name: premiere_history premiere_history_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.premiere_history
    ADD CONSTRAINT premiere_history_pkey PRIMARY KEY (history_id);


--
-- Name: premiere premiere_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.premiere
    ADD CONSTRAINT premiere_pkey PRIMARY KEY (id);


--
-- Name: show_history show_history_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.show_history
    ADD CONSTRAINT show_history_pkey PRIMARY KEY (history_id);


--
-- Name: show show_pkey1; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.show
    ADD CONSTRAINT show_pkey1 PRIMARY KEY (id);


--
-- Name: ticket_history ticket_history_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ticket_history
    ADD CONSTRAINT ticket_history_pkey PRIMARY KEY (history_id);


--
-- Name: ticket ticket_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ticket
    ADD CONSTRAINT ticket_pkey PRIMARY KEY (id);


--
-- Name: type_place type_place_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.type_place
    ADD CONSTRAINT type_place_pkey PRIMARY KEY (id);


--
-- Name: place uq_place; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.place
    ADD CONSTRAINT uq_place UNIQUE (hall_id, row_place, column_place);


--
-- Name: ticket uq_ticket; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ticket
    ADD CONSTRAINT uq_ticket UNIQUE (premiere_id, place_id);


--
-- Name: show trg_archive_deleted_show; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_archive_deleted_show BEFORE DELETE ON public.show FOR EACH ROW EXECUTE FUNCTION public.archive_deleted_show();


--
-- Name: premiere trg_archive_premiere_update; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_archive_premiere_update BEFORE UPDATE OF time_start, hall_id ON public.premiere FOR EACH ROW EXECUTE FUNCTION public.archive_premiere_update();


--
-- Name: ticket trg_check_place_is_free; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_check_place_is_free BEFORE INSERT ON public.ticket FOR EACH ROW EXECUTE FUNCTION public.check_place_is_free();


--
-- Name: premiere trg_check_premiere_intervals; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_check_premiere_intervals BEFORE INSERT OR UPDATE OF time_start, hall_id, show_id ON public.premiere FOR EACH ROW EXECUTE FUNCTION public.check_premiere_intervals();


--
-- Name: place place_hall_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.place
    ADD CONSTRAINT place_hall_id_fkey FOREIGN KEY (hall_id) REFERENCES public.hall(id);


--
-- Name: place place_type_place_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.place
    ADD CONSTRAINT place_type_place_id_fkey FOREIGN KEY (type_place_id) REFERENCES public.type_place(id);


--
-- Name: premiere premiere_hall_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.premiere
    ADD CONSTRAINT premiere_hall_id_fkey FOREIGN KEY (hall_id) REFERENCES public.hall(id) ON DELETE RESTRICT;


--
-- Name: premiere premiere_show_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.premiere
    ADD CONSTRAINT premiere_show_id_fkey FOREIGN KEY (show_id) REFERENCES public.show(id) ON DELETE RESTRICT;


--
-- Name: ticket ticket_place_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ticket
    ADD CONSTRAINT ticket_place_id_fkey FOREIGN KEY (place_id) REFERENCES public.place(id);


--
-- Name: ticket ticket_premiere_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ticket
    ADD CONSTRAINT ticket_premiere_id_fkey FOREIGN KEY (premiere_id) REFERENCES public.premiere(id);


--
-- PostgreSQL database dump complete
--

\unrestrict E5dHFq8Rnpy29hzxkfZMltHlwfT6HrIw6Swwgt2feqvjeLGt3we4TnTZIptHf4X

