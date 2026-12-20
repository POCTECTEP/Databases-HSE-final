#!/usr/bin/env python3
"""
Генератор синтетических данных для генеалогической БД

Моделируется:
  * 10 родов-основателей (рождены 1832-1858); дальше поколение за поколением: браки с «пришлыми»
    супругами, рождение детей, смертность (в т.ч. Великая Отечественная), разводы, события жизни;
  * генотипы SNP наследуются по Менделю (независимое расщепление, без учёта сцепления):
    каждый родитель передаёт альтернативный аллель с вероятностью (код / 2);
  * цвет глаз и волос зависит от генотипа (HERC2 rs12913832 и MC1R rs1805007) —
    УПРОЩЁННАЯ учебная модель, не реальные вероятности;
  * аномалии, которые должны находить аналитические запросы (сохраняются в ground truth):
      non_paternity  — записан один отец, биологический — другой мужчина;
      hidden_adoption — ребёнок записан биологическим, но генетически не связан с обоими;
      adoption       — открытое усыновление (relation_type = adoptive);
  * ошибки генотипирования (редкие случайные замены кода).

Запуск:  python3 tools/generate_seed.py containers/init/postgres/02_seed.sql docs/synthetic_ground_truth.csv
Результат детерминирован (SEED фиксирован)
"""
import csv
import datetime as dt
import math
import random
import sys
from collections import defaultdict, deque

SEED = 20261219
rnd = random.Random(SEED)
TODAY = dt.date(2026, 12, 19)
OUT_SQL = sys.argv[1] if len(sys.argv) > 1 else "sql/02_seed.sql"
OUT_TRUTH = sys.argv[2] if len(sys.argv) > 2 else "docs/synthetic_ground_truth.csv"

N_FOUNDERS = 10
LAST_BIRTH = dt.date(2012, 12, 31)
P_NPE, P_HIDDEN, P_ADOPT = 0.030, 0.010, 0.015
P_GENO_ERROR = 0.003


def D(y, m=1, d=1):
    return dt.date(y, m, d)


def add_years(date, years):
    return date + dt.timedelta(days=int(years * 365.25))


def rand_date(lo, hi):
    return lo + dt.timedelta(days=rnd.randint(0, max(0, (hi - lo).days)))


def poisson(lam):
    limit, k, p = math.exp(-lam), 0, 1.0
    while True:
        p *= rnd.random()
        if p <= limit:
            return k
        k += 1


def wchoice(pairs):
    r, acc = rnd.random() * sum(w for _, w in pairs), 0.0
    for v, w in pairs:
        acc += w
        if r <= acc:
            return v
    return pairs[-1][0]


SEX = [(1, "Мужской"), (2, "Женский"), (3, "Не указан")]
CATS = [(1, "Цвет глаз"), (2, "Цвет волос")]
EYE = [("Карий", "#6B4423"), ("Голубой", "#6CA6CD"), ("Серый", "#8E9AA3"),
       ("Зелёный", "#4F7942"), ("Ореховый", "#8E6B3E")]
HAIR = [("Чёрный", "#1B1B1B"), ("Каштановый", "#5C3A21"), ("Тёмно-русый", "#6B5B3E"),
        ("Русый", "#8B7355"), ("Светло-русый", "#C2A878"), ("Рыжий", "#B5502B")]
COLORS = [(i + 1, n, 1, h) for i, (n, h) in enumerate(EYE)] + \
         [(len(EYE) + i + 1, n, 2, h) for i, (n, h) in enumerate(HAIR)]
EYE_ID = {n: i + 1 for i, (n, _) in enumerate(EYE)}
HAIR_ID = {n: len(EYE) + i + 1 for i, (n, _) in enumerate(HAIR)}
REL = [(1, "biological"), (2, "adoptive"), (3, "step"), (4, "foster")]

