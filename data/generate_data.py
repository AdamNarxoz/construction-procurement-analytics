"""Генератор учебных данных: выгрузки в стиле 1С для вымышленной строительной компании.

Все объекты, поставщики, цены и объёмы вымышлены. Ошибки в выгрузке добавлены специально,
чтобы показать очистку данных в SQL. Запуск: python data/generate_data.py
"""
from pathlib import Path
import numpy as np
import pandas as pd

rng = np.random.default_rng(2025)
OUT = Path(__file__).parent / "raw"
OUT.mkdir(exist_ok=True)
END = pd.Timestamp("2025-12-31")

# категория: (этап строительства от-до, рост цены в месяц, [(материал, ед., цена, расход на 1000 м2)])
CATS = {
    "Бетон": ((0.00, 0.55), 0.006, [("Бетон М300", "м3", 27000, 260), ("Бетон М350", "м3", 29500, 190), ("Раствор цементный", "м3", 24000, 45)]),
    "Металл": ((0.05, 0.60), 0.011, [("Арматура А500 12 мм", "т", 330000, 17), ("Арматура А500 16 мм", "т", 325000, 14), ("Труба профильная", "т", 420000, 4), ("Лист стальной", "т", 450000, 2.5)]),
    "Кладка": ((0.25, 0.70), 0.005, [("Газоблок", "м3", 26000, 140), ("Кирпич", "тыс. шт", 75000, 22), ("Цемент М400", "т", 29000, 38)]),
    "Изоляция": ((0.40, 0.80), 0.004, [("Минеральная вата", "м3", 22000, 60), ("Пенополистирол", "м3", 19000, 48), ("Гидроизоляция", "рулон", 9500, 70)]),
    "Отделка": ((0.60, 1.00), 0.006, [("Гипсокартон", "лист", 2600, 620), ("Штукатурка", "мешок", 2300, 900), ("Плитка", "м2", 5200, 420), ("Краска", "кг", 1100, 750)]),
    "Инженерия": ((0.45, 0.95), 0.007, [("Кабель ВВГ 3х2.5", "м", 420, 6200), ("Труба полипропиленовая", "м", 650, 2300), ("Радиатор", "шт", 32000, 48)]),
}

# --- справочники
mats = []
for cat, (_, _, items) in CATS.items():
    for name, unit, price, norm in items:
        mats.append((f"M{len(mats)+1:02d}", name, cat, unit, price, norm))
mats = pd.DataFrame(mats, columns=["material_code", "material_name", "category", "unit", "base", "norm"])

sup = []
for cat in CATS:
    for letter in "АБВ":
        sup.append((f"S{len(sup)+1:02d}", f"ТОО «{cat}-{letter}»", cat,
                    rng.normal(1.0, 0.045), np.clip(rng.beta(2, 7), 0.04, 0.6), rng.dirichlet([3])[0]))
sup = pd.DataFrame(sup, columns=["supplier_code", "supplier_name", "category", "price_idx", "late_p", "w"])
sup["w"] = rng.uniform(0.5, 2.2, len(sup))

types = ["Жилой дом"] * 6 + ["Бизнес-центр"] * 3 + ["Школа"] * 3 + ["Склад"] * 2
cities = ["Алматы", "Алматы", "Астана", "Алматы", "Шымкент", "Астана", "Алматы", "Астана", "Алматы", "Шымкент", "Алматы", "Конаев", "Алматы", "Конаев"]
obj, cnt = [], {}
for i, (t, c) in enumerate(zip(types, cities)):
    cnt[t] = cnt.get(t, 0) + 1
    dur = int(rng.integers(9, 17))
    start = int(rng.integers(0, 24 - dur + 1))
    obj.append((f"OB{i+1:02d}", f"{t} №{cnt[t]}", t, c, int(rng.integers(5, 19)) * 1000, start, dur,
                rng.normal(1.025, 0.055), rng.beta(2, 7)))
obj = pd.DataFrame(obj, columns=["object_code", "object_name", "object_type", "city", "area_m2", "start", "dur", "waste", "urgent"])
m0 = pd.Timestamp("2024-01-01")
obj["start_date"] = [m0 + pd.DateOffset(months=int(s)) for s in obj.start]
obj["planned_end_date"] = [m0 + pd.DateOffset(months=int(s + d)) - pd.Timedelta(days=1) for s, d in zip(obj.start, obj.dur)]

