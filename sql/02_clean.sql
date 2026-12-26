-- 02. Слой core: очистка закупок. Каждое исправление помечается флагом.
\encoding UTF8
\set ON_ERROR_STOP on
DROP SCHEMA IF EXISTS core CASCADE;
CREATE SCHEMA core;

-- Ключ для сравнения названий: без «ТОО», кавычек, пробелов и регистра.
CREATE FUNCTION core.name_key(s text) RETURNS text LANGUAGE sql IMMUTABLE AS
$$ SELECT regexp_replace(replace(lower(s), 'тоо', ''), '[«»"\s]', '', 'g') $$;

-- 1С отдаёт числа с запятой, пустая строка = нет значения.
CREATE FUNCTION core.to_num(s text) RETURNS numeric LANGUAGE sql IMMUTABLE AS
$$ SELECT replace(nullif(trim(s), ''), ',', '.')::numeric $$;

CREATE FUNCTION core.to_dt(s text) RETURNS date LANGUAGE sql STABLE AS
$$ SELECT CASE WHEN s ~ '^\d{4}-\d{2}-\d{2}$' THEN to_date(s, 'YYYY-MM-DD')
               WHEN s ~ '^\d{2}\.\d{2}\.\d{4}$' THEN to_date(s, 'DD.MM.YYYY') END $$;

CREATE TABLE core.purchases AS
WITH dedup AS (          -- один номер заказа = одна строка
    SELECT *, row_number() OVER (PARTITION BY order_no ORDER BY row_id) AS rn
    FROM raw.purchases
), typed AS (
    SELECT d.order_no, core.to_dt(d.order_date) AS order_date, d.object_code, s.supplier_code, d.material_code,
           d.unit AS raw_unit, m.unit,
           core.to_num(d.qty) AS qty, core.to_num(d.price) AS price, core.to_num(d.amount) AS amount,
           d.is_urgent = 'Да' AS is_urgent,
           core.to_dt(d.planned_delivery) AS planned_delivery, core.to_dt(d.actual_delivery) AS actual_delivery
    FROM dedup d
    LEFT JOIN raw.suppliers s ON core.name_key(s.supplier_name) = core.name_key(d.supplier_name)
    LEFT JOIN raw.materials m USING (material_code)
    WHERE rn = 1
), units AS (            -- кг приводим к тоннам
    SELECT *, raw_unit = 'кг' AND unit = 'т' AS fix_unit,
           CASE WHEN raw_unit = 'кг' AND unit = 'т' THEN qty / 1000 ELSE qty END AS qty1,
           CASE WHEN raw_unit = 'кг' AND unit = 'т' THEN price * 1000 ELSE price END AS price1
    FROM typed
)
SELECT order_no, order_date, object_code, supplier_code, material_code,
       round(coalesce(qty1, amount / nullif(price1, 0)), 2) AS qty,
       -- сумма документа надёжнее цены: если цена пустая или не сходится с суммой, считаем её заново
       round(CASE WHEN qty1 IS NOT NULL AND (price1 IS NULL OR abs(qty1 * price1 - amount) > 0.05 * amount)
                  THEN amount / nullif(qty1, 0) ELSE price1 END, 2) AS price,
       amount, is_urgent, planned_delivery,
       CASE WHEN actual_delivery >= order_date THEN actual_delivery END AS actual_delivery,
       fix_unit,
       qty1 IS NULL AS fix_qty,
       price1 IS NULL AS fix_price_empty,
       coalesce(abs(qty1 * price1 - amount) > 0.05 * amount, false) AS fix_price_typo,
       coalesce(actual_delivery < order_date, false) AS fix_date
FROM units;

ALTER TABLE core.purchases ADD PRIMARY KEY (order_no);

-- Строки без объекта нельзя отнести к бюджету: не удаляем, а откладываем в карантин.
CREATE TABLE core.quarantine AS
SELECT * FROM core.purchases
WHERE object_code IS NULL OR supplier_code IS NULL OR material_code IS NULL OR order_date IS NULL OR qty IS NULL OR price IS NULL;
DELETE FROM core.purchases p USING core.quarantine q WHERE p.order_no = q.order_no;

-- Журнал качества данных.
CREATE TABLE core.dq_log AS
WITH a AS (SELECT * FROM core.purchases UNION ALL SELECT * FROM core.quarantine)
SELECT * FROM (
    SELECT 1 AS n, 'Дубли строк' AS problem, 'Оставлена одна строка на номер заказа' AS action,
           (SELECT count(*) - count(DISTINCT order_no) FROM raw.purchases) AS rows_cnt
    UNION ALL SELECT 2, 'Разное написание поставщика', 'Приведено к справочнику',
           (SELECT count(DISTINCT p.order_no) FROM raw.purchases p WHERE NOT EXISTS (SELECT 1 FROM raw.suppliers s WHERE s.supplier_name = p.supplier_name))
    UNION ALL SELECT 3, 'Дата заказа в другом формате', 'Приведена к типу date',
           (SELECT count(DISTINCT order_no) FROM raw.purchases WHERE order_date ~ '^\d{4}-')
    UNION ALL SELECT 4, 'Килограммы вместо тонн', 'Пересчитаны количество и цена', (SELECT count(*) FROM a WHERE fix_unit)
    UNION ALL SELECT 5, 'Пустая цена', 'Сумма / количество', (SELECT count(*) FROM a WHERE fix_price_empty)
    UNION ALL SELECT 6, 'Цена не сходится с суммой', 'Сумма / количество', (SELECT count(*) FROM a WHERE fix_price_typo)
    UNION ALL SELECT 7, 'Пустое количество', 'Сумма / цена', (SELECT count(*) FROM a WHERE fix_qty)
    UNION ALL SELECT 8, 'Поставка раньше заказа', 'Дата поставки очищена', (SELECT count(*) FROM a WHERE fix_date)
    UNION ALL SELECT 9, 'Не указан объект', 'Строка в карантине', (SELECT count(*) FROM core.quarantine)
) t ORDER BY n;