CITIES = [
    ("Москва", "Россия", "Москва", 55.75580, 37.61730), ("Санкт-Петербург", "Россия", "Санкт-Петербург", 59.93430, 30.33510),
    ("Казань", "Россия", "Татарстан", 55.78870, 49.12210), ("Нижний Новгород", "Россия", "Нижегородская область", 56.29650, 43.93610),
    ("Самара", "Россия", "Самарская область", 53.19590, 50.10020), ("Саратов", "Россия", "Саратовская область", 51.53360, 46.03430),
    ("Тула", "Россия", "Тульская область", 54.19310, 37.61730), ("Рязань", "Россия", "Рязанская область", 54.62690, 39.69160),
    ("Воронеж", "Россия", "Воронежская область", 51.67200, 39.18430), ("Ярославль", "Россия", "Ярославская область", 57.62610, 39.88450),
    ("Тверь", "Россия", "Тверская область", 56.85870, 35.91760), ("Кострома", "Россия", "Костромская область", 57.76790, 40.92690),
    ("Вологда", "Россия", "Вологодская область", 59.22390, 39.88400), ("Архангельск", "Россия", "Архангельская область", 64.54010, 40.54330),
    ("Пермь", "Россия", "Пермский край", 58.01050, 56.25020), ("Екатеринбург", "Россия", "Свердловская область", 56.83890, 60.60570),
    ("Новосибирск", "Россия", "Новосибирская область", 55.00840, 82.93570), ("Омск", "Россия", "Омская область", 54.98850, 73.32420),
    ("Иркутск", "Россия", "Иркутская область", 52.28700, 104.30500), ("Красноярск", "Россия", "Красноярский край", 56.01530, 92.89320),
    ("Рига", "Латвия", "Рига", 56.94960, 24.10520), ("Минск", "Беларусь", "Минск", 53.90060, 27.55900),
    ("Киев", "Украина", "Киев", 50.45010, 30.52340), ("Берлин", "Германия", "Берлин", 52.52000, 13.40500),
    ("Франкфурт-на-Майне", "Германия", "Гессен", 50.11090, 8.68210), ("Нью-Йорк", "США", "Нью-Йорк", 40.71280, -74.00600)]
RU_IDX = list(range(20))
ABROAD_IDX = list(range(20, 26))
BIG_IDX = [0, 1]

REAL = [
    ("rs12913832", "HERC2", 15, ("A", "G"), 0.55, "Влияет на цвет глаз (G — светлые глаза)"),
    ("rs1805007", "MC1R", 16, ("C", "T"), 0.10, "Ассоциирован с рыжими волосами"),
    ("rs1426654", "SLC24A5", 15, ("G", "A"), 0.90, "Пигментация кожи"),
    ("rs4988235", "LCT", 2, ("G", "A"), 0.35, "Персистенция лактазы"),
    ("rs334", "HBB", 11, ("A", "T"), 0.03, "Бета-глобин"),
    ("rs9939609", "FTO", 16, ("T", "A"), 0.40, "Ассоциация с индексом массы тела"),
    ("rs7903146", "TCF7L2", 10, ("C", "T"), 0.30, "Ассоциация с диабетом 2 типа"),
    ("rs1800497", "ANKK1", 11, ("G", "A"), 0.20, "Рецептор дофамина D2"),
    ("rs1042602", "TYR", 11, ("C", "A"), 0.38, "Тирозиназа, пигментация"),
    ("rs16891982", "SLC45A2", 5, ("C", "G"), 0.92, "Пигментация"),
]
N_SYN_GENES, N_SYN_MARKERS = 30, 70

GENES = [(i + 1, r[1], r[2]) for i, r in enumerate(REAL)]
for g in range(1, N_SYN_GENES + 1):
    GENES.append((len(GENES) + 1, f"SYN-GENE-{g:02d}", (g % 22) + 1))
MARKERS = []
for i, r in enumerate(REAL):
    MARKERS.append((i + 1, i + 1, r[0], r[3][0], r[3][1], r[5], r[4]))
for i in range(1, N_SYN_MARKERS + 1):
    a1, a2 = rnd.sample("ACGT", 2)
    MARKERS.append((len(MARKERS) + 1, len(REAL) + 1 + (i % N_SYN_GENES), f"rs{99000000 + i}", a1, a2,
                    "Синтетический SNP (учебные данные)", rnd.uniform(0.2, 0.5)))
FREQ = [m[6] for m in MARKERS]
N_M = len(MARKERS)
IDX_HERC2, IDX_MC1R = 0, 1

