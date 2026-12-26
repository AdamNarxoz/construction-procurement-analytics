-- 01. Слой raw: загружаем выгрузки как есть, все поля закупок текстом.
\encoding UTF8
\set ON_ERROR_STOP on
DROP SCHEMA IF EXISTS mart, core, raw CASCADE;
CREATE SCHEMA raw;

CREATE TABLE raw.objects   (object_code text, object_name text, object_type text, city text,
                            area_m2 int, start_date date, planned_end_date date);
CREATE TABLE raw.suppliers (supplier_code text, supplier_name text, category text);
CREATE TABLE raw.materials (material_code text, material_name text, category text, unit text);
CREATE TABLE raw.budget    (object_code text, material_code text, month date, qty_plan numeric, price_plan numeric);
CREATE TABLE raw.purchases (
    row_id bigint GENERATED ALWAYS AS IDENTITY,
    order_no text, order_date text, object_code text, supplier_name text, material_code text, unit text,
    qty text, price text, amount text, is_urgent text, planned_delivery text, actual_delivery text);

\copy raw.objects FROM 'data/raw/objects.csv' WITH (FORMAT csv, HEADER, ENCODING 'UTF8')
\copy raw.suppliers FROM 'data/raw/suppliers.csv' WITH (FORMAT csv, HEADER, ENCODING 'UTF8')
\copy raw.materials FROM 'data/raw/materials.csv' WITH (FORMAT csv, HEADER, ENCODING 'UTF8')
\copy raw.budget FROM 'data/raw/budget.csv' WITH (FORMAT csv, HEADER, ENCODING 'UTF8')
\copy raw.purchases (order_no, order_date, object_code, supplier_name, material_code, unit, qty, price, amount, is_urgent, planned_delivery, actual_delivery) FROM 'data/raw/purchases.csv' WITH (FORMAT csv, HEADER, ENCODING 'UTF8')
