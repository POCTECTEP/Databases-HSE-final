# Итоговое ДЗ по дисциплине «Базы данных»

Выполнил студент группы ПСАПР-25-2 Оберемок Артём

## О проекте

Реляционная база данных в PostgreSQL для хранения родословной и генетических данных: люди, родственные связи, браки, события жизни и значения генетических маркеров. Модель в 3НФ, 12 таблиц, ограничения целостности и триггеры (возраст родителей, пол и возраст супругов, события при жизни человека)

Данные синтетические: около 3 800 человек, 7 поколений, 80 маркеров. Значения маркеров у детей согласованы со значениями родителей, поэтому по ним можно проверять записанное родство (неотцовство, скрытое усыновление)

### ER-диаграмма

```mermaid
erDiagram
    SEX            ||--o{ PERSON : "пол"
    COLOR_CATEGORY ||--o{ COLOR  : "категория"
    COLOR          ||--o{ PERSON : "цвет глаз / волос"
    PERSON         ||--o{ PARENT_CHILD : "родитель"
    PERSON         ||--o{ PARENT_CHILD : "ребёнок"
    RELATION_TYPE  ||--o{ PARENT_CHILD : "определяет"
    PERSON         ||--o{ FAMILY : "муж"
    PERSON         ||--o{ FAMILY : "жена"
    PERSON         ||--o{ EVENT  : "имеет"
    CITY           ||--o{ EVENT  : "место"
    PERSON         ||--o{ PERSON_MARKER : "содержит"
    MARKER         ||--o{ PERSON_MARKER : "является"
    GENE           ||--o{ MARKER : "содержит"

    PERSON {
        int id PK
        smallint sex_id FK
        smallint eye_color_id FK
        smallint hair_color_id FK
        varchar last_name
        varchar first_name
        varchar middle_name
        date birth_date
        date death_date
        boolean is_verified
    }
    PARENT_CHILD {
        int parent_id PK
        int child_id PK
        smallint relation_type FK
    }
    FAMILY {
        int id PK
        int husband_id FK
        int wife_id FK
        date marriage_date
        date divorce_date
        varchar status
    }
    EVENT {
        int id PK
        int person_id FK
        varchar event_type
        date event_date
        int city_id FK
        text description
    }
    CITY {
        int id PK
        varchar name
        varchar country
        varchar region
        numeric latitude
        numeric longitude
    }
    GENE {
        smallint id PK
        varchar name
        smallint chromosome
    }
    MARKER {
        int id PK
        smallint gene_id FK
        varchar rs_number
        char allele_1
        char allele_2
        text description
    }
    PERSON_MARKER {
        int person_id PK
        int marker_id PK
        smallint genotype_code
    }
    COLOR {
        smallint id PK
        varchar name
        smallint category_id FK
        char hex_code
    }
    COLOR_CATEGORY {
        smallint id PK
        varchar name
    }
    SEX {
        smallint id PK
        varchar name
    }
    RELATION_TYPE {
        smallint id PK
        varchar name
    }
```

В проект входят:

- отчёт о проделанной работе;
- аналитические запросы: CTE (в том числе рекурсивный), JOIN, оконные функции;
- анализ плана выполнения (`EXPLAIN ANALYZE`) и оптимизация: индексы, переписанный запрос, материализованное представление;
- аналитическая витрина «звезда» в схеме `dw`;
- автотесты ограничений и триггеров.

В базе две схемы: `public` (основная модель) и `dw` (витрина)

## Навигация по проекту

```
.
├── docker-compose.yml
├── containers/
│   ├── data/postgres/
│   └── init/postgres/
│       ├── 01_schema.sql
│       ├── 02_seed.sql
│       ├── 05_indexes.sql
│       ├── 06_optimize_q1.sql
│       └── 07_star_schema.sql
├── queries/
│   ├── 03_queries.sql
│   └── 04_explain.sql
├── tests/
│   ├── 08_tests.sql
│   └── 09_validate_detection.sql
├── tools/
│   ├── generate_seed.py
│   └── scale_up.sql
└── docs/
    ├── explain/
    ├── er_diagram_original.png
    ├── queries_output.txt
    ├── star_queries_output.txt
    ├── tests_output.txt
    ├── validation_output.txt
    └── synthetic_ground_truth.csv
```

| Путь | Что и зачем |
|---|---|
| `docker-compose.yml` | Поднимает PostgreSQL 17, порт `6010`, база `gen_db` |
| `containers/data/postgres/` | Файлы базы данных контейнера (не хранятся в git) |
| `containers/init/postgres/` | Скрипты инициализации: выполняются автоматически при первом запуске, по порядку номеров |
| `01_schema.sql` | Таблицы, ключи, ограничения, триггеры, функции предков и потомков, представления |
| `02_seed.sql` | Синтетические данные |
| `05_indexes.sql` | Индексы для ускорения запросов |
| `06_optimize_q1.sql` | Оптимизация тяжёлого запроса: переписанный вариант и материализованное представление `mv_pair_conflicts` |
| `07_star_schema.sql` | Схема «звезда» `dw`: таблицы фактов и измерений, загрузка данных из `public` |
| `queries/03_queries.sql` | Аналитические запросы (CTE, JOIN, оконные функции) |
| `queries/04_explain.sql` | `EXPLAIN (ANALYZE, BUFFERS)` самого тяжёлого запроса |
| `tests/08_tests.sql` | 40 проверок ограничений и триггеров (PASS/FAIL), данные не меняют |
| `tests/09_validate_detection.sql` | Проверка запроса на родство по заранее известным аномалиям из `docs/synthetic_ground_truth.csv` |
| `tools/generate_seed.py` | Генератор синтетических данных: создаёт `02_seed.sql` и `synthetic_ground_truth.csv` (данные воспроизводимы) |
| `tools/scale_up.sql` | Увеличивает данные в 20 раз для замеров производительности (запускать только на копии базы) |
| `docs/` | Отчёт, ER-диаграмма, планы выполнения (`explain/`), результаты запросов и тестов, эталон аномалий |

## Как запустить

```bash
docker-compose up -d
```

При первом запуске скрипты из `containers/init/postgres/` выполняются сами (около 10 секунд). Ход инициализации: `docker logs -f postgres`.

Подключение: `localhost:6010`, база `gen_db`, пользователь `postgres`, пароль `postgres`

**Запросы и тесты** (из корня репозитория):

```bash
docker exec -i postgres psql -U postgres -d gen_db -v ON_ERROR_STOP=1 < queries/03_queries.sql
docker exec -i postgres psql -U postgres -d gen_db -v ON_ERROR_STOP=1 < tests/08_tests.sql
```

Скрипт `tests/09_validate_detection.sql` читает CSV из `docs/`, а `\copy` выполняется на стороне клиента (внутри контейнера), поэтому файл сначала копируют в контейнер:

```bash
docker exec postgres mkdir -p /tmp/wd/docs
docker cp docs/synthetic_ground_truth.csv postgres:/tmp/wd/docs/
docker exec -i -w /tmp/wd postgres psql -U postgres -d gen_db -v ON_ERROR_STOP=1 < tests/09_validate_detection.sql
```

**Увеличить данные в БД в 20 раз**

```bash
docker exec -i postgres psql -U postgres -d gen_db -v ON_ERROR_STOP=1 < tools/scale_up.sql
```

**Пересоздать базу с нуля** (скрипты инициализации выполняются только на пустой папке данных):

```bash
docker-compose down
rm -rf containers/data/postgres
docker-compose up -d
```