MALE = {"Иван": ("Иванович", "Ивановна"), "Пётр": ("Петрович", "Петровна"), "Алексей": ("Алексеевич", "Алексеевна"),
        "Николай": ("Николаевич", "Николаевна"), "Сергей": ("Сергеевич", "Сергеевна"), "Михаил": ("Михайлович", "Михайловна"),
        "Дмитрий": ("Дмитриевич", "Дмитриевна"), "Андрей": ("Андреевич", "Андреевна"), "Владимир": ("Владимирович", "Владимировна"),
        "Александр": ("Александрович", "Александровна"), "Фёдор": ("Фёдорович", "Фёдоровна"), "Василий": ("Васильевич", "Васильевна"),
        "Григорий": ("Григорьевич", "Григорьевна"), "Павел": ("Павлович", "Павловна"), "Егор": ("Егорович", "Егоровна"),
        "Степан": ("Степанович", "Степановна"), "Анатолий": ("Анатольевич", "Анатольевна"), "Юрий": ("Юрьевич", "Юрьевна"),
        "Евгений": ("Евгеньевич", "Евгеньевна"), "Виктор": ("Викторович", "Викторовна"), "Максим": ("Максимович", "Максимовна"),
        "Артём": ("Артёмович", "Артёмовна"), "Никита": ("Никитич", "Никитична"), "Илья": ("Ильич", "Ильинична"),
        "Кирилл": ("Кириллович", "Кирилловна"), "Роман": ("Романович", "Романовна"), "Тимофей": ("Тимофеевич", "Тимофеевна"),
        "Георгий": ("Георгиевич", "Георгиевна"), "Константин": ("Константинович", "Константиновна"), "Олег": ("Олегович", "Олеговна")}
M_POOL = [(1930, ["Иван", "Пётр", "Алексей", "Николай", "Сергей", "Михаил", "Дмитрий", "Андрей", "Фёдор", "Василий", "Григорий", "Павел", "Егор", "Степан", "Александр", "Владимир"]),
          (1975, ["Александр", "Сергей", "Владимир", "Николай", "Анатолий", "Юрий", "Евгений", "Виктор", "Михаил", "Алексей", "Андрей", "Дмитрий", "Олег", "Иван", "Василий", "Георгий", "Константин"]),
          (9999, ["Александр", "Дмитрий", "Максим", "Артём", "Никита", "Иван", "Кирилл", "Роман", "Илья", "Тимофей", "Егор", "Михаил", "Алексей", "Андрей", "Сергей"])]
F_POOL = [(1930, ["Анна", "Мария", "Евдокия", "Прасковья", "Александра", "Анастасия", "Пелагея", "Агафья", "Ольга", "Татьяна", "Екатерина", "Елизавета", "Надежда", "Вера", "Софья"]),
          (1975, ["Анна", "Мария", "Елена", "Ольга", "Татьяна", "Наталья", "Галина", "Людмила", "Нина", "Валентина", "Тамара", "Ирина", "Светлана", "Любовь", "Надежда", "Вера"]),
          (9999, ["Анастасия", "Мария", "Анна", "Дарья", "Полина", "Екатерина", "Елизавета", "Алиса", "Ксения", "Виктория", "София", "Юлия", "Варвара", "Ольга", "Ирина"])]
SURNAMES = ["Иванов", "Петров", "Смирнов", "Кузнецов", "Соколов", "Попов", "Лебедев", "Козлов", "Новиков", "Морозов", "Волков",
            "Соловьёв", "Васильев", "Зайцев", "Павлов", "Семёнов", "Голубев", "Виноградов", "Богданов", "Воробьёв", "Фёдоров",
            "Михайлов", "Беляев", "Тарасов", "Белов", "Комаров", "Орлов", "Киселёв", "Макаров", "Андреев", "Ковалёв", "Ильин",
            "Гусев", "Титов", "Кузьмин", "Кудрявцев", "Баранов", "Куликов", "Алексеев", "Степанов"]
OCCUPATIONS = ["Крестьянин", "Учитель", "Врач", "Инженер", "Рабочий", "Кузнец", "Купец", "Священник", "Бухгалтер", "Агроном",
               "Фельдшер", "Столяр", "Швея", "Библиотекарь", "Железнодорожник", "Программист", "Экономист", "Юрист", "Продавец", "Водитель"]
EDU = [(1920, ["церковно-приходскую школу", "гимназию", "ремесленное училище"]),
       (1975, ["техникум", "институт", "профессиональное училище", "университет"]),
       (9999, ["университет", "колледж", "магистратуру", "институт"])]
