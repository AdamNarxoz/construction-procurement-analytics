-- 03. Слой mart: схема «звезда» для Power BI.
\encoding UTF8
\set ON_ERROR_STOP on
DROP SCHEMA IF EXISTS mart CASCADE;
CREATE SCHEMA mart;

CREATE TABLE mart.dim_date AS
SELECT d::date AS date, extract(year FROM d)::int AS year, extract(quarter FROM d)::int AS quarter,
       extract(month FROM d)::int AS month_no, date_trunc('month', d)::date AS month_start,
       (ARRAY['янв','фев','мар','апр','май','июн','июл','авг','сен','окт','ноя','дек'])[extract(month FROM d)::int]
           || ' ' || extract(year FROM d)::int AS month_name,
       (extract(year FROM d) * 100 + extract(month FROM d))::int AS month_sort
FROM generate_series(date '2024-01-01', date '2025-12-31', interval '1 day') d;
ALTER TABLE mart.dim_date ADD PRIMARY KEY (date);

CREATE TABLE mart.dim_object   AS SELECT * FROM raw.objects;
CREATE TABLE mart.dim_supplier AS SELECT * FROM raw.suppliers;
CREATE TABLE mart.dim_material AS SELECT * FROM raw.materials;
ALTER TABLE mart.dim_object   ADD PRIMARY KEY (object_code);
ALTER TABLE mart.dim_supplier ADD PRIMARY KEY (supplier_code);
ALTER TABLE mart.dim_material ADD PRIMARY KEY (material_code);

CREATE TABLE mart.fact_budget AS
SELECT object_code, material_code, month AS date, qty_plan, price_plan, round(qty_plan * price_plan, 2) AS amount_plan
FROM raw.budget;
ALTER TABLE mart.fact_budget
    ADD PRIMARY KEY (object_code, material_code, date),
    ADD FOREIGN KEY (date)          REFERENCES mart.dim_date,
    ADD FOREIGN KEY (object_code)   REFERENCES mart.dim_object,
    ADD FOREIGN KEY (material_code) REFERENCES mart.dim_material;

CREATE TABLE mart.fact_purchases AS
WITH plan_price AS (     -- средняя цена по смете для пары объект + материал
    SELECT object_code, material_code, sum(amount_plan) / nullif(sum(qty_plan), 0) AS price_plan
    FROM mart.fact_budget GROUP BY 1, 2
), benchmark AS (        -- медианная цена материала за квартал: ориентир «рынка»
    SELECT material_code, date_trunc('quarter', order_date) AS q,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY price)::numeric AS price_median
    FROM core.purchases GROUP BY 1, 2
)
SELECT p.order_no, p.order_date, p.object_code, p.supplier_code, p.material_code, p.qty, p.price, p.amount, p.is_urgent,
       p.planned_delivery, p.actual_delivery,
       p.actual_delivery - p.planned_delivery AS delay_days,
       round(p.qty * pp.price_plan, 2) AS amount_at_plan_price,
       round(b.price_median, 2) AS price_median,
       round(p.qty * b.price_median, 2) AS amount_at_median,
       round(greatest(p.amount - p.qty * b.price_median, 0), 2) AS overpay
FROM core.purchases p
JOIN plan_price pp USING (object_code, material_code)
JOIN benchmark b ON b.material_code = p.material_code AND b.q = date_trunc('quarter', p.order_date);

ALTER TABLE mart.fact_purchases
    ADD PRIMARY KEY (order_no),
    ADD FOREIGN KEY (order_date)    REFERENCES mart.dim_date,
    ADD FOREIGN KEY (object_code)   REFERENCES mart.dim_object,
    ADD FOREIGN KEY (supplier_code) REFERENCES mart.dim_supplier,
    ADD FOREIGN KEY (material_code) REFERENCES mart.dim_material;
CREATE INDEX ON mart.fact_purchases (object_code, material_code);
CREATE INDEX ON mart.fact_purchases (supplier_code);

CREATE VIEW mart.dq_log AS SELECT * FROM core.dq_log;