# --- бюджет и закупки
budget, buys = [], []
for o in obj.itertuples():
    for m in mats.itertuples():
        (a, b), infl, _ = CATS[m.category]
        months = list(range(int(o.start + a * o.dur), max(int(o.start + a * o.dur) + 1, int(np.ceil(o.start + b * o.dur)))))
        share = rng.dirichlet(np.full(len(months), 5))
        total = m.norm * o.area_m2 / 1000 * rng.uniform(0.85, 1.15)
        # в смету заложен рост цен 0,5% в месяц до середины стройки
        plan_price = round(m.base * (1 + 0.005 * (o.start + o.dur / 2)), -1)
        s_opts = sup[sup.category == m.category]
        for mo, sh in zip(months, share):
            q_plan = round(total * sh, 2)
            budget.append((o.object_code, m.material_code, (m0 + pd.DateOffset(months=mo)).date(), q_plan, plan_price))
            q_fact = q_plan * max(0.7, rng.normal(o.waste, 0.07))
            k = int(rng.integers(1, 5))
            for part in rng.dirichlet(np.full(k, 6)):
                s = s_opts.iloc[rng.choice(len(s_opts), p=s_opts.w / s_opts.w.sum())]
                d = m0 + pd.DateOffset(months=mo) + pd.Timedelta(days=int(rng.integers(0, 28)))
                urgent = rng.random() < o.urgent
                lead = int(rng.integers(2, 4)) if urgent else int(rng.integers(6, 15))
                delay = int(1 + rng.gamma(2, 3.2)) if rng.random() < s.late_p + (0.08 if urgent else 0) else -int(rng.integers(0, 2))
                price = m.base * (1 + infl) ** mo * s.price_idx * (1.07 if urgent else 1) * rng.normal(1, 0.018)
                q = max(0.01, round(q_fact * part, 2)); price = round(price, 2)
                planned = d + pd.Timedelta(days=lead); fact = planned + pd.Timedelta(days=delay)
                buys.append((d, o.object_code, s.supplier_name, m.material_code, m.unit, q, price, round(q * price, 2),
                             "Да" if urgent else "Нет", planned, fact if fact <= END else pd.NaT))
cols = ["order_date", "object_code", "supplier_name", "material_code", "unit", "qty", "price", "amount", "is_urgent", "planned_delivery", "actual_delivery"]
clean = pd.DataFrame(buys, columns=cols).sort_values("order_date", kind="stable").reset_index(drop=True)
clean.insert(0, "order_no", [f"ЗП-{i+1:05d}" for i in range(len(clean))])

# --- портим выгрузку
r = clean.copy()
n = len(r)
pick = lambda share: rng.random(n) < share
for c in ("order_date", "planned_delivery", "actual_delivery"):
    r[c] = r[c].dt.strftime("%d.%m.%Y")
iso = pick(0.12)
r.loc[iso, "order_date"] = clean.loc[iso, "order_date"].dt.strftime("%Y-%m-%d")
r = r.astype({c: object for c in ("qty", "price", "amount")})

kg = pick(0.10) & (r.unit == "т").to_numpy()                       # тонны записаны в кг
r.loc[kg, "qty"] = [round(x * 1000, 2) for x in clean.loc[kg, "qty"]]
r.loc[kg, "price"] = [round(x / 1000, 5) for x in clean.loc[kg, "price"]]
r.loc[kg, "unit"] = "кг"
kind = rng.random(n)
r.loc[(kind < 0.012) & ~kg, "price"] = clean.price * 10             # лишний ноль в цене
r.loc[(kind >= 0.012) & (kind < 0.030), "price"] = None             # цена не заполнена
r.loc[(kind >= 0.030) & (kind < 0.042), "qty"] = None               # количество не заполнено
r.loc[(kind >= 0.042) & (kind < 0.047), "object_code"] = None       # объект не указан
bad = (kind >= 0.047) & (kind < 0.053) & clean.actual_delivery.notna().to_numpy()
r.loc[bad, "actual_delivery"] = (clean.loc[bad, "order_date"] - pd.Timedelta(days=9)).dt.strftime("%d.%m.%Y")

def dirty_name(s):
    core = s[5:-1]
    return [s, f"ТОО {core}", f"{core} ТОО", s.lower(), f"ТОО  «{core.replace('-', ' - ')}» "][rng.choice(5, p=[.72, .1, .07, .06, .05])]
r["supplier_name"] = [dirty_name(s) for s in r.supplier_name]
num = lambda x: "" if x is None or pd.isna(x) else f"{x:.5f}".rstrip("0").rstrip(".").replace(".", ",")  # запятая, как в 1С
for c in ("qty", "price", "amount"):
    r[c] = r[c].map(num)
r = pd.concat([r, r[pick(0.02)]]).sort_values("order_no", kind="stable")  # строки выгружены дважды

r.to_csv(OUT / "purchases.csv", index=False)
pd.DataFrame(budget, columns=["object_code", "material_code", "month", "qty_plan", "price_plan"]).to_csv(OUT / "budget.csv", index=False)
obj[["object_code", "object_name", "object_type", "city", "area_m2", "start_date", "planned_end_date"]].to_csv(OUT / "objects.csv", index=False)
sup[["supplier_code", "supplier_name", "category"]].to_csv(OUT / "suppliers.csv", index=False)
mats[["material_code", "material_name", "category", "unit"]].to_csv(OUT / "materials.csv", index=False)
if __name__ == "__main__":
    import sys
    if "--truth" in sys.argv:
        clean.to_csv(sys.argv[-1], index=False)
    print("строк в выгрузке:", len(r), "| уникальных заказов:", n)