CENSUS = [(1897, D(1897, 1, 28), "Первая всеобщая перепись населения Российской империи"),
          (1926, D(1926, 12, 17), "Всесоюзная перепись населения 1926 г."), (1939, D(1939, 1, 17), "Всесоюзная перепись населения 1939 г."),
          (1959, D(1959, 1, 15), "Всесоюзная перепись населения 1959 г."), (1989, D(1989, 1, 12), "Всесоюзная перепись населения 1989 г."),
          (2010, D(2010, 10, 14), "Всероссийская перепись населения 2010 г.")]


def pick_name(sex, year):
    for limit, names in (M_POOL if sex == 1 else F_POOL):
        if year < limit:
            return rnd.choice(names)


def feminize(s):
    return s + "а"


def random_geno():
    return [(rnd.random() < f) + (rnd.random() < f) for f in FREQ]


def transmit(code):
    return 1 if code == 2 else (1 if code == 1 and rnd.random() < 0.5 else 0)


def child_geno(mother, father):
    return [transmit(mother[i]) + transmit(father[i]) for i in range(N_M)]


EYE_W = {0: [("Карий", .80), ("Ореховый", .10), ("Зелёный", .05), ("Серый", .03), ("Голубой", .02)],
         1: [("Карий", .35), ("Ореховый", .25), ("Зелёный", .20), ("Серый", .10), ("Голубой", .10)],
         2: [("Голубой", .55), ("Серый", .27), ("Зелёный", .12), ("Ореховый", .04), ("Карий", .02)]}
HAIR_W = {0: [("Чёрный", .25), ("Каштановый", .35), ("Тёмно-русый", .25), ("Русый", .12), ("Светло-русый", .03)],
          1: [("Чёрный", .08), ("Каштановый", .22), ("Тёмно-русый", .35), ("Русый", .25), ("Светло-русый", .10)],
          2: [("Чёрный", .02), ("Каштановый", .10), ("Тёмно-русый", .28), ("Русый", .35), ("Светло-русый", .25)]}


def eye_hair(geno):
    eye = None if rnd.random() < 0.05 else EYE_ID[wchoice(EYE_W[geno[IDX_HERC2]])]
    red = {2: 0.65, 1: 0.04, 0: 0.005}[geno[IDX_MC1R]]
    if rnd.random() < 0.06:
        hair = None
    elif rnd.random() < red:
        hair = HAIR_ID["Рыжий"]
    else:
        hair = HAIR_ID[wchoice(HAIR_W[geno[IDX_HERC2]])]
    return eye, hair


class P:
    pass


people, links, fams, truth = [], [], [], []
males_by_year = defaultdict(list)
queue = deque()


def sample_death(sex, birth):
    by = birth.year
    pchild, mean = (0.25, 58) if by < 1900 else (0.14, 63) if by < 1930 else (0.05, 69) if by < 1960 \
        else (0.015, 74) if by < 1990 else (0.004, 79)
    war = False
    if rnd.random() < pchild:
        days = rnd.uniform(1, 5 * 365)
    else:
        days = min(max(rnd.gauss(mean, 13), 6), 104) * 365.25
    death = birth + dt.timedelta(days=int(days))
    if sex == 1 and 1905 <= by <= 1927 and death > D(1941, 6, 22) and rnd.random() < 0.22:
        start, end = max(D(1941, 6, 22), add_years(birth, 18)), D(1945, 5, 9)
        if start < end:
            death, war = rand_date(start, end), True
    return (death if death <= TODAY else None), war


def new_person(sex, birth, home, base, given, patr, kind, geno):
    p = P()
    p.id = len(people) + 1
    p.sex, p.birth, p.home, p.base, p.given, p.patr, p.kind, p.geno = sex, birth, home, base, given, patr, kind, geno
    p.death, p.war = sample_death(sex, birth)
    p.married_base = None
    p.eye, p.hair = eye_hair(geno)
    people.append(p)
    if sex == 1:
        males_by_year[birth.year].append(p)
    return p


def make_outsider(sex, birth, home):
    pm, pf = MALE[rnd.choice(list(MALE))]
    return new_person(sex, birth, home, rnd.choice(SURNAMES), pick_name(sex, birth.year),
                      pm if sex == 1 else pf, "spouse", random_geno())


