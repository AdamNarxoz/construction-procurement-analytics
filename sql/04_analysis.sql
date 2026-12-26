-- 04. Ответы на бизнес-вопросы. Суммы в млн тенге.
\encoding UTF8

\echo '=== 1. План и факт по объектам: сколько перерасхода дала цена, а сколько объём ==='
WITH plan AS (SELECT object_code, sum(amount_plan) AS plan FROM mart.fact_budget GROUP BY 1),
     fact AS (SELECT object_code, sum(amount) AS fact, sum(amount_at_plan_price) AS at_plan FROM mart.fact_purchases GROUP BY 1)
SELECT o.object_name, o.city,
       round(plan / 1e6, 1) AS plan_mln, round(fact / 1e6, 1) AS fact_mln,
       round((fact - plan) / 1e6, 1) AS deviation_mln,
       round(100 * (fact - plan) / plan, 1) AS deviation_pct,
       round((fact - at_plan) / 1e6, 1) AS price_effect_mln,
       round((at_plan - plan) / 1e6, 1) AS volume_effect_mln,
       rank() OVER (ORDER BY fact - plan DESC) AS rank_by_overrun
FROM plan JOIN fact USING (object_code) JOIN mart.dim_object o USING (object_code)
ORDER BY rank_by_overrun;

\echo '=== 2. Категории: где цена ушла от сметы ==='
SELECT m.category, round(sum(amount) / 1e6, 1) AS fact_mln,
       round(sum(amount - amount_at_plan_price) / 1e6, 1) AS price_effect_mln,
       round(100 * sum(amount - amount_at_plan_price) / sum(amount_at_plan_price), 1) AS price_effect_pct
FROM mart.fact_purchases JOIN mart.dim_material m USING (material_code)
GROUP BY 1 ORDER BY price_effect_mln DESC;

\echo '=== 3. Поставщики: цена к медиане, поставки в срок, доля в категории ==='
SELECT s.supplier_name,
       round(sum(amount) / 1e6, 1) AS amount_mln,
       round(100 * sum(amount) / sum(sum(amount)) OVER (PARTITION BY s.category), 1) AS share_in_category_pct,
       round(100 * (sum(amount) / sum(amount_at_median) - 1), 1) AS price_vs_median_pct,
       round(100.0 * count(*) FILTER (WHERE delay_days <= 0) / nullif(count(delay_days), 0), 1) AS on_time_pct,
       round(avg(delay_days) FILTER (WHERE delay_days > 0), 1) AS avg_delay_days
FROM mart.fact_purchases JOIN mart.dim_supplier s USING (supplier_code)
GROUP BY s.supplier_code, s.supplier_name, s.category
ORDER BY price_vs_median_pct DESC;

\echo '=== 4. ABC-анализ материалов ==='
WITH t AS (SELECT material_code, sum(amount) AS amount FROM mart.fact_purchases GROUP BY 1),
     c AS (SELECT *, sum(amount) OVER (ORDER BY amount DESC) / sum(amount) OVER () AS cum,
                  amount / sum(amount) OVER () AS share FROM t)
SELECT m.material_name, round(amount / 1e6, 1) AS amount_mln, round(100 * cum, 1) AS cumulative_pct,
       CASE WHEN cum - share < 0.8 THEN 'A' WHEN cum - share < 0.95 THEN 'B' ELSE 'C' END AS abc
FROM c JOIN mart.dim_material m USING (material_code) ORDER BY amount DESC;

\echo '=== 5. Срочные заказы: насколько они дороже медианы и чаще ли опаздывают ==='
SELECT CASE WHEN is_urgent THEN 'Срочный' ELSE 'Обычный' END AS order_type, count(*) AS orders,
       round(sum(amount) / 1e6, 1) AS amount_mln,
       round(100 * (sum(amount) / sum(amount_at_median) - 1), 1) AS price_vs_median_pct,
       round(100.0 * count(*) FILTER (WHERE delay_days > 0) / nullif(count(delay_days), 0), 1) AS late_pct
FROM mart.fact_purchases GROUP BY is_urgent ORDER BY 1;

\echo '=== 6. Переплата к медианной цене: где искать экономию ==='
SELECT m.category, s.supplier_name, round(sum(overpay) / 1e6, 1) AS overpay_mln,
       round(100 * sum(overpay) / sum(sum(overpay)) OVER (), 1) AS share_pct
FROM mart.fact_purchases JOIN mart.dim_material m USING (material_code) JOIN mart.dim_supplier s USING (supplier_code)
GROUP BY 1, 2 ORDER BY overpay_mln DESC LIMIT 10;

\echo '=== 7. Накопленные план и факт по месяцам ==='
WITH p AS (SELECT date_trunc('month', date)::date AS month, sum(amount_plan) AS plan FROM mart.fact_budget GROUP BY 1),
     f AS (SELECT date_trunc('month', order_date)::date AS month, sum(amount) AS fact FROM mart.fact_purchases GROUP BY 1)
SELECT month, round(plan / 1e6, 1) AS plan_mln, round(fact / 1e6, 1) AS fact_mln,
       round(sum(plan) OVER w / 1e6, 1) AS plan_cum_mln, round(sum(fact) OVER w / 1e6, 1) AS fact_cum_mln
FROM p FULL JOIN f USING (month) WINDOW w AS (ORDER BY month) ORDER BY month;

\echo '=== 8. Итоги для сверки с карточками Power BI ==='
SELECT round((SELECT sum(amount_plan) FROM mart.fact_budget) / 1e6, 1) AS plan_mln,
       round(sum(amount) / 1e6, 1) AS fact_mln,
       round((sum(amount) - (SELECT sum(amount_plan) FROM mart.fact_budget)) / 1e6, 1) AS deviation_mln,
       round(100 * (sum(amount) / (SELECT sum(amount_plan) FROM mart.fact_budget) - 1), 1) AS deviation_pct,
       round(sum(amount - amount_at_plan_price) / 1e6, 1) AS price_effect_mln,
       round((sum(amount_at_plan_price) - (SELECT sum(amount_plan) FROM mart.fact_budget)) / 1e6, 1) AS volume_effect_mln,
       round(100.0 * count(*) FILTER (WHERE delay_days <= 0) / count(delay_days), 1) AS on_time_pct,
       round(avg(delay_days) FILTER (WHERE delay_days > 0), 1) AS avg_delay_days,
       round(sum(overpay) / 1e6, 1) AS overpay_mln,
       round(100.0 * sum(amount) FILTER (WHERE is_urgent) / sum(amount), 1) AS urgent_share_pct,
       count(*) AS orders
FROM mart.fact_purchases;

\echo '=== 9. Журнал качества данных ==='
SELECT * FROM mart.dq_log ORDER BY n;