def pick_bio_father(recorded):
    cands = []
    for yr in range(recorded.birth.year - 8, recorded.birth.year + 9):
        cands.extend(m for m in males_by_year.get(yr, []) if m.id != recorded.id)
    return rnd.choice(cands) if cands else None


def process_couple(h, w, mdate, div_end):
    wb = w.birth.year
    lam = 5.2 if wb < 1880 else 4.2 if wb < 1910 else 3.0 if wb < 1940 else 2.2 if wb < 1970 else 1.8
    n = 0 if rnd.random() < 0.07 else min(poisson(lam), 11)
    t = mdate + dt.timedelta(days=rnd.randint(300, 700))
    for k in range(n):
        if k > 0:
            gap = rnd.uniform(1.3, 3.5) if wb < 1940 else rnd.uniform(2.0, 5.0)
            t += dt.timedelta(days=int(gap * 365.25))
        if ((t - w.birth).days / 365.25 > 42 or t > LAST_BIRTH or t > TODAY
                or (w.death and t > w.death) or (h.death and t > h.death) or (div_end and t > div_end)):
            break
        sex = 1 if rnd.random() < 0.51 else 2
        home = h.home if rnd.random() < 0.85 else rnd.choice(RU_IDX)
        given, patr = pick_name(sex, t.year), MALE[h.given][0 if sex == 1 else 1]
        r = rnd.random()
        if r < P_ADOPT:
            child = new_person(sex, t, home, h.base, given, patr, "adoptee", random_geno())
            links.append((h, child, 2))
            links.append((w, child, 2))
            truth.append(("adoption", child.id, h.id, w.id, ""))
        else:
            bio_father = h
            if r < P_ADOPT + P_NPE:
                other = pick_bio_father(h)
                if other:
                    bio_father = other
            if r >= P_ADOPT + P_NPE and r < P_ADOPT + P_NPE + P_HIDDEN:
                geno = random_geno()
                truth.append(("hidden_adoption", None, h.id, w.id, ""))
            else:
                geno = child_geno(w.geno, bio_father.geno)
            child = new_person(sex, t, home, h.base, given, patr, "descendant", geno)
            if truth and truth[-1][0] == "hidden_adoption" and truth[-1][1] is None:
                truth[-1] = ("hidden_adoption", child.id, h.id, w.id, "")
            links.append((h, child, 1))
            links.append((w, child, 1))
            if bio_father is not h:
                truth.append(("non_paternity", child.id, h.id, w.id, str(bio_father.id)))
        maybe_marry(child)


def maybe_marry(c):
    by = c.birth.year
    if rnd.random() > (0.88 if by < 1960 else 0.75 if by < 1990 else 0.5):
        return
    mdate = add_years(c.birth, rnd.uniform(20, 32) if c.sex == 1 else rnd.uniform(18, 28))
    if mdate > TODAY or (c.death and mdate > c.death):
        return
    ssex = 2 if c.sex == 1 else 1
    for _ in range(8):
        sb = add_years(c.birth, rnd.uniform(-1, 6)) if c.sex == 1 else add_years(c.birth, -rnd.uniform(0, 6))
        if (mdate - sb).days / 365.25 < 17:
            sb = add_years(mdate, -17 - rnd.uniform(0, 3))
        sd, _ = sample_death(ssex, sb)
        if sd is None or sd > mdate:
            break
    else:
        return
    c.home = c.home if rnd.random() > (0.12 if by < 1930 else 0.25) else rnd.choice(RU_IDX + BIG_IDX * 3)
    sp = make_outsider(ssex, sb, c.home)
    sp.death, sp.war = sd, False
    h, w = (c, sp) if c.sex == 1 else (sp, c)
    w.married_base = h.base
    deaths = [x for x in (h.death, w.death) if x]
    first = min(deaths) if deaths else None
    pdiv = 0.015 if mdate.year < 1950 else 0.06 if mdate.year < 1990 else 0.12
    status, divorce = "married", None
    if rnd.random() < pdiv:
        cand = mdate + dt.timedelta(days=int(rnd.uniform(3, 25) * 365.25))
        if cand <= TODAY and (first is None or cand < first):
            status, divorce = "divorced", cand
    if status == "married" and first is not None:
        status = "widowed"
    fams.append(dict(h=h, w=w, date=mdate, divorce=divorce, status=status))
    h.home = c.home
    queue.append((h, w, mdate, divorce))


cities_f = rnd.sample(RU_IDX, N_FOUNDERS)
fsurn = rnd.sample(SURNAMES, N_FOUNDERS)
for i in range(N_FOUNDERS):
    hb = D(rnd.randint(1832, 1858), rnd.randint(1, 12), rnd.randint(1, 28))
    mdate = add_years(hb, rnd.uniform(22, 30))
    wb = add_years(mdate, -rnd.uniform(18, 26))
    while True:
        h = new_person(1, hb, cities_f[i], fsurn[i], pick_name(1, hb.year), MALE[rnd.choice(list(MALE))][0], "founder", random_geno())
        if h.death is None or h.death > add_years(mdate, 8):
            break
        people.pop()
        males_by_year[hb.year].pop()
    while True:
        w = new_person(2, wb, cities_f[i], rnd.choice(SURNAMES), pick_name(2, wb.year), MALE[rnd.choice(list(MALE))][1], "spouse", random_geno())
        if w.death is None or w.death > add_years(mdate, 8):
            break
        people.pop()
    w.married_base = h.base
    deaths = [x for x in (h.death, w.death) if x]
    fams.append(dict(h=h, w=w, date=mdate, divorce=None, status="widowed" if deaths else "married"))
    queue.append((h, w, mdate, None))

while queue:
    process_couple(*queue.popleft())


def last_name(p):
    return p.base if p.sex == 1 else feminize(p.married_base or p.base)


events = []


def add_event(p, typ, date, city, desc):
    if p.birth <= date <= (p.death or TODAY):
        events.append((p.id, typ, date, city, desc))


for p in people:
    by, end = p.birth.year, (p.death or TODAY)
    if rnd.random() < 0.97:
        events.append((p.id, "birth", p.birth, p.home, "Рождение"))
    if p.death:
        events.append((p.id, "death", p.death, p.home if rnd.random() < 0.7 else rnd.choice(RU_IDX),
                       "Погиб на фронте" if p.war else "Смерть"))
    if by < 1918:
        add_event(p, "baptism", p.birth + dt.timedelta(days=rnd.randint(2, 40)), p.home, "Крещение в приходской церкви")
    if by < 2005 and by > 1880 and rnd.random() < 0.55:
        for limit, opts in EDU:
            if by < limit:
                add_event(p, "education", add_years(p.birth, rnd.uniform(17, 24)), p.home, "Окончил(а) " + rnd.choice(opts))
                break
    if by < 1995 and rnd.random() < 0.8:
        add_event(p, "occupation", add_years(p.birth, rnd.uniform(20, 36)), p.home, rnd.choice(OCCUPATIONS))
    if p.sex == 1 and 1880 <= by <= 1999 and (p.war or rnd.random() < 0.35):
        a = add_years(p.birth, rnd.uniform(18, 30))
        if p.war and p.death:
            a = min(a, p.death - dt.timedelta(days=rnd.randint(30, 400)))
        add_event(p, "military", a, p.home, "Призван в РККА" if p.war else "Призван на военную службу")
    if by < 2000 and rnd.random() < 0.30:
        add_event(p, "residence", add_years(p.birth, rnd.uniform(20, 50)), rnd.choice(RU_IDX), "Переезд на новое место жительства")
    if by < 1995 and rnd.random() < 0.025:
        add_event(p, "immigration", add_years(p.birth, rnd.uniform(20, 55)), rnd.choice(ABROAD_IDX), "Эмиграция")
    if by < 1990 and rnd.random() < 0.012:
        add_event(p, "award", add_years(p.birth, rnd.uniform(25, 60)), p.home, "Награждён(а) за труд")
    for yr, cd, title in CENSUS:
        if rnd.random() < 0.30:
            add_event(p, "census", cd, p.home, title)

typed = {}
for p in people:
    by = p.birth.year
    prob = 0.6 if by >= 1930 else 0.3 if by >= 1900 else 0.05
    if rnd.random() < prob:
        g = list(p.geno)
        for i in range(N_M):
            if rnd.random() < P_GENO_ERROR:
                g[i] = rnd.choice([c for c in (0, 1, 2) if c != g[i]])
        typed[p.id] = g
for p in people:
    p.verified = p.id in typed or rnd.random() < (0.35 if p.birth.year >= 1900 else 0.10)


def esc(v):
    if v is None:
        return "\\N"
    if isinstance(v, bool):
        return "t" if v else "f"
    if isinstance(v, dt.date):
        return v.isoformat()
    return str(v).replace("\\", "\\\\").replace("\t", " ").replace("\n", " ")


def block(f, table, cols, rows):
    f.write(f"COPY {table} ({', '.join(cols)}) FROM stdin;\n")
    n = 0
    for r in rows:
        f.write("\t".join(esc(x) for x in r) + "\n")
        n += 1
    f.write("\\.\n\n")
    return n


stats = {}
with open(OUT_SQL, "w", encoding="utf-8") as f:
    f.write("-- 02_seed.sql — СИНТЕТИЧЕСКИЕ данные (tools/generate_seed.py, SEED=%d). Реальных людей нет.\n" % SEED)
    f.write("SET client_min_messages = warning;\n\n")
    stats["sex"] = block(f, "sex", ["id", "name"], SEX)
    stats["color_category"] = block(f, "color_category", ["id", "name"], CATS)
    stats["color"] = block(f, "color", ["id", "name", "category_id", "hex_code"], COLORS)
    stats["relation_type"] = block(f, "relation_type", ["id", "name"], REL)
    stats["city"] = block(f, "city", ["id", "name", "country", "region", "latitude", "longitude"],
                          [(i + 1,) + c for i, c in enumerate(CITIES)])
    stats["gene"] = block(f, "gene", ["id", "name", "chromosome"], GENES)
    stats["marker"] = block(f, "marker", ["id", "gene_id", "rs_number", "allele_1", "allele_2", "description"],
                            [m[:6] for m in MARKERS])
    stats["person"] = block(
        f, "person", ["id", "sex_id", "eye_color_id", "hair_color_id", "last_name", "first_name", "middle_name",
                      "birth_date", "death_date", "is_verified"],
        [(p.id, p.sex, p.eye, p.hair, last_name(p), p.given, p.patr, p.birth, p.death, p.verified) for p in people])
    events.sort(key=lambda e: (e[2], e[0]))
    stats["event"] = block(f, "event", ["id", "person_id", "event_type", "event_date", "city_id", "description"],
                           [(i + 1, e[0], e[1], e[2], e[3] + 1, e[4]) for i, e in enumerate(events)])
    stats["parent_child"] = block(f, "parent_child", ["parent_id", "child_id", "relation_type"],
                                  [(a.id, b.id, t) for a, b, t in links])
    stats["family"] = block(
        f, "family", ["id", "husband_id", "wife_id", "marriage_date", "divorce_date", "status"],
        [(i + 1, m["h"].id, m["w"].id, m["date"], m["divorce"], m["status"])
         for i, m in enumerate(sorted(fams, key=lambda m: (m["date"], m["h"].id)))])
    stats["person_marker"] = block(
        f, "person_marker", ["person_id", "marker_id", "genotype_code"],
        [(pid, i + 1, g[i]) for pid, g in sorted(typed.items()) for i in range(N_M)])
    f.write("-- выравниваем последовательности идентификаторов\n")
    for tbl in ["color_category", "color", "relation_type", "city", "gene", "marker", "person", "event", "family"]:
        f.write(f"SELECT setval(pg_get_serial_sequence('{tbl}', 'id'), (SELECT MAX(id) FROM {tbl}));\n")
    f.write("\nREFRESH MATERIALIZED VIEW mv_marker_stats;\nANALYZE;\n")

with open(OUT_TRUTH, "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    w.writerow(["kind", "child_id", "recorded_father_id", "recorded_mother_id", "true_father_id"])
    w.writerows(truth)

print("== сводка ==")
for k, v in stats.items():
    print(f"{k:16s}{v:>8d}")
print("по 25-летиям рождения:", {d: sum(1 for p in people if p.birth.year // 25 * 25 == d) for d in range(1825, 2025, 25)})
print("аномалии:", {k: sum(1 for t in truth if t[0] == k) for k in ("non_paternity", "hidden_adoption", "adoption")})
print("генотипировано людей:", len(typed))
